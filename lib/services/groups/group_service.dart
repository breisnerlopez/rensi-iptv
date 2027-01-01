import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' show md5;
import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/groups/firestore_group_backend.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_crypto.dart';
import 'package:rensi_iptv/services/groups/group_device.dart';
import 'package:rensi_iptv/services/groups/group_endpoints.dart';
import 'package:rensi_iptv/services/groups/group_progress.dart';
import 'package:rensi_iptv/services/groups/group_quota.dart';
import 'package:rensi_iptv/services/groups/group_store.dart';
import 'package:rensi_iptv/services/groups/group_records.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/sync/merge_rules.dart';
import 'package:rensi_iptv/services/trakt/trakt_service.dart';

/// Un miembro, para enseñarlo.
class GroupMember {
  const GroupMember({
    required this.id,
    required this.name,
    this.devices = const [],
    this.isMe = false,
    this.isOwner = false,
    this.share = true,
    this.state = GroupPeerState.ok,
  });

  final String id;
  final String name;

  /// Sus aparatos, por nombre comercial. Una persona es un miembro aunque
  /// tenga varios.
  final List<String> devices;
  final bool isMe, isOwner, share;
  final GroupPeerState state;
}

/// Algo que vio un miembro.
class GroupActivity {
  const GroupActivity({
    required this.key,
    required this.title,
    this.year,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.watched = false,
  });

  /// Identidad común: ver `GroupContent`.
  final String key;
  final String title;
  final int? year;
  final Duration position, duration;
  final bool watched;
}

/// Lo que alguien dice de un título de la lista.
enum GroupMark { seen, joining }

/// Un título de la lista común.
class GroupListItem {
  const GroupListItem({
    required this.key,
    required this.title,
    required this.at,
    this.year,
    this.poster = '',
    this.by = '',
    this.mine,
    this.seenBy = const [],
    this.joining = const [],
  });

  /// `movie|603` o `tv|1399`: tipo e id de TMDb.
  final String key;
  final String title;
  final int? year;

  /// Ruta del póster en TMDb (nunca una dirección del proveedor).
  final String poster;

  /// Apodo de quien lo añadió.
  final String by;

  /// Cuándo se añadió, en la hora de este aparato.
  final DateTime at;

  /// Mi marca, si la puse.
  final GroupMark? mine;

  /// Apodos de los demás que dicen «la vi» y «me apunto».
  final List<String> seenBy, joining;

  bool get isShow => key.startsWith('tv|');
  int get tmdb => int.tryParse(key.substring(key.indexOf('|') + 1)) ?? 0;

  static String keyOf({required bool isShow, required int tmdb}) =>
      '${isShow ? 'tv' : 'movie'}|$tmdb';
}

/// Lo que se acaba de crear para invitar.
class GroupInviteCode {
  const GroupInviteCode(this.code, this.expires);
  final String code;

  /// En la hora de este aparato.
  final DateTime expires;
}

/// Grupo con otras personas: cada una con su proveedor, compartiendo lo que
/// ven y una lista común.
///
/// Igual que la sincronización entre aparatos por Drive: cada miembro escribe
/// UN documento, el suyo, y lee los de los demás; los elementos son
/// [SyncRecord] y se fusionan con las mismas reglas (`merge_rules.dart`). Lo
/// distinto es el transporte ([GroupBackend]), que los documentos van cifrados
/// con la clave del grupo ([GroupCrypto]) y que el contenido se identifica sin
/// nada del proveedor (`GroupContent`).
///
/// Sin red todo sigue funcionando con lo último conocido; crear, invitar,
/// unirse, salir y expulsar sí la necesitan.
class GroupService extends ChangeNotifier {
  GroupService({
    required this.backend,
    required this.progress,
    required Future<String> Function() deviceName,
    GroupCrypto? crypto,
    this.store = const GroupStore(),
    this.secrets = const GroupSecrets(),
    this.budget = const GroupBudget(),
    DateTime Function()? clock,
    Random? random,
  })  : crypto = crypto ?? GroupCrypto(),
        _deviceName = deviceName,
        _clock = clock ?? DateTime.now,
        _random = random ?? Random() {
    backend?.onCost = _spent;
  }

  static GroupService? _instance;
  static Future<GroupService>? _creating;

