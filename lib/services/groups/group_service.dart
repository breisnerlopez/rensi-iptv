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
import 'package:rensi_iptv/services/groups/group_person.dart';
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

/// Un aparato de un miembro.
class GroupMemberDevice {
  const GroupMemberDevice({
    required this.id,
    required this.name,
    this.isThis = false,
    this.isOwner = false,
  });

  final String id;

  /// Nombre comercial («Chromecast»).
  final String name;

  /// Es este aparato.
  final bool isThis;

  /// Es el que lleva el grupo.
  final bool isOwner;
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

/// Una cita para ver algo a la vez.
class GroupDate {
  const GroupDate({
    required this.key,
    required this.title,
    required this.at,
    this.year,
    this.by = '',
  });

  /// Qué se va a ver: la identidad común del contenido (la de
  /// [GroupActivity.key]).
  final String key;
  final String title;
  final int? year;

  /// Cuándo se empieza, en la hora de ESTE aparato, ya corregida con la del
  /// servicio: la cuenta atrás hasta [at] termina a la vez en todos, aunque
  /// algún reloj vaya mal.
  final DateTime at;

  /// Apodo de quien la propuso.
  final String by;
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
    this.persons = const GroupPersonStore(),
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
          links: TraktService.instance.store,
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
  final GroupPersonStore persons;
  final GroupBudget budget;
  final Future<String> Function() _deviceName;
  final DateTime Function() _clock;
  final Random _random;

  static const format = 1;
  static const maxMembers = GroupBackend.maxPersons;
  static const maxDevicesPerMember = GroupBackend.maxDevicesPerPerson;

  /// La invitación para otro aparato mío: algo menos de lo que admite el
  /// servicio, por si los relojes no coinciden.
  static const deviceInviteLife = Duration(minutes: 9);
  static const maxNick = 20;
  static const maxName = 30;
  static const inviteLife = Duration(hours: 48);
  static const maxProgress = 100;

  /// Cuántos cambios de clave puede haberse perdido un aparato apagado y
  /// aun así tomar la vigente.
  static const maxKeyJump = 1000;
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
    final here = _clock().millisecondsSinceEpoch;
    // La cuota se renueva cada día: una espera más larga es de un reloj que
    // iba adelantado y ya no.
    return until > here && until - here <= _quotaWait.inMilliseconds
        ? DateTime.fromMillisecondsSinceEpoch(until)
        : null;
  }

  static const _quotaWait = Duration(hours: 26);