  /// El grupo de esta instalación. Crear el servicio no toca la red; si la
  /// app se compiló sin los valores del servicio, [isConfigured] es false y
  /// nada de grupos debe enseñarse.
  static Future<GroupService> instance() async {
    final ready = _instance;
    if (ready != null) return ready;
    return _creating ??= () async {
      final config = await GroupConfig.load();
      final s = GroupService(
        backend:
            config.isConfigured ? FirestoreGroupBackend(config: config) : null,
        progress: GroupProgress(
          getIt<AppDatabase>(),
          TraktService.instance.library,
          preferred: () => AppState.currentPlaylist?.id,
        ),
        deviceName: groupDeviceName,
      );
      await s.load();
      return _instance ??= s;
    }();
  }

  @visibleForTesting
  static set debugInstance(GroupService? value) {
    _instance = value;
    _creating = null;
  }

  /// Null si la app se compiló sin servicio: la función no existe.
  final GroupBackend? backend;
  final GroupProgress progress;
  final GroupCrypto crypto;
  final GroupStore store;
  final GroupSecrets secrets;
  final GroupBudget budget;
  final Future<String> Function() _deviceName;
  final DateTime Function() _clock;
  final Random _random;

  static const format = 1;
  static const maxMembers = 8;
  static const maxNick = 20;
  static const maxName = 30;
  static const inviteLife = Duration(hours: 48);
  static const maxProgress = 100;
  static const maxList = 500;

  /// Cada cuánto se comprueba si alguien salió (una lectura); solo si cambió
  /// se vuelve a leer quién está. Quien entra se ve antes: su documento llega
  /// con lo nuevo.
  static const checkEvery = Duration(hours: 6);

  /// Diferencias menores son lo que tarda la respuesta, no un reloj mal puesto.
  static const _skewTolerance = Duration(minutes: 2);

  GroupMembership? _membership;
  GroupMemory _memory = const GroupMemory();
  bool _loaded = false;
  Future<bool>? _running;
  GroupError? _error;

  bool get isConfigured => backend != null;
  bool get isRunning => _running != null;
  GroupMembership? get membership => _membership;
  bool get hasGroup => _membership != null;

  /// Por qué falló el último intento; null si fue bien.
  GroupError? get error => _error;

  /// Lo que este aparato ha gastado hoy. El total del servicio no se ve
  /// desde la app.
  GroupUsage get usage => _memory.usage.on(GroupQuotaDay.of(_clock()));

  /// Si el servicio agotó su cuota diaria, hasta cuándo no se le pide nada
  /// (hora de este aparato). Null si no.
  DateTime? get quotaUntil {
    final until = _memory.quotaUntil;
    return until > _clock().millisecondsSinceEpoch
        ? DateTime.fromMillisecondsSinceEpoch(until)
        : null;
  }

  /// Hay cambios de aquí que aún no han subido.
  bool get hasPending => _pending;
  bool _pending = false;

  /// Avisa de un cambio mío que los demás deben ver. Lo escucha quien decide
  /// cuándo sincronizar (`GroupScheduler`): las pantallas no tienen que
  /// llamar a [sync] después de recomendar o marcar.
  void Function()? onLocalChange;

  void _changed() {
    _pending = true;
    notifyListeners();
    onLocalChange?.call();
  }

  void _spent({int reads = 0, int writes = 0}) {
    _memory = _memory.copyWith(
      usage: _memory.usage
          .plus(GroupQuotaDay.of(_clock()), reads: reads, writes: writes),
    );
  }

  /// Toda petición al servicio pasa por aquí. Con la cuota agotada no sale
  /// ninguna: se sabe cuándo vuelve y preguntar antes solo gasta.
  Future<T> _ask<T>(Future<T> Function(GroupBackend b) work) async {
    final b = _backend;
    if (quotaUntil != null) throw const GroupException(GroupError.quota);
    try {
      final result = await work(b);
      if (_memory.quotaUntil != 0) {
        _memory = _memory.copyWith(quotaUntil: 0);
      }
      return result;
    } on GroupException catch (e) {
      if (e.error == GroupError.quota) {
        final now = _clock();
        _memory = _memory.copyWith(
          quotaUntil:
              GroupQuotaDay.retryAfter(now, _random).millisecondsSinceEpoch,
        );
        await _keep();
        notifyListeners();
      }
      rethrow;
    }
  }

  Future<void> _keep() => store.write(_memory);

  static String _hash(Map<String, dynamic> doc) =>
      md5.convert(utf8.encode(jsonEncode(doc))).toString();

  /// La cabecera acaba de subir (al crear o al unirse): consta como subida.
  GroupMemory _fresh(String ownerId, Map<String, dynamic> head) => GroupMemory(
        ownerId: ownerId,
        usage: _memory.usage,
        skewMs: _memory.skewMs,
        uploaded: {GroupPart.head.name: _hash(head)},
        uploadedAt: {
          GroupPart.head.name: _clock().millisecondsSinceEpoch,
        },
      );

  /// Por qué se acabó el grupo en este aparato ([GroupError.expelled] o
  /// [GroupError.gone]); se enseña una vez.
  GroupError? ended;

  DateTime? get lastAt => _memory.lastAt == 0
      ? null
      : DateTime.fromMillisecondsSinceEpoch(_memory.lastAt);

  GroupBackend get _backend =>
      backend ?? (throw const GroupException(GroupError.notConfigured));

  DateTime _local(int shared) =>
      DateTime.fromMillisecondsSinceEpoch(shared - _memory.skewMs);

  int get _now => _clock().millisecondsSinceEpoch + _memory.skewMs;

  Future<void> load() async {
    if (_loaded) return;
    final m = GroupMembership.tryDecode(await secrets.read());
    final memory = await store.read();
    if (_loaded) return;
    _loaded = true;
    _membership = m;
    _memory = memory;
    notifyListeners();
  }

  // ── Lo que se enseña ──────────────────────────────────────────────────────

  /// Yo primero; los demás, por nombre. Cuándo se conectó cada uno no se
  /// enseña: el grupo es para recomendar, no para vigilar.
  List<GroupMember> get members {
    final m = _membership;
    if (m == null) return const [];
    final others = [
      for (final p in _memory.peers.values)
        if (p.hasHead) p,
    ]..sort((a, b) {
        final d = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        return d != 0 ? d : a.id.compareTo(b.id);
      });
    return [
      GroupMember(
        id: m.memberId,
        name: m.nick,
        isMe: true,
        isOwner: m.isOwner,
        share: m.share,
      ),
      for (final p in others)
        GroupMember(
          id: p.id,
          name: p.name,
          devices: [if (p.device.isNotEmpty) p.device],
          isOwner: p.id == _memory.ownerId,
          share: p.share,
          state: p.state,
        ),
    ];
  }

  /// Lo que ha visto un miembro, de lo más reciente a lo más antiguo.
  List<GroupActivity> activityOf(String memberId, {int limit = 50}) {
    final records = memberId == _membership?.memberId
        ? _memory.progress.records
        : _memory.peers[memberId]?.progress ?? const <String, SyncRecord>{};
    final recent = [
      for (final e in records.entries)
        if (e.value.isAlive && GroupContent.isValid(e.key)) e,
    ]..sort((a, b) {
        final d = b.value.at.compareTo(a.value.at);
        return d != 0 ? d : a.key.compareTo(b.key);
      });
    return [
      for (final e in recent.take(limit))
        GroupActivity(
          key: e.key,
          title: '${e.value.data!['n'] ?? ''}',
          year: e.value.data!['y'] is int ? e.value.data!['y'] as int : null,
          position: _ms(e.value.data!['p']),
          duration: _ms(e.value.data!['d']),
          watched: e.value.data!['w'] == 1,
        ),
    ];
  }

  static Duration _ms(Object? v) =>
      Duration(milliseconds: v is int && v > 0 ? v : 0);

  static GroupMark? _markOf(SyncRecord? r) => r == null || !r.isAlive
      ? null
      : switch (r.data!['m']) {
          's' => GroupMark.seen,
          'i' => GroupMark.joining,
          _ => null,
        };

  List<String> _who(String key, GroupMark mark) => [
        for (final p in _memory.peers.values)
          if (p.name.isNotEmpty && _markOf(p.marks[key]) == mark) p.name,
      ]..sort();

  /// La lista común, lo último añadido primero.
  List<GroupListItem> get list => [
        for (final e in _memory.list.entries)
          if (e.value.isAlive)
            GroupListItem(
              mine: _markOf(_memory.marks[e.key]),
              seenBy: _who(e.key, GroupMark.seen),
              joining: _who(e.key, GroupMark.joining),
              key: e.key,
              title: '${e.value.data!['n'] ?? ''}',
              year:
                  e.value.data!['y'] is int ? e.value.data!['y'] as int : null,
              poster: '${e.value.data!['i'] ?? ''}',
              by: '${e.value.data!['by'] ?? ''}',
              at: _local(e.value.stamp),
            ),
      ]..sort((a, b) => b.at.compareTo(a.at));

  // ── Crear, invitar, unirse ────────────────────────────────────────────────