  /// Ha pasado [every] desde [last] (ms de este aparato). Si el reloj fue
  /// hacia atrás, también: esperar a que «alcance» podría ser no volver nunca.
  static bool _due(int here, int last, int every) =>
      here < last || here - last >= every;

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
  GroupMemory _fresh(
          GroupMembership m, String ownerId, Map<String, dynamic> head) =>
      GroupMemory(
        ownerId: ownerId,
        usage: _memory.usage,
        skewMs: _memory.skewMs,
        hidden: _memory.hidden,
        device: '${(head['member'] as Map)['device']}',
        uploaded: {GroupPart.head.name: _stampOf(m, GroupPart.head, head)},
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

  /// Los aparatos de cada persona, sin contar este.
  Map<String, List<GroupPeer>> get _byPerson {
    final out = <String, List<GroupPeer>>{};
    for (final p in _memory.peers.values) {
      if (p.hasHead) (out[p.personId] ??= []).add(p);
    }
    for (final devices in out.values) {
      devices.sort((a, b) {
        final d = b.headAt.compareTo(a.headAt);
        return d != 0 ? d : a.id.compareTo(b.id);
      });
    }
    return out;
  }

  /// Los otros aparatos de una persona (los míos, sin este).
  List<GroupPeer> _devices(String memberId) =>
      _byPerson[memberId] ?? const [];

  bool _isMe(String memberId) => memberId == _membership?.person;

  /// Yo primero; los demás, por nombre. Una persona con varios aparatos es
  /// un solo miembro. Cuándo se conectó cada uno no se enseña: el grupo es
  /// para recomendar, no para vigilar.
  List<GroupMember> get members {
    final m = _membership;
    if (m == null) return const [];
    final by = _byPerson;
    final mine = by.remove(m.person) ?? const <GroupPeer>[];
    final others = [
      for (final e in by.entries)
        GroupMember(
          id: e.key,
          // Manda lo último que dijo desde cualquiera de sus aparatos.
          name: e.value.first.name,
          devices: [
            for (final d in e.value)
              if (d.device.isNotEmpty) d.device,
          ],
          isOwner: e.value.any((d) => d.id == _memory.ownerId),
          share: e.value.any((d) => d.share),
          state: e.value.first.state,
        ),
    ]..sort((a, b) {
        final d = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        return d != 0 ? d : a.id.compareTo(b.id);
      });
    return [
      GroupMember(
        id: m.person,
        name: m.nick,
        isMe: true,
        devices: [
          if (_memory.device.isNotEmpty) _memory.device,
          for (final d in mine)
            if (d.device.isNotEmpty) d.device,
        ],
        isOwner: m.isOwner || mine.any((d) => d.id == _memory.ownerId),
        share: m.share,
      ),
      ...others,
    ];
  }

  /// Los aparatos de un miembro, este primero. Con ellos se quita uno que ya
  /// no se usa ([removeDevice]).
  List<GroupMemberDevice> devicesOf(String memberId) {
    final m = _membership;
    if (m == null) return const [];
    return [
      if (_isMe(memberId))
        GroupMemberDevice(
          id: m.memberId,
          name: _memory.device,
          isThis: true,
          isOwner: m.isOwner,
        ),
      for (final d in _devices(memberId))
        GroupMemberDevice(
          id: d.id,
          name: d.device,
          isOwner: d.id == _memory.ownerId,
        ),
    ];
  }

  /// Lo que ha visto una persona desde todos sus aparatos: de cada título,
  /// lo más reciente.
  SyncRecords _progressOf(String memberId) => mergeRecords([
        if (_isMe(memberId)) _shared(_memory.progress.records),
        for (final d in _devices(memberId)) d.progress,
      ]);

  /// Lo que ha visto un miembro, de lo más reciente a lo más antiguo.
  List<GroupActivity> activityOf(String memberId, {int limit = 50}) {
    final records = _progressOf(memberId);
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

  /// Quién dice [mark] de un título: cada persona una vez, con lo último que
  /// dijo desde cualquiera de sus aparatos. Sin contarme a mí.
  List<String> _who(String key, GroupMark mark) => [
        for (final e in _byPerson.entries)
          if (!_isMe(e.key) &&
              e.value.first.name.isNotEmpty &&
              _markOf(mergeRecords([for (final d in e.value) d.marks])[key]) ==
                  mark)
            e.value.first.name,
      ]..sort();

  /// Mi marca: la de este aparato o la de otro mío, la más reciente.
  SyncRecord? _myMark(String key) => mergeRecords([
        _memory.marks,
        for (final d in _devices(_membership?.person ?? '')) d.marks,
      ])[key];

  /// La lista común, lo último añadido primero.
  List<GroupListItem> get list => [
        for (final e in _memory.list.entries)
          if (e.value.isAlive)
            GroupListItem(
              mine: _markOf(_myMark(e.key)),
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
        // Para que quien lleva el grupo me pueda dar la clave nueva.
        'box': base64Encode(await crypto.boxPublic(m.box)),
      };

  /// Lo que identifica una subida: el contenido y la clave con la que va. Si
  /// cambia la clave, todo vuelve a subir. Quien lleva el grupo, además,
  /// reescribe su cabecera cada semana: es su señal de que sigue ahí.
  String _stampOf(
      GroupMembership m, GroupPart part, Map<String, dynamic> doc) {
    final beat = part == GroupPart.head && m.isOwner
        ? '|${_now ~/ GroupBackend.ownerBeat.inMilliseconds}'
        : '';
    return '${_hash(doc)}|${m.epoch}$beat';
  }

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

  /// Quién soy en los grupos: la semilla guardada (la que viaja en la copia)
  /// o una nueva.
  Future<GroupPerson> _person() async {
    final known = GroupPerson.tryDecode(await persons.read());
    if (known != null) return known;
    final fresh = GroupPerson(crypto.randomBytes(32));
    await persons.write(fresh.encode());
    return fresh;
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
    final person = await _person();
    final m = GroupMembership(
      groupId: crypto.randomId(),
      keys: [crypto.newGroupKey()],
      memberId: me,
      person: person.id,
      seed: person.seed,
      box: crypto.randomBytes(32),
      name: _short(name, maxName),
      nick: _short(nick, maxNick),
      isOwner: true,
      share: share,
    );
    final meta =
        await crypto.seal({'name': m.name}, m.key, _context(m.groupId, 'meta'));
    final plain = await _head(m);
    final head = await _seal(m, GroupPart.head, plain);
    await _ask((b) => b.createGroup(
          m.groupId,
          meta,
          head,
          GroupSeat(person: person.id, lock: person.lock(0)),
        ));
    _memory = _fresh(m, me, plain);
    ended = null;
    await store.write(_memory);
    await _save(m);
    await sync();
  }

  Future<GroupInviteCode> _invite(
    GroupMembership m, {
    required Duration life,
    required bool forDevice,
  }) async {
    await _measureSkew();
    final code = GroupCode.generate();
    final keys = await crypto.keysOf(code);
    final expires = _now + life.inMilliseconds;
    final wrapped = await crypto.wrapKey(
      Uint8List.fromList([...m.key, if (forDevice) ...m.seed]),
      keys,
    );
    await _ask((b) => b.putInvite(GroupInvite(
          id: keys.inviteId,
          groupId: m.groupId,
          wrappedKey: wrapped,
          expires: DateTime.fromMillisecondsSinceEpoch(expires),
          person: forDevice ? m.person : '',
        )));
    if (forDevice) return GroupInviteCode(code, _local(expires));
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

  /// Crea una invitación nueva para alguien que aún no está; la anterior
  /// deja de valer. Solo el aparato que lleva el grupo.
  Future<GroupInviteCode> invite() async {
    final m = _membership;
    if (m == null || !m.isOwner) {
      throw const GroupException(GroupError.notOwner);
    }
    return _invite(m, life: inviteLife, forDevice: false);
  }

  /// Un código para meter OTRO APARATO MÍO (la TV desde el móvil): quien
  /// entra con él es el mismo miembro, no uno nuevo. Dura unos minutos y
  /// sirve una sola vez. Lo puede crear cualquier miembro; no se guarda.
  Future<GroupInviteCode> inviteDevice() async {
    final m = _membership;
    if (m == null) throw const GroupException(GroupError.expelled);
    return _invite(m, life: deviceInviteLife, forDevice: true);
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

  /// Entra en un grupo con un código. Con el de quien lo lleva, como alguien
  /// nuevo; si ya estuve (restauré una copia en este aparato), vuelvo a mi
  /// sitio. Con el de otro aparato mío ([inviteDevice]), como yo mismo.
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
    final payload = await crypto.unwrapKey(invite.wrappedKey, keys);
    if (payload == null ||
        payload.length != (invite.isForDevice ? 64 : 32)) {
      throw const GroupException(GroupError.badCode);
    }
    final key = Uint8List.sublistView(payload, 0, 32);
    final info = await _ask((b) => b.group(invite.groupId));
    final name =
        await _nameIn(info.meta, invite.groupId, [Uint8List.fromList(key)]);

    // Quién soy: con el código de otro aparato mío, la persona que viene en
    // él (y se queda como la de este aparato).
    final GroupPerson person;
    final GroupSeat seat;
    if (invite.isForDevice) {
      person = GroupPerson(Uint8List.fromList(payload.sublist(32)));
      if (person.id != invite.person) {
        throw const GroupException(GroupError.badCode);
      }
      await persons.write(person.encode());
      seat = GroupSeat(person: person.id, lock: person.lock(0));
    } else {
      person = await _person();
      final known = await _ask((b) => b.seat(invite.groupId, person.id));
      seat = known == null
          ? GroupSeat(person: person.id, lock: person.lock(0))
          // Ya estuve: abro el candado de mi sitio y dejo el siguiente.
          : GroupSeat(
              person: person.id,
              lock: person.lock(known.index + 1),
              index: known.index + 1,
              proof: person.proof(known.index),
            );
    }
    final returning = invite.isForDevice || seat.proof.isNotEmpty;
    final m = GroupMembership(
      groupId: invite.groupId,
      keys: [Uint8List.fromList(key)],
      memberId: me,
      person: person.id,
      seed: person.seed,
      box: crypto.randomBytes(32),
      name: name ?? '',
      nick: _short(nick, maxNick),
      share: share,
    );
    final plain = await _head(m);
    final head = await _seal(m, GroupPart.head, plain);
    // Si no me deja, el servicio dice por qué: vetado, lleno, o una
    // invitación que dejó de valer entretanto.
    await _ask((b) => b.join(invite, head, seat));
    _memory = _fresh(m, info.ownerId, plain);
    ended = null;
    await store.write(_memory);
    await _save(m);
    await sync();
    // Soy alguien que ya estaba: me llamo como me llamaba.
    final mine = _devices(person.id);
    if (returning && mine.isNotEmpty && mine.first.name.isNotEmpty) {
      await _save(_membership!.copyWith(nick: mine.first.name));
    }
  }

  // ── Salir, expulsar, borrar ───────────────────────────────────────────────

  Future<void> _forget({GroupError? because}) async {
    await secrets.delete();
    _membership = null;
    // El gasto y la cuota son del aparato, no del grupo: se conservan.
    _memory = GroupMemory(
      usage: _memory.usage,
      quotaUntil: _memory.quotaUntil,
      hidden: _memory.hidden,
    );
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

  /// Quita a un miembro, con todos sus aparatos: no puede volver con esas
  /// identidades, la invitación viva se anula para que tampoco vuelva con
  /// otra, y el grupo cambia de clave: no recibirá nada nuevo.
  Future<void> expel(String memberId) async {
    final m = _membership;
    if (m == null || !m.isOwner || _isMe(memberId)) {
      throw const GroupException(GroupError.notOwner);
    }
    await _running?.catchError((_) => false);
    // No depende de poder leer lo que esa persona haya subido: quién está lo
    // dice el servicio ([_finishExpelling]).
    // Lo primero, que no haya por dónde volver: la invitación viva se anula
    // antes de quitarle, no después.
    await revokeInvite();
    // Queda apuntado: si la red falla a medias, ni recibe la clave nueva ni
    // se queda dentro; se termina en la siguiente sincronización.
    _memory =
        _memory.copyWith(expelling: {..._memory.expelling, memberId});
    await store.write(_memory);
    await _rekey();
    _changed();
    await _finishExpelling();
  }

  /// Quita del todo a quienes están apuntados en [GroupMemory.expelling]:
  /// todos sus aparatos, también los que entraran mientras tanto.
  Future<void> _finishExpelling() async {
    final m = _membership;
    if (m == null || !m.isOwner || _memory.expelling.isEmpty) return;
    for (final person in _memory.expelling.toList()) {
      var done = false;
      for (var round = 0; round < 3 && !done; round++) {
        // Quién está de verdad, según el servicio: de qué persona es cada
        // aparato va en claro en su cabecera, no hace falta abrir nada. Así
        // también sale el que metiera con un código propio justo antes.
        final all = await _ask((b) => b.read(m.groupId));
        final devices = {
          for (final d in all)
            if (d.part == GroupPart.head &&
                d.memberId != m.memberId &&
                (d.person == person || d.memberId == person))
              d.memberId,
          for (final p in _memory.peers.values)
            if (p.personId == person) p.id,
        };
        for (final id in devices) {
          await _ask((b) => b.remove(m.groupId, id, ban: true));
          _memory = _memory.copyWith(peers: {..._memory.peers}..remove(id));
          await store.write(_memory);
        }
        done = await _ask((b) => b.seat(m.groupId, person)) == null;
      }
      // Si aún quedara alguno, sigue apuntado: se repite en la siguiente.
      if (!done) continue;
      _memory = _memory.copyWith(
          expelling: {..._memory.expelling}..remove(person));
      await store.write(_memory);
    }
    notifyListeners();
  }

  /// Quita un aparato que ya no se usa: otro de los míos (el que quedó tras
  /// reinstalar, por ejemplo) o, si llevo el grupo, el de cualquiera. No es
  /// una expulsión: puede volver a entrar.
  Future<void> removeDevice(String deviceId) async {
    final m = _membership;
    final target = _memory.peers[deviceId];
    if (m == null || target == null || deviceId == m.memberId) {
      throw const GroupException(GroupError.notOwner);
    }
    if (!m.isOwner && target.personId != m.person) {
      throw const GroupException(GroupError.notOwner);
    }
    await _running?.catchError((_) => false);
    await _ask((b) => b.remove(m.groupId, deviceId));
    _memory = _memory.copyWith(peers: {..._memory.peers}..remove(deviceId));
    await store.write(_memory);
    notifyListeners();
  }

  /// Paso el grupo a otro miembro (a su aparato más activo), o a otro
  /// aparato mío. Desde entonces es ese aparato el que invita y quita.
  Future<void> transferOwnership(String memberId) async {
    final m = _membership;
    final devices = _devices(memberId);
    if (m == null || !m.isOwner || devices.isEmpty) {
      throw const GroupException(GroupError.notOwner);
    }
    await _running?.catchError((_) => false);
    final target = devices.first.id;
    await _ask((b) => b.transfer(m.groupId, target));
    final old = m.inviteId;
    _memory = _memory.copyWith(ownerId: target, keysDoc: const {});
    await store.write(_memory);
    await _save(m.copyWith(
        isOwner: false, inviteCode: '', inviteId: '', inviteExpires: 0));
    if (old.isNotEmpty) {
      try {
        await _ask((b) => b.deleteInvite(old));
      } on GroupException {
        // Caduca sola.
      }
    }
    _changed();
  }

  // ── Clave nueva ───────────────────────────────────────────────────────────

  static String _boxContext(String groupId, String deviceId, int epoch) =>
      'clave|$groupId|$deviceId|$epoch';

  Future<Map<String, String>> _wraps(
      GroupMembership m, Iterable<GroupPeer> devices) async {
    final out = <String, String>{};
    for (final d in devices) {
      try {
        final to = base64Decode(d.box);
        if (to.length != 32) continue;
        out[d.id] = base64Encode(await crypto.box(
            m.key, to, _boxContext(m.groupId, d.id, m.epoch)));
      } catch (_) {
        // Sin clave pública válida no se le puede dar: la pedirá al volver a
        // entrar.
      }
    }
    return out;
  }

  /// Cambia la clave del grupo y la reparte a los aparatos que quedan.
  Future<void> _rekey() async {
    final m = _membership;
    if (m == null || !m.isOwner) return;
    final next = m.copyWith(
      keys: [...m.keys, crypto.newGroupKey()],
      epoch: m.epoch + 1,
    );
    final doc = <String, dynamic>{
      'v': format,
      'e': next.epoch,
      'w': await _wraps(
          next,
          _memory.peers.values.where(
              (p) => p.hasHead && !_memory.expelling.contains(p.personId))),
    };
    // Primero el reparto, luego la clave: si se corta en medio, al volver se
    // reparte la que quedó guardada.
    _memory = _memory.copyWith(keysDoc: doc);
    await store.write(_memory);
    await _save(next);
  }

  /// Si llevo el grupo y hubo cambio de clave: que ningún aparato presente se
  /// quede sin ella (el que entró con una invitación anterior, o todos si
  /// acabo de recibir el grupo).
  Future<void> _cover(GroupMembership m) async {
    if (!m.isOwner || m.epoch == 0) return;
    final doc = _memory.keysDoc;
    final known = doc['e'] == m.epoch && doc['w'] is Map
        ? (doc['w'] as Map).cast<String, String>()
        : const <String, String>{};
    final present = {
      for (final p in _memory.peers.values)
        if (p.hasHead && !_memory.expelling.contains(p.personId)) p.id: p,
    };
    final missing = [
      for (final p in present.values)
        if (!known.containsKey(p.id) && p.box.isNotEmpty) p,
    ];
    final gone = known.keys.where((id) => !present.containsKey(id)).toList();
    if (missing.isEmpty && gone.isEmpty && doc['e'] == m.epoch) return;
    _memory = _memory.copyWith(keysDoc: {
      'v': format,
      'e': m.epoch,
      'w': {
        for (final e in known.entries)
          if (present.containsKey(e.key)) e.key: e.value,
        ...await _wraps(m, missing),
      },
    });
  }

  /// Lo que reparte quien lleva el grupo: si trae una clave más nueva para
  /// mí, la tomo.
  Future<GroupMembership> _takeKey(GroupMembership m, GroupDoc doc) async {
    try {
      final j = jsonDecode(utf8.decode(doc.blob));
      if (j is! Map || j['v'] != format) return m;
      final epoch = j['e'], mine = (j['w'] as Map?)?[m.memberId];
      if (epoch is! int || mine is! String) return m;
      // Ni hacia atrás ni a saltos imposibles: con un número de clave
      // desmesurado, quien llevara después el grupo no podría cambiarla.
      if (epoch <= m.epoch || epoch > m.epoch + maxKeyJump) return m;
      final key = await crypto.unbox(base64Decode(mine), m.box,
          _boxContext(m.groupId, m.memberId, epoch));
      if (key == null || key.length != 32) return m;
      final next = m.copyWith(keys: [...m.keys, key], epoch: epoch);
      await _save(next);
      return next;
    } catch (_) {
      return m;
    }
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

  /// Me pongo en [key] donde iba [memberId] —o donde iba yo en otro aparato
  /// mío, con mi propio id—. Solo cuando lo pido y título a título: nada
  /// llega solo a mi «Seguir viendo». Null si ese título no está en mi
  /// catálogo.
  Future<GroupFollow?> follow(String memberId, String key) async {
    final record = _progressOf(memberId)[key];
    if (record == null || !record.isAlive) return null;
    final devices = _devices(memberId);
    final old = _memory.follows[key];
    final taken = await progress.take(
      key,
      record.data!,
      // Si es de otro aparato mío, de mí.
      from: _isMe(memberId) || devices.isEmpty
          ? (_membership?.nick ?? '')
          : devices.first.name,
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

  // ── «Ver a la vez»: la cita ───────────────────────────────────────────────

  /// Una cita deja de enseñarse cuando ya habría terminado.
  static const dateLinger = Duration(hours: 6);
  static const maxDates = 20;

  /// Las citas que vienen, la más cercana primero. Son de todo el grupo y
  /// llegan con la lista, sin lecturas de más. La cuenta atrás es local:
  /// `date.at.difference(DateTime.now())`.
  List<GroupDate> get dates {
    final from = _now - dateLinger.inMilliseconds;
    return [
      for (final e in _memory.dates.entries)
        if (e.value.isAlive && _startOf(e.value) >= from)
          GroupDate(
            key: e.key,
            title: '${e.value.data!['n'] ?? ''}',
            year: e.value.data!['y'] is int ? e.value.data!['y'] as int : null,
            at: _local(_startOf(e.value)),
            by: '${e.value.data!['by'] ?? ''}',
          ),
    ]..sort((a, b) => a.at.compareTo(b.at));
  }

  static int _startOf(SyncRecord r) =>
      r.data?['t'] is int ? r.data!['t'] as int : 0;

  /// Propone ver [key] a la vez a las [at] (hora de este aparato). Proponer
  /// otra hora para el mismo título sustituye la anterior.
  Future<void> proposeDate({
    required String key,
    required String title,
    required DateTime at,
    int? year,
  }) async {
    final m = _membership;
    if (m == null || !GroupContent.isValid(key)) return;
    final old = _memory.dates[key];
    final now = _now;
    await _setDates({
      ..._memory.dates,
      key: SyncRecord(
        at: max(now, (old?.at ?? 0) + 1),
        data: {
          'n': _short(title, 120),
          if (year != null) 'y': year,
          't': at.millisecondsSinceEpoch + _memory.skewMs,
          'by': m.nick,
        },
        del: old?.del ?? 0,
        rev: old == null ? 0 : max(now, old.del + 1),
      ),
    });
  }

  Future<void> cancelDate(String key) async {
    final old = _memory.dates[key];
    if (old == null || !old.isAlive) return;
    await _setDates({
      ..._memory.dates,
      key: old.copyWith(del: max(_now, old.stamp + 1)),
    });
  }

  Future<void> _setDates(SyncRecords next) async {
    _memory = _memory.copyWith(dates: next);
    await store.write(_memory);
    _changed();
  }

  // ── Lo que necesita el canal de «Ver a la vez» (`GroupWatch`) ─────────────

  /// La hora del servicio (ms), que es la que comparten todos los aparatos.
  int get sharedNow => _now;

  /// Una hora del servicio, en la de este aparato.
  DateTime localOf(int shared) => _local(shared);

  /// Una petición al servicio con las mismas garantías que las demás: se
  /// cuenta, y con la cuota agotada no sale.
  Future<T> request<T>(Future<T> Function(GroupBackend b) work) => _ask(work);

  /// Cifra algo mío para el grupo, atado a este aparato y a su [purpose].
  Future<Uint8List> sealAs(String purpose, Map<String, dynamic> doc) {
    final m = _membership;
    if (m == null) throw const GroupException(GroupError.expelled);
    return crypto.seal(doc, m.key, '${m.groupId}|${m.memberId}|$purpose');
  }

  /// Abre algo que cifró el aparato [deviceId]; null si no se puede.
  Future<Object?> openAs(
      String deviceId, String purpose, Uint8List blob) async {
    final m = _membership;
    if (m == null) return null;
    for (final key in m.keys.reversed) {
      final j =
          await crypto.open(blob, key, '${m.groupId}|$deviceId|$purpose');
      if (j != null) return j;
    }
    return null;
  }

  /// De quién es un aparato; null si no es de nadie que se conozca.
  GroupMember? memberOfDevice(String deviceId) {
    final person = deviceId == _membership?.memberId
        ? _membership?.person
        : _memory.peers[deviceId]?.personId;
    if (person == null) return null;
    for (final m in members) {
      if (m.id == person) return m;
    }
    return null;
  }

  // ── No compartir este título ──────────────────────────────────────────────

  /// Lo que he pedido no compartir, por clave de contenido (la de
  /// [GroupActivity.key]).
  Set<String> get hidden => _memory.hidden;

  bool isHidden(String key) => _memory.hidden.contains(key);

  /// «No compartir este título»: deja de salir en mi actividad, también lo
  /// que ya había subido. Solo afecta a lo que ven los demás.
  Future<void> setHidden(String key, bool hide) async {
    if (isHidden(key) == hide) return;
    _memory = _memory.copyWith(
      hidden: hide
          ? {..._memory.hidden, key}
          : ({..._memory.hidden}..remove(key)),
    );
    await store.write(_memory);
    if (hasGroup) {
      _changed();
    } else {
      notifyListeners();
    }
  }

  /// De mis avances, lo que los demás pueden ver.
  SyncRecords _shared(SyncRecords mine) {
    final m = _membership;
    if (m == null || !m.share) return const {};
    if (_memory.hidden.isEmpty) return mine;
    return {
      for (final e in mine.entries)
        if (!_memory.hidden.contains(e.key)) e.key: e.value,
    };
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
    final isHead = doc.part == GroupPart.head;
    final base = (old ?? GroupPeer(id: doc.memberId, hasHead: false)).copyWith(
      at: max(old?.at ?? 0, doc.written),
      // De qué persona es lo dice el servicio, que es quien lo comprueba.
      person: isHead && doc.person.isNotEmpty ? doc.person : null,
      headAt: isHead ? doc.written : null,
    );
    GroupPeer bad(GroupPeerState state) => isHead
        ? base.copyWith(hasHead: true, state: state)
        : base;
    // Con la clave vigente o, si aún no lo ha vuelto a subir, con una
    // anterior.
    Object? j;
    final context = _context(m.groupId, doc.memberId, doc.part);
    for (final key in m.keys.reversed) {
      j = await crypto.open(doc.blob, key, context);
      if (j != null) break;
    }
    if (j is! Map) return bad(GroupPeerState.damaged);
    final v = j['v'];
    if (v is int && v > format) return bad(GroupPeerState.newer);
    if (v != format) return bad(GroupPeerState.damaged);

    // Nada de lo que trae otro se acepta sin acotar: ni fechas que aún no
    // han llegado (harían el registro imborrable, o desplazarían a los
    // demás), ni más registros de los que un aparato honrado sube, ni
    // contenidos enormes. La hora de referencia es la que puso el servicio
    // al documento, no la de nadie.
    final written = doc.written > 0 ? doc.written : _now;
    SyncRecords valid(Object? raw, _Kind kind, int limit) => _newest({
          for (final e in decodeRecords(raw).entries)
            if (_sane(kind, e.key, e.value, written)) e.key: e.value,
        }, limit);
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
          box: j['box'] is String && (j['box'] as String).length <= 64
              ? j['box'] as String
              : '',
        );
      case GroupPart.progress:
        return base.copyWith(
            progress: valid(j['records'], _Kind.progress, maxProgress));
      case GroupPart.list:
        return base.copyWith(
          list: valid(j['records'], _Kind.list, maxList),
          marks: valid(j['marks'], _Kind.mark, maxList),
          dates: valid(j['dates'], _Kind.date, maxDates),
        );
      case GroupPart.keys:
        return base;
    }
  }

  static bool _isListKey(String k) =>
      RegExp(r'^(movie|tv)\|\d{1,12}$').hasMatch(k);

  /// Lo que puede adelantarse una fecha ajena a la del servicio (relojes
  /// mal puestos al ver algo) sin dejar de creerla.
  static const _futureSlack = Duration(days: 1);

  /// El único sitio donde se decide si un registro que subió OTRO se acepta.
  /// Nada de lo que trae se da por bueno: ni las fechas, ni los tipos, ni los
  /// tamaños. [written] es la hora que el servicio puso al documento.
  ///
  /// - Las tres fechas del registro: entre 0 y [written] + un día.
  /// - El contenido: un mapa plano; cada campo de su tipo, con su tipo y su
  ///   rango (textos cortos; años de cuatro cifras;
  ///   posiciones y duraciones entre 0 y [_maxMedia]; la hora de una cita,
  ///   entre un año antes y un año después). Nada anidado: un contenido con
  ///   miles de niveles no llega a recorrerse.
  @visibleForTesting
  static bool saneRecord(String kind, String key, SyncRecord r, int written) =>
      _sane(_Kind.values.byName(kind), key, r, written);

  static bool _sane(_Kind kind, String key, SyncRecord r, int written) {
    final latest = written + _futureSlack.inMilliseconds;
    if (key.length > 200) return false;
    if (r.at < 0 || r.del < 0 || r.rev < 0) return false;
    if (r.at > latest || r.del > latest || r.rev > latest) return false;
    final keyOk = switch (kind) {
      _Kind.progress || _Kind.date => GroupContent.isValid(key),
      _Kind.list || _Kind.mark => _isListKey(key),
    };
    if (!keyOk) return false;
    final data = r.data;
    if (data == null) return true;
    bool text(Object? v, int max, {bool required = false}) =>
        v == null ? !required : v is String && v.length <= max;
    bool whole(Object? v, int min, int max, {bool required = false}) =>
        v == null ? !required : v is int && v >= min && v <= max;
    // Un campo que esta versión no conoce (lo añadió una posterior) no
    // invalida el registro, pero tampoco se acepta cualquier cosa en él:
    // pocos, de nombre corto y con un valor simple y acotado.
    bool only(Set<String> fields) =>
        data.length <= 12 &&
        data.entries.every((e) =>
            fields.contains(e.key) ||
            (e.key.length <= 16 &&
                (e.value == null ||
                    e.value is bool ||
                    (e.value is String && (e.value as String).length <= 300) ||
                    (e.value is int &&
                        (e.value as int) >= -_maxSafe &&
                        (e.value as int) <= _maxSafe))));
    const year = 365 * 24 * 3600 * 1000;
    return switch (kind) {
      _Kind.progress => only(const {'n', 'y', 'p', 'd', 'w'}) &&
          text(data['n'], 300) &&
          whole(data['y'], 1800, 2300) &&
          whole(data['p'], 0, _maxMedia, required: true) &&
          whole(data['d'], 0, _maxMedia, required: true) &&
          whole(data['w'], 0, 1),
      _Kind.list => only(const {'n', 'y', 'i', 'by'}) &&
          text(data['n'], 300) &&
          whole(data['y'], 1800, 2300) &&
          text(data['i'], 200) &&
          text(data['by'], 60),
      _Kind.mark =>
        only(const {'m'}) && (data['m'] == 's' || data['m'] == 'i'),
      _Kind.date => only(const {'n', 'y', 't', 'by'}) &&
          text(data['n'], 300) &&
          whole(data['y'], 1800, 2300) &&
          whole(data['t'], written - year, written + year, required: true) &&
          text(data['by'], 60),
    };
  }

  /// Enteros que cualquier plataforma representa sin pérdida.
  static const _maxSafe = 9007199254740991;

  /// Lo más que dura algo que se ve: dos días, en milisegundos.
  static const _maxMedia = 2 * 24 * 3600 * 1000;

  /// Lo que se recuerda de la lista y de las citas, por mucho que llegue.
  static const _maxKept = 4;

  /// El nombre del grupo, con la primera de [keys] que lo abra; null si
  /// ninguna.
  Future<String?> _nameIn(
      Uint8List meta, String groupId, List<Uint8List> keys) async {
    for (final key in keys.reversed) {
      final j = await crypto.open(meta, key, _context(groupId, 'meta'));
      if (j is Map && j['name'] is String) {
        return _short(j['name'] as String, maxName);
      }
    }
    return null;
  }

  Future<void> _sync(
      GroupMembership joined, bool full, bool auto, bool push) async {
    var m = joined;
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
    var checked = false;
    Uint8List? meta;
    Future<void> check() async {
      final info = await _ask((b) => b.group(m.groupId));
      whole = whole || info.gen != gen;
      ownerId = info.ownerId;
      gen = info.gen;
      checkedAt = here;
      checked = true;
      // Llevar el grupo puede llegarme (me lo pasan) o irse (lo recogió otro
      // tras mucho sin dar señal).
      if (m.isOwner != (ownerId == m.memberId)) {
        final mine = ownerId == m.memberId;
        // Si ya no lo llevo, mi invitación dejó de valer.
        m = mine
            ? m.copyWith(isOwner: true)
            : m.copyWith(
                isOwner: false,
                inviteCode: '',
                inviteId: '',
                inviteExpires: 0,
              );
        await _save(m);
      }
      meta = info.meta;
    }

    if (!skipRead &&
        (full ||
            whole ||
            _due(here, checkedAt, checkEvery.inMilliseconds))) {
      await check();
    }

    // Lo nuevo de los demás; si cambió quién está, todo.
    var docs = skipRead
        ? const <GroupDoc>[]
        : await _ask(
            (b) => b.read(m.groupId, since: whole ? 0 : _memory.since));
    // Un reparto de clave de alguien que no me consta que lleve el grupo:
    // puede que haya cambiado de manos. Se comprueba antes de hacerle caso.
    if (!checked &&
        docs.any((d) =>
            d.part == GroupPart.keys &&
            d.memberId != ownerId &&
            d.memberId != m.memberId)) {
      final before = whole;
      await check();
      if (whole && !before) {
        docs = await _ask((b) => b.read(m.groupId));
      }
    }
    // La clave nueva, antes que nada: lo demás puede venir ya cifrado con
    // ella.
    for (final d in docs) {
      if (d.part == GroupPart.keys && d.memberId == ownerId) {
        m = await _takeKey(m, d);
      }
    }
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
    // Lo recién escrito no da por leído lo anterior: otra escritura de esos
    // mismos segundos puede no haber asomado aún. Se vuelve a pedir la
    // próxima vez (una lectura de más, alguna vez) en lugar de saltársela.
    final settled = now - _settle.inMilliseconds;
    var open = true;
    for (final d in docs) {
      open = open && d.written <= settled;
      if (open) since = max(since, d.at);
      if (d.memberId == m.memberId || d.part == GroupPart.keys) continue;
      if (whole && !present.contains(d.memberId)) continue;
      try {
        peers[d.memberId] = await _read(m, d, peers[d.memberId]);
      } catch (_) {
        // Un documento que no se puede ni interpretar (hecho a propósito
        // para romper: demasiado anidado, por ejemplo) no para a los demás:
        // se da por leído y su aparato queda como «dañado». Vale también
        // para los errores que no son excepciones (pila agotada).
        final old = peers[d.memberId] ??
            GroupPeer(id: d.memberId, hasHead: false, person: d.person);
        peers[d.memberId] = d.part == GroupPart.head
            ? old.copyWith(
                hasHead: true,
                state: GroupPeerState.damaged,
                person: d.person.isNotEmpty ? d.person : null,
                headAt: d.written,
              )
            : old;
      }
    }

    // ¿Sin dueño? Si quien lo lleva ya no está o lleva demasiado sin dar
    // señal, lo recojo yo; si otro se adelanta, no pasa nada.
    // El nombre del grupo: quien lleva el grupo lo vuelve a cifrar al
    // cambiar la clave, y aquí se vuelve a leer con la que tenga.
    if (meta != null && (!m.isOwner || m.name.isEmpty)) {
      final name = await _nameIn(meta!, m.groupId, m.keys);
      if (name != null && name.isNotEmpty && name != m.name) {
        m = m.copyWith(name: name);
        await _save(m);
      }
    }

    if (checked && !m.isOwner && _due(here, _memory.claimAt, _claimEvery)) {
      final owner = peers[ownerId];
      final silent = owner == null
          ? whole
          : owner.headAt > 0 &&
              now - owner.headAt > _orphanAfter;
      if (silent) {
        _memory = _memory.copyWith(claimAt: here);
        try {
          await _ask((b) => b.claim(m.groupId));
          ownerId = m.memberId;
          gen++;
          m = m.copyWith(isOwner: true);
          await _save(m);
        } on GroupException catch (e) {
          if (e.error != GroupError.notOwner &&
              e.error != GroupError.alreadyOwner) {
            rethrow;
          }
        }
      }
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
    final list = _newest(
        withoutOldTombstones(
            mergeRecords([_memory.list, ...lists]), lists, now),
        maxList * _maxKept);

    // Las citas también son de todos. Las que ya pasaron se olvidan.
    final theirs = [for (final p in peers.values) p.dates];
    final merged = withoutOldTombstones(
        mergeRecords([_memory.dates, ...theirs]), theirs, now);
    final dates = _newest({
      for (final e in merged.entries)
        if (!e.value.isAlive ||
            _startOf(e.value) >= now - dateLinger.inMilliseconds)
          e.key: e.value,
    }, maxDates * _maxKept);

    // Se guarda antes de subir: si la subida falla, lo leído no se repite.
    final head = await _head(m);
    _memory = _memory.copyWith(
      device: '${(head['member'] as Map)['device']}',
      progress: after,
      list: list,
      dates: dates,
      peers: peers,
      ownerId: ownerId,
      gen: gen,
      since: since,
      checkedAt: checkedAt,
    );
    await _cover(m);
    await store.write(_memory);

    // Mis documentos. Solo sube el que cambió, y no antes de lo que el
    // servicio admite: lo que quede pendiente sube en la siguiente pasada.
    final mine = <GroupPart, Map<String, dynamic>>{
      // El reparto de clave, lo primero: sin él nadie lee lo demás.
      if (m.isOwner && _memory.keysDoc.isNotEmpty)
        GroupPart.keys: _memory.keysDoc,
      GroupPart.head: head,
      GroupPart.progress: {
        'v': format,
        'records':
            encodeRecords(_newest(_shared(after.records), maxProgress)),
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
        if (dates.isNotEmpty) 'dates': encodeRecords(_newest(dates, maxDates)),
      },
    };
    final gap = _backend.minWriteGap.inMilliseconds;
    var pending = false;
    for (final MapEntry(key: part, value: doc) in mine.entries) {
      final hash = _stampOf(m, part, doc);
      final known = _memory.uploaded[part.name];
      // La cabecera ya subió al crear o unirse; las otras, vacías, no hacen
      // falta hasta que tengan algo.
      if (hash == known || (known == null && _isEmpty(part, doc))) continue;
      final u = usage;
      final last = _memory.uploadedAt[part.name] ?? 0;
      if (!_due(here, last, gap) ||
          (auto ? !budget.allowsAutoWrite(u) : !budget.allowsWrite(u))) {
        pending = true;
        continue;
      }
      // El reparto va en claro: cada clave dentro va cifrada para su
      // aparato, y quien aún no la tiene no podría abrir otra cosa.
      final blob = part == GroupPart.keys
          ? Uint8List.fromList(utf8.encode(jsonEncode(doc)))
          : await _seal(m, part, doc);
      await _ask((b) => b.put(m.groupId, part, blob));
      _memory = _memory.copyWith(
        uploaded: {..._memory.uploaded, part.name: hash},
        uploadedAt: {..._memory.uploadedAt, part.name: here},
      );
    }
    // Si llevo el grupo y cambió la clave: el nombre, cifrado con la nueva,
    // para que quien entre después pueda leerlo.
    final named = '${_hash({'n': m.name})}|${m.epoch}';
    if (m.isOwner &&
        m.epoch > 0 &&
        m.name.isNotEmpty &&
        _memory.uploaded['meta'] != named) {
      if (auto ? !budget.allowsAutoWrite(usage) : !budget.allowsWrite(usage)) {
        pending = true;
      } else {
        final sealed = await crypto.seal(
            {'name': m.name}, m.key, _context(m.groupId, 'meta'));
        try {
          await _ask((b) => b.setMeta(m.groupId, sealed));
          _memory = _memory.copyWith(
            uploaded: {..._memory.uploaded, 'meta': named},
            // Ese cambio es mío: no hace falta releer a todos por él.
            gen: _memory.gen + 1,
          );
        } on GroupException catch (e) {
          // Demasiado seguido (dos cambios de clave en un minuto): sube en
          // la siguiente pasada.
          if (e.error != GroupError.server) rethrow;
          pending = true;
        }
      }
    }
    _pending = pending;
    _memory = _memory.copyWith(lastAt: here);
    await store.write(_memory);
    // Una expulsión que se quedó a medias.
    if (m.isOwner && _memory.expelling.isNotEmpty) {
      await _finishExpelling();
    }
  }

  /// Cuánto tarda en darse por asentado lo escrito en el servicio.
  static const _settle = Duration(seconds: 10);

  /// No se insiste: si no tocaba o se adelantó otro, mañana se mira otra vez.
  static const _claimEvery = 24 * 3600 * 1000;

  /// Un día más de lo que exige el servicio, por si los relojes no coinciden.
  static final _orphanAfter =
      GroupBackend.orphanAfter.inMilliseconds + 24 * 3600 * 1000;

  static bool _isEmpty(GroupPart part, Map<String, dynamic> doc) =>
      (part == GroupPart.progress || part == GroupPart.list) &&
      ((doc['dates'] as Map?)?.isEmpty ?? true) &&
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

/// Los tipos de registro que sube otro miembro.
enum _Kind { progress, list, mark, date }