  /// Ata cada documento a su sitio: grupo, miembro y parte.
  static String _context(String groupId, String memberId, [GroupPart? part]) =>
      part == null || part == GroupPart.head
          ? '$groupId|$memberId'
          : '$groupId|$memberId|${part.name}';

  Future<Uint8List> _seal(
          GroupMembership m, GroupPart part, Map<String, dynamic> doc) =>
      crypto.seal(doc, m.key, _context(m.groupId, m.memberId, part));

  Future<Map<String, dynamic>> _head(GroupMembership m) async => {
        'v': format,
        'member': {
          'name': m.nick,
          'device': await _deviceName(),
          'share': m.share,
        },
      };

  Future<void> _save(GroupMembership m) async {
    await secrets.write(m.encode());
    _membership = m;
    notifyListeners();
  }

  /// Un cambio en lo que los demás ven de mí.
  Future<void> _saveVisible(GroupMembership m) async {
    await _save(m);
    _changed();
  }

  Future<void> _measureSkew() async {
    final diff = (await _backend.now()).millisecondsSinceEpoch -
        _clock().millisecondsSinceEpoch;
    final known = _memory.skewMs, tolerance = _skewTolerance.inMilliseconds;
    // Se conserva el desfase conocido mientras el medido no se aparte: si
    // bailara unos segundos en cada pasada, todo parecería haber cambiado.
    final next = (diff - known).abs() < tolerance
        ? known
        : diff.abs() < tolerance
            ? 0
            : diff;
    if (next != known) _memory = _memory.copyWith(skewMs: next);
  }

  /// Crea un grupo. Con [share] apagado mi actividad no sube nunca, ni la
  /// primera vez.
  Future<void> create({
    required String name,
    required String nick,
    bool share = true,
  }) async {
    await load();
    if (hasGroup) throw StateError('ya hay un grupo');
    final me = await _ask((b) => b.signIn());
    final m = GroupMembership(
      groupId: crypto.randomId(),
      key: crypto.newGroupKey(),
      memberId: me,
      name: _short(name, maxName),
      nick: _short(nick, maxNick),
      isOwner: true,
      share: share,
    );
    final meta =
        await crypto.seal({'name': m.name}, m.key, _context(m.groupId, 'meta'));
    final plain = await _head(m);
    final head = await _seal(m, GroupPart.head, plain);
    await _ask((b) => b.createGroup(m.groupId, meta, head));
    _memory = _fresh(me, plain);
    ended = null;
    await store.write(_memory);
    await _save(m);
    await sync();
  }

  /// Crea una invitación nueva; la anterior deja de valer.
  Future<GroupInviteCode> invite() async {
    final m = _membership;
    if (m == null || !m.isOwner) {
      throw const GroupException(GroupError.notOwner);
    }
    await _measureSkew();
    final code = GroupCode.generate();
    final keys = await crypto.keysOf(code);
    final expires = _now + inviteLife.inMilliseconds;
    final wrapped = await crypto.wrapKey(m.key, keys);
    await _ask((b) => b.putInvite(GroupInvite(
          id: keys.inviteId,
          groupId: m.groupId,
          wrappedKey: wrapped,
          expires: DateTime.fromMillisecondsSinceEpoch(expires),
        )));
    final old = m.inviteId;
    await _save(m.copyWith(
        inviteCode: code, inviteId: keys.inviteId, inviteExpires: expires));
    if (old.isNotEmpty) {
      try {
        await _ask((b) => b.deleteInvite(old));
      } on GroupException {
        // Caduca sola.
      }
    }
    return GroupInviteCode(code, _local(expires));
  }

  /// La invitación viva, si la hay.
  GroupInviteCode? get liveInvite {
    final m = _membership;
    if (m == null || m.inviteCode.isEmpty || m.inviteExpires <= _now) {
      return null;
    }
    return GroupInviteCode(m.inviteCode, _local(m.inviteExpires));
  }

  Future<void> revokeInvite() async {
    final m = _membership;
    if (m == null || m.inviteId.isEmpty) return;
    await _ask((b) => b.deleteInvite(m.inviteId));
    await _save(m.copyWith(inviteCode: '', inviteId: '', inviteExpires: 0));
  }

  /// Entra en un grupo con el código que dio su creador.
  Future<void> join({
    required String code,
    required String nick,
    bool share = true,
  }) async {
    await load();
    if (hasGroup) throw StateError('ya hay un grupo');
    final clean = GroupCode.parse(code);
    if (clean == null) throw const GroupException(GroupError.badCode);
    if (quotaUntil != null) throw const GroupException(GroupError.quota);
    final keys = await crypto.keysOf(clean);
    final me = await _ask((b) => b.signIn());
    final invite = await _ask((b) => b.findInvite(keys.inviteId));
    if (invite == null) throw const GroupException(GroupError.badCode);
    if (!invite.expires.isAfter(await _backend.now())) {
      throw const GroupException(GroupError.codeExpired);
    }
    final key = await crypto.unwrapKey(invite.wrappedKey, keys);
    if (key == null) throw const GroupException(GroupError.badCode);
    final info = await _ask((b) => b.group(invite.groupId));
    final meta = await crypto.open(
        info.meta, key, _context(invite.groupId, 'meta'));
    final m = GroupMembership(
      groupId: invite.groupId,
      key: key,
      memberId: me,
      name: meta is Map && meta['name'] is String ? meta['name'] as String : '',
      nick: _short(nick, maxNick),
      share: share,
    );
    final plain = await _head(m);
    final head = await _seal(m, GroupPart.head, plain);
    try {
      await _ask((b) => b.join(m.groupId, keys.inviteId, head));
    } on GroupException catch (e) {
      // La invitación vale y el servicio no me deja: me quitaron antes.
      if (e.error == GroupError.expelled) {
        throw const GroupException(GroupError.banned);
      }
      rethrow;
    }
    _memory = _fresh(info.ownerId, plain);
    ended = null;
    await store.write(_memory);
    await _save(m);
    await sync();
  }

  // ── Salir, expulsar, borrar ───────────────────────────────────────────────

  Future<void> _forget({GroupError? because}) async {
    await secrets.delete();
    _membership = null;
    // El gasto y la cuota son del aparato, no del grupo: se conservan.
    _memory = GroupMemory(
        usage: _memory.usage, quotaUntil: _memory.quotaUntil);
    await store.write(_memory);
    _pending = false;
    _error = null;
    ended = because;
    notifyListeners();
  }

  /// Salgo del grupo. Lo que seguí de otros se queda en mi historial. Quien lo
  /// creó no sale: lo borra ([deleteGroup]).
  Future<void> leave() async {
    final m = _membership;
    if (m == null) return;
    if (m.isOwner) throw const GroupException(GroupError.notOwner);
    await _running?.catchError((_) => false);
    try {
      await _ask((b) => b.remove(m.groupId, m.memberId));
    } on GroupException catch (e) {
      // Si ya no estaba, salir es lo que se quería.
      if (e.error != GroupError.expelled && e.error != GroupError.gone) {
        rethrow;
      }
    }
    await _forget();
  }

  /// Expulsa a un miembro: no puede volver con esa identidad, y la invitación
  /// viva se anula para que tampoco vuelva con otra.
  Future<void> expel(String memberId) async {
    final m = _membership;
    if (m == null || !m.isOwner || memberId == m.memberId) {
      throw const GroupException(GroupError.notOwner);
    }
    await _running?.catchError((_) => false);
    await _ask((b) => b.remove(m.groupId, memberId, ban: true));
    await revokeInvite();
    _memory = _memory.copyWith(
        peers: {..._memory.peers}..remove(memberId));
    await store.write(_memory);
    notifyListeners();
  }

  Future<void> deleteGroup() async {
    final m = _membership;
    if (m == null || !m.isOwner) {
      throw const GroupException(GroupError.notOwner);
    }
    await _running?.catchError((_) => false);
    if (m.inviteId.isNotEmpty) {
      await _ask((b) => b.deleteInvite(m.inviteId));
    }
    await _ask((b) => b.deleteGroup(m.groupId));
    await _forget();
  }

  Future<void> setShare(bool on) async {
    final m = _membership;
    if (m == null || m.share == on) return;
    await _saveVisible(m.copyWith(share: on));
  }

  Future<void> setNick(String nick) async {
    final m = _membership, next = _short(nick, maxNick);
    if (m == null || next.isEmpty || m.nick == next) return;
    await _saveVisible(m.copyWith(nick: next));
  }

  static String _short(String text, int max) {
    final t = text.trim().replaceAll(RegExp(r'\s+'), ' ');
    return t.length > max ? t.substring(0, max).trim() : t;
  }

  // ── Seguir donde lo dejó otro ─────────────────────────────────────────────

  /// Me pongo en [key] donde iba [memberId]. Solo cuando lo pido y título a
  /// título: nada de otros llega solo a mi «Seguir viendo». Null si ese
  /// título no está en mi catálogo.
  Future<GroupFollow?> follow(String memberId, String key) async {
    final peer = _memory.peers[memberId];
    final record = peer?.progress[key];
    if (peer == null || record == null || !record.isAlive) return null;
    final old = _memory.follows[key];
    final taken = await progress.take(
      key,
      record.data!,
      from: peer.name,
      now: _clock(),
    );
    if (taken == null) return null;
    // Seguir dos veces el mismo título deshace hasta lo que había al principio.
    final kept = old == null
        ? taken
        : GroupFollow(
            key: key,
            from: taken.from,
            playlistId: taken.playlistId,
            streamId: taken.streamId,
            at: taken.at,
            before: old.before,
          );
    _memory = _memory.copyWith(follows: {..._memory.follows, key: kept});
    await store.write(_memory);
    notifyListeners();
    return kept;
  }

  /// De quién tomé el avance de [key], si lo tomé y aún se puede deshacer.
  GroupFollow? followOf(String key) => _memory.follows[key];

  Future<void> undoFollow(String key) async {
    final f = _memory.follows[key];
    if (f == null) return;
    await progress.restore(f);
    _memory = _memory.copyWith(follows: {..._memory.follows}..remove(key));
    await store.write(_memory);
    notifyListeners();
  }

  // ── Lista común ───────────────────────────────────────────────────────────

  /// Añade un título de TMDb a la lista común. [poster] es la ruta en TMDb.
  Future<void> addToList({
    required bool isShow,
    required int tmdb,
    required String title,
    int? year,
    String poster = '',
  }) async {
    final m = _membership;
    if (m == null) return;
    final key = GroupListItem.keyOf(isShow: isShow, tmdb: tmdb);
    final old = _memory.list[key];
    if (old != null && old.isAlive) return;
    final now = _now;
    await _setList({
      ..._memory.list,
      key: SyncRecord(
        at: max(now, (old?.at ?? 0) + 1),
        data: {
          'n': title,
          if (year != null) 'y': year,
          if (poster.startsWith('/')) 'i': poster,
          'by': m.nick,
        },
        del: old?.del ?? 0,
        // Volver a añadir lo que alguien quitó vence a ese borrado.
        rev: old == null ? 0 : max(now, old.del + 1),
      ),
    });
  }

  Future<void> removeFromList(String key) async {
    final old = _memory.list[key];
    if (old == null || !old.isAlive) return;
    await _setList({
      ..._memory.list,
      key: old.copyWith(del: max(_now, old.stamp + 1)),
    });
  }

  /// «La vi» o «Me apunto» sobre un título de la lista; null la quita.
  Future<void> setMark(String key, GroupMark? mark) async {
    final old = _memory.marks[key];
    if (_markOf(old) == mark) return;
    final now = _now;
    _memory = _memory.copyWith(marks: {
      ..._memory.marks,
      key: mark == null
          ? old!.copyWith(del: max(now, old.stamp + 1))
          : SyncRecord(
              at: max(now, (old?.at ?? 0) + 1),
              data: {'m': mark == GroupMark.seen ? 's' : 'i'},
              del: old?.del ?? 0,
              rev: old == null ? 0 : max(now, old.del + 1),
            ),
    });
    await store.write(_memory);
    _changed();
  }

  /// De la lista, lo que está en mi catálogo y se puede abrir.
  Future<Set<String>> openable() =>
      progress.available([for (final i in list) i.key]);

  Future<void> _setList(SyncRecords next) async {
    _memory = _memory.copyWith(list: next);
    await store.write(_memory);
    _changed();
  }

  // ── Sincronizar ───────────────────────────────────────────────────────────

  /// Sincroniza ahora. Devuelve si terminó bien; el motivo queda en [error].
  /// Con [full] vuelve a leer quién está aunque no toque. [auto] es la
  /// consulta que la app hace sola: respeta el presupuesto del día; lo que
  /// pide el usuario solo se frena en el tope absoluto. Con [push] solo se
  /// sube lo mío, sin leer lo de los demás.
  Future<bool> sync({bool full = false, bool auto = false, bool push = false}) {
    final running = _running;
    if (running != null) return running;
    return _running = _guarded(full, auto, push).whenComplete(() {
      _running = null;
      notifyListeners();
    });
  }

  Future<bool> _guarded(bool full, bool auto, bool push) async {
    await load();
    final m = _membership;
    if (m == null || backend == null) return false;
    try {
      // Con la cuota agotada no sale ni una petición.
      if (quotaUntil != null) throw const GroupException(GroupError.quota);
      final u = usage;
      if (auto ? !budget.allowsAuto(u) : !budget.allowsRead(u)) return false;
      await _sync(m, full, auto, push);
      _error = null;
      return true;
    } on GroupException catch (e) {
      _error = e.error;
      if (e.error == GroupError.expelled || e.error == GroupError.gone) {
        await _ended(m, e.error);
      }
    } catch (e) {
      debugPrint('Grupo: sincronización (${e.runtimeType})');
      _error = GroupError.invalidResponse;
    }
    // Lo gastado en el intento también cuenta.
    await _keep();
    return false;
  }

  /// El servicio ya no me deja: o el grupo se borró o me expulsaron.
  Future<void> _ended(GroupMembership m, GroupError seen) async {
    var why = seen;
    if (seen == GroupError.expelled) {
      try {
        await _ask((b) => b.group(m.groupId));
      } on GroupException catch (e) {
        if (e.error == GroupError.gone) {
          why = GroupError.gone;
        } else if (e.error != GroupError.expelled) {
          // Sin poder comprobarlo no se tira nada: se verá la próxima vez.
          return;
        }
      }
    }
    await _forget(because: why);
  }

  /// Pone en [old] lo que trae un documento de otro miembro. Lo que no se
  /// entiende (otra clave, dañado, versión posterior, campos nuevos) se ignora
  /// sin borrar lo que ya se sabía.
  Future<GroupPeer> _read(
      GroupMembership m, GroupDoc doc, GroupPeer? old) async {
    final base = (old ?? GroupPeer(id: doc.memberId, hasHead: false))
        .copyWith(at: max(old?.at ?? 0, doc.at));
    final isHead = doc.part == GroupPart.head;
    GroupPeer bad(GroupPeerState state) => isHead
        ? base.copyWith(hasHead: true, state: state)
        : base;
    final j = await crypto.open(
        doc.blob, m.key, _context(m.groupId, doc.memberId, doc.part));
    if (j is! Map) return bad(GroupPeerState.damaged);
    final v = j['v'];
    if (v is int && v > format) return bad(GroupPeerState.newer);
    if (v != format) return bad(GroupPeerState.damaged);

    SyncRecords valid(Object? raw, bool Function(String) ok) => {
          for (final e in decodeRecords(raw).entries)
            if (ok(e.key)) e.key: e.value,
        };
    switch (doc.part) {
      case GroupPart.head:
        final member = j['member'];
        if (member is! Map) return bad(GroupPeerState.damaged);
        String text(Object? s, int max) =>
            s is String ? _short(s, max) : '';
        return base.copyWith(
          hasHead: true,
          state: GroupPeerState.ok,
          name: text(member['name'], maxNick),
          device: text(member['device'], 40),
          share: member['share'] == true,
        );
      case GroupPart.progress:
        return base.copyWith(
            progress: valid(j['records'], GroupContent.isValid));
      case GroupPart.list:
        return base.copyWith(
          list: valid(j['records'], _isListKey),
          marks: valid(j['marks'], _isListKey),
        );
    }
  }

  static bool _isListKey(String k) => RegExp(r'^(movie|tv)\|\d+$').hasMatch(k);

  Future<void> _sync(
      GroupMembership m, bool full, bool auto, bool push) async {
    await _measureSkew();
    final skew = _memory.skewMs;
    final here = _clock().millisecondsSinceEpoch;
    final now = here + skew;

    // Subir no es leer: lo de los demás llega con la consulta periódica o al
    // abrir la pantalla del grupo. Varios cambios suyos entre dos consultas
    // se leen una sola vez.
    final skipRead = push && !full && _memory.since != 0;

    // ¿Entró o salió alguien? Una lectura, de vez en cuando.
    var whole = _memory.since == 0;
    var ownerId = _memory.ownerId, gen = _memory.gen, checkedAt = _memory.checkedAt;
    if (!skipRead &&
        (full || whole || here - checkedAt >= checkEvery.inMilliseconds)) {
      final info = await _ask((b) => b.group(m.groupId));
      whole = whole || info.gen != gen;
      ownerId = info.ownerId;
      gen = info.gen;
      checkedAt = here;
    }

    // Lo nuevo de los demás; si cambió quién está, todo.
    final docs = skipRead
        ? const <GroupDoc>[]
        : await _ask(
            (b) => b.read(m.groupId, since: whole ? 0 : _memory.since));
    if (whole &&
        !docs.any(
            (d) => d.memberId == m.memberId && d.part == GroupPart.head)) {
      throw const GroupException(GroupError.expelled);
    }
    final peers = <String, GroupPeer>{};
    if (whole) {
      // Quien ya no tiene cabecera se fue; de los demás se conserva lo sabido
      // por si algo suyo no se puede leer ahora.
      for (final d in docs) {
        if (d.part == GroupPart.head && d.memberId != m.memberId) {
          final old = _memory.peers[d.memberId];
          if (old != null) peers[d.memberId] = old;
        }
      }
    } else {
      peers.addAll(_memory.peers);
    }
    var since = _memory.since;
    final present = {
      for (final d in docs)
        if (d.part == GroupPart.head) d.memberId,
    };
    for (final d in docs) {
      since = max(since, d.at);
      if (d.memberId == m.memberId) continue;
      if (whole && !present.contains(d.memberId)) continue;
      peers[d.memberId] = await _read(m, d, peers[d.memberId]);
    }

    // Mis avances: solo lo que hay en este aparato. Lo de los demás no se
    // mezcla con lo mío; se enseña aparte y se toma título a título ([follow]).
    final current = await progress.read();
    final items = {
      for (final e in current.entries)
        e.key: GroupProgress.itemOf(e.value, skew),
    };
    final seen = observeLocal(
      previous: _memory.progress,
      current: items,
      now: now,
      same: GroupContent.same,
    );
    final after = memoryAfter(
      merged: seen.records,
      local: seen,
      changes: const {},
      applied: const {},
    );

    // La lista es de todos: siempre se fusiona.
    final lists = [for (final p in peers.values) p.list];
    final list = withoutOldTombstones(
        mergeRecords([_memory.list, ...lists]), lists, now);

    // Se guarda antes de subir: si la subida falla, lo leído no se repite.
    _memory = _memory.copyWith(
      progress: after,
      list: list,
      peers: peers,
      ownerId: ownerId,
      gen: gen,
      since: since,
      checkedAt: checkedAt,
    );
    await store.write(_memory);

    // Mis tres documentos. Solo sube el que cambió, y no antes de lo que el
    // servicio admite: lo que quede pendiente sube en la siguiente pasada.
    final mine = <GroupPart, Map<String, dynamic>>{
      GroupPart.head: await _head(m),
      GroupPart.progress: {
        'v': format,
        'records': encodeRecords(
            m.share ? _newest(after.records, maxProgress) : const {}),
      },
      GroupPart.list: {
        'v': format,
        'records': encodeRecords(_newest(list, maxList)),
        // Solo de lo que sigue en la lista.
        'marks': encodeRecords({
          for (final e in _memory.marks.entries)
            if (e.value.isAlive && (list[e.key]?.isAlive ?? false))
              e.key: e.value,
        }),
      },
    };
    final gap = _backend.minWriteGap.inMilliseconds;
    var pending = false;
    for (final MapEntry(key: part, value: doc) in mine.entries) {
      final hash = _hash(doc);
      final known = _memory.uploaded[part.name];
      // La cabecera ya subió al crear o unirse; las otras, vacías, no hacen
      // falta hasta que tengan algo.
      if (hash == known || (known == null && _isEmpty(part, doc))) continue;
      final u = usage;
      final last = _memory.uploadedAt[part.name] ?? 0;
      if (here - last < gap ||
          (auto ? !budget.allowsAutoWrite(u) : !budget.allowsWrite(u))) {
        pending = true;
        continue;
      }
      final blob = await _seal(m, part, doc);
      await _ask((b) => b.put(m.groupId, part, blob));
      _memory = _memory.copyWith(
        uploaded: {..._memory.uploaded, part.name: hash},
        uploadedAt: {..._memory.uploadedAt, part.name: here},
      );
    }
    _pending = pending;
    _memory = _memory.copyWith(lastAt: here);
    await store.write(_memory);
  }

  static bool _isEmpty(GroupPart part, Map<String, dynamic> doc) =>
      part != GroupPart.head &&
      (doc['records'] as Map).isEmpty &&
      ((doc['marks'] as Map?)?.isEmpty ?? true);

  /// Los [limit] más recientes, siempre en el mismo orden: el mismo contenido
  /// en otro orden no es un cambio.
  static SyncRecords _newest(SyncRecords records, int limit) {
    var keys = records.keys.toList();
    if (keys.length > limit) {
      keys.sort((a, b) {
        final x = records[a]!, y = records[b]!;
        final d = max(y.stamp, y.del).compareTo(max(x.stamp, x.del));
        return d != 0 ? d : a.compareTo(b);
      });
      keys = keys.sublist(0, limit);
    }
    return {for (final k in keys..sort()) k: records[k]!};
  }
}
