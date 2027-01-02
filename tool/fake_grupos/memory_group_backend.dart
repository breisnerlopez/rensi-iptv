import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_watch.dart';

/// Un grupo, como lo guarda el servicio.
class MemoryGroup {
  MemoryGroup({required this.owner, required this.meta});
  String owner;
  Uint8List meta;
  int gen = 1;

  /// Cuándo cambió de manos por última vez (ms); 0 = nunca.
  int since = 0;

  /// Cuándo se volvió a cifrar el nombre por última vez (ms).
  int metaAt = 0;

  /// Persona → candado, veces abierto.
  final persons = <String, ({String lock, int index})>{};
}

/// El servicio de grupos en memoria, con las mismas condiciones que las reglas
/// de `docs/dev/grupos.rules` y un coste parecido en lecturas y escrituras
/// (exacto en lo de cada día: consultar y subir).
/// Varios [MemoryGroupBackend] sobre el mismo servidor son varios aparatos.
class MemoryGroupServer {
  MemoryGroupServer({DateTime Function()? clock})
      : clock = clock ?? DateTime.now;

  DateTime Function() clock;

  /// Sin red: todo falla con [GroupError.offline].
  bool offline = false;

  /// Cuota diaria agotada: todo falla con [GroupError.quota].
  bool exhausted = false;

  /// A partir de esta petición se va la red: para cortar algo a medias.
  int? failAfter;

  /// Cuántas salidas de aparatos más se atienden antes de que se vaya la red.
  int? removesBeforeCut;

  static const maxBlob = 200000, maxHead = 4096;
  static const writeGap = Duration(minutes: 1);

  final groups = <String, MemoryGroup>{};

  /// Grupo → «aparato|parte» → documento.
  final docs = <String, Map<String, GroupDoc>>{};
  final banned = <String, Set<String>>{};

  /// «Ver a la vez»: grupo → aparato → estado.
  final watch = <String, Map<String, GroupDoc>>{};
  static const watchGap = Duration(seconds: 5);
  Duration get watchGapOf => watchGap;
  final invites = <String, ({GroupInvite invite, String by})>{};

  /// Qué partes se han escrito alguna vez, en orden.
  final everWritten = <GroupPart>[];

  /// Identidad → grupo que creó.
  final owners = <String, String>{};

  /// Lo que se ha cobrado en total y cuántas peticiones llegaron.
  int reads = 0, writes = 0, requests = 0;
  var _users = 0;
  int _last = 0;

  String newUser() => 'u${++_users}';

  /// Cada escritura lleva una hora distinta, como en el servicio real.
  int stamp() {
    final now = clock().millisecondsSinceEpoch;
    return _last = now > _last ? now : _last + 1;
  }

  static String keyOf(String memberId, GroupPart part) =>
      '$memberId|${part.name}';

  /// Los aparatos que están en el grupo.
  Set<String> membersOf(String groupId) => {
        for (final d in docs[groupId]?.values ?? const <GroupDoc>[])
          if (d.part == GroupPart.head) d.memberId,
      };

  GroupDoc? headOf(String groupId, String uid) =>
      docs[groupId]?[keyOf(uid, GroupPart.head)];

  /// Los aparatos de una persona.
  Set<String> devicesOf(String groupId, String person) => {
        for (final d in docs[groupId]?.values ?? const <GroupDoc>[])
          if (d.part == GroupPart.head && d.person == person) d.memberId,
      };
}

class MemoryGroupBackend extends GroupBackend implements GroupWatchChannel {
  MemoryGroupBackend(this.server);

  final MemoryGroupServer server;
  String? _uid;

  /// Vacío hasta la primera petición.
  String get uid => _uid ?? '';

  @override
  Duration get minWriteGap => MemoryGroupServer.writeGap;

  /// Toda petición pasa por aquí: llega al servicio o no llega.
  String get _me {
    if (server.offline) throw const GroupException(GroupError.offline);
    server.requests++;
    if (server.failAfter != null && server.requests > server.failAfter!) {
      throw const GroupException(GroupError.offline);
    }
    if (server.exhausted) throw const GroupException(GroupError.quota);
    return _uid ??= server.newUser();
  }

  void _cost({int reads = 0, int writes = 0}) {
    server.reads += reads;
    server.writes += writes;
    onCost?.call(reads: reads, writes: writes);
  }

  Never _denied() => throw const GroupException(GroupError.expelled);

  void _size(Uint8List blob, [GroupPart part = GroupPart.head]) {
    if (blob.length >
        (part == GroupPart.head
            ? MemoryGroupServer.maxHead
            : MemoryGroupServer.maxBlob)) {
      throw const GroupException(GroupError.tooLarge);
    }
  }

  bool _isMember(String groupId, String uid) =>
      server.headOf(groupId, uid) != null;

  static bool _validSeat(GroupSeat seat) =>
      seat.person.length >= 16 &&
      seat.person.length <= 64 &&
      seat.lock.length == 64;

  @override
  Future<String> signIn() async => _me;

  @override
  Future<DateTime> now() async {
    if (server.offline) throw const GroupException(GroupError.offline);
    return server.clock();
  }

  @override
  Future<void> createGroup(
      String groupId, Uint8List meta, Uint8List head, GroupSeat seat) async {
    final me = _me;
    _size(head);
    final mine = server.owners[me];
    if (mine != null) {
      // Un apunte viejo de un grupo que ya no es mío no cuenta.
      if (server.groups[mine]?.owner == me) {
        throw const GroupException(GroupError.alreadyOwner);
      }
      server.owners.remove(me);
    }
    if (server.groups.containsKey(groupId) || !_validSeat(seat)) _denied();
    server.groups[groupId] = MemoryGroup(owner: me, meta: meta)
      ..persons[seat.person] = (lock: seat.lock, index: seat.index);
    server.owners[me] = groupId;
    server.docs[groupId] = {
      MemoryGroupServer.keyOf(me, GroupPart.head): GroupDoc(
        memberId: me,
        part: GroupPart.head,
        blob: head,
        at: server.stamp(),
        person: seat.person,
      ),
    };
    _cost(reads: 4, writes: 4);
  }

  @override
  Future<GroupInfo> group(String groupId) async {
    _me;
    _cost(reads: 1);
    final g = server.groups[groupId];
    if (g == null) throw const GroupException(GroupError.gone);
    return GroupInfo(
      ownerId: g.owner,
      meta: g.meta,
      gen: g.gen,
      persons: g.persons.length,
      devices: server.membersOf(groupId).length,
    );
  }

  @override
  Future<void> putInvite(GroupInvite invite) async {
    final me = _me;
    _cost(reads: 1);
    final life = invite.expires.difference(server.clock());
    final g = server.groups[invite.groupId];
    final ok = invite.isForDevice
        ? server.headOf(invite.groupId, me)?.person == invite.person &&
            life <= GroupBackend.deviceInviteLife
        : g?.owner == me && life <= const Duration(days: 7);
    if (!ok || life <= Duration.zero || invite.wrappedKey.length > 160) {
      throw const GroupException(GroupError.notOwner);
    }
    server.invites[invite.id] = (invite: invite, by: me);
    _cost(writes: 1);
  }

  @override
  Future<void> deleteInvite(String inviteId) async {
    final me = _me;
    final i = server.invites[inviteId];
    if (i == null) return;
    // La mía; o la general de quien llevaba antes el grupo que ahora llevo.
    final mine = i.by == me ||
        (!i.invite.isForDevice &&
            server.groups[i.invite.groupId]?.owner == me);
    if (!mine) throw const GroupException(GroupError.notOwner);
    server.invites.remove(inviteId);
    _cost(writes: 1);
  }

  @override
  Future<GroupInvite?> findInvite(String inviteId) async {
    _me;
    _cost(reads: 1);
    return server.invites[inviteId]?.invite;
  }

  @override
  Future<GroupSeatInfo?> seat(String groupId, String person) async {
    _me;
    _cost(reads: 1);
    final p = server.groups[groupId]?.persons[person];
    if (p == null) return null;
    return GroupSeatInfo(
      devices: server.devicesOf(groupId, person).length,
      index: p.index,
    );
  }

  @override
  Future<void> join(GroupInvite invite, Uint8List head, GroupSeat seat) async {
    final me = _me;
    _size(head);
    final groupId = invite.groupId;
    // Las reglas consultan el grupo, la invitación, quién la creó, el veto,
    // la persona y mi cabecera.
    _cost(reads: 6);
    final stored = server.invites[invite.id];
    final g = server.groups[groupId];
    final all = server.docs[groupId];
    if (g == null) throw const GroupException(GroupError.gone);
    if (server.banned[groupId]?.contains(me) ?? false) {
      _cost(reads: 2);
      throw const GroupException(GroupError.banned);
    }
    if (stored == null ||
        all == null ||
        stored.invite.groupId != groupId ||
        !stored.invite.expires.isAfter(server.clock()) ||
        !_isMember(groupId, stored.by) ||
        // La general solo vale si es de quien lleva el grupo ahora.
        (!stored.invite.isForDevice && stored.by != g.owner) ||
        _isMember(groupId, me) ||
        !_validSeat(seat)) {
      _cost(reads: 2);
      throw const GroupException(GroupError.codeExpired);
    }
    final known = g.persons[seat.person];
    final devices = server.devicesOf(groupId, seat.person).length;
    var index = known?.index ?? seat.index, lock = known?.lock ?? seat.lock;
    if (stored.invite.isForDevice) {
      if (stored.invite.person != seat.person || known == null) _denied();
    } else if (known != null) {
      // Vuelve a su sitio: abre el candado y deja el siguiente.
      if (sha256.convert(utf8.encode(seat.proof)).toString() != known.lock ||
          seat.index != known.index + 1) {
        _denied();
      }
      index = seat.index;
      lock = seat.lock;
    } else if (g.persons.length >= GroupBackend.maxPersons) {
      throw const GroupException(GroupError.full);
    }
    if (devices >= GroupBackend.maxDevicesPerPerson) {
      throw const GroupException(GroupError.tooManyDevices);
    }
    if (server.membersOf(groupId).length >= GroupBackend.maxDevices) {
      throw const GroupException(GroupError.full);
    }
    g.persons[seat.person] = (lock: lock, index: index);
    all[MemoryGroupServer.keyOf(me, GroupPart.head)] = GroupDoc(
      memberId: me,
      part: GroupPart.head,
      blob: head,
      at: server.stamp(),
      person: seat.person,
    );
    g.gen++;
    var writes = 3;
    if (stored.invite.isForDevice) {
      server.invites.remove(invite.id);
      writes++;
    }
    _cost(writes: writes);
  }

  @override
  Future<List<GroupDoc>> read(String groupId, {int since = 0}) async {
    final me = _me;
    // La regla comprueba que soy miembro: una lectura más.
    if (!_isMember(groupId, me)) {
      _cost(reads: 1);
      _denied();
    }
    final out = [
      for (final d in server.docs[groupId]!.values)
        if (d.at > since) d,
    ]..sort((a, b) => a.at.compareTo(b.at));
    // Una consulta vacía también cuesta una lectura.
    _cost(reads: 1 + (out.isEmpty ? 1 : out.length));
    return out;
  }

  @override
  Future<void> put(String groupId, GroupPart part, Uint8List blob) async {
    _size(blob, part);
    final me = _me;
    final head = server.headOf(groupId, me);
    if (head == null) {
      _cost(reads: 1);
      _denied();
    }
    final key = MemoryGroupServer.keyOf(me, part);
    final old = server.docs[groupId]![key];
    final now = server.stamp();
    if (old != null &&
        now - old.at < MemoryGroupServer.writeGap.inMilliseconds) {
      throw const GroupException(GroupError.server, 'demasiado pronto');
    }
    // Las partes que no son la cabecera comprueban que lo sigo siendo.
    if (part != GroupPart.head) _cost(reads: 1);
    server.everWritten.add(part);
    server.docs[groupId]![key] = GroupDoc(
      memberId: me,
      part: part,
      blob: blob,
      at: now,
      person: part == GroupPart.head ? head.person : '',
    );
    _cost(writes: 1);
  }

  @override
  Future<void> remove(String groupId, String memberId,
      {bool ban = false}) async {
    final me = _me;
    final left = server.removesBeforeCut;
    if (left != null) {
      if (left <= 0) throw const GroupException(GroupError.offline);
      server.removesBeforeCut = left - 1;
    }
    final g = server.groups[groupId];
    final all = server.docs[groupId];
    _cost(reads: 2);
    if (g == null || all == null) {
      // El grupo ya no existe: no queda nada de lo que salir.
      if (memberId == me) return;
      throw const GroupException(GroupError.notOwner);
    }
    final mine = server.headOf(groupId, me);
    if (mine == null) {
      if (memberId == me) _denied();
      throw const GroupException(GroupError.notOwner);
    }
    final target = server.headOf(groupId, memberId);
    final isOwner = g.owner == me;
    if (target == null) {
      if (!isOwner) throw const GroupException(GroupError.notOwner);
      if (ban) {
        (server.banned[groupId] ??= {}).add(memberId);
        _cost(writes: 1);
      }
      return;
    }
    if (memberId != me && !isOwner && target.person != mine.person) {
      throw const GroupException(GroupError.notOwner);
    }
    if (ban) {
      if (!isOwner) throw const GroupException(GroupError.notOwner);
      (server.banned[groupId] ??= {}).add(memberId);
      _cost(writes: 1);
    }
    _cost(reads: 3);
    final before = all.length;
    all.removeWhere((_, d) => d.memberId == memberId);
    server.watch[groupId]?.remove(memberId);
    if (server.devicesOf(groupId, target.person).isEmpty) {
      g.persons.remove(target.person);
    }
    g.gen++;
    // Sus documentos, el contador de su persona y el del grupo.
    _cost(writes: before - all.length + 2);
  }

  @override
  Future<void> transfer(String groupId, String memberId) async {
    final me = _me;
    final g = server.groups[groupId];
    _cost(reads: 3);
    if (g == null) throw const GroupException(GroupError.gone);
    if (g.owner != me || memberId == me || !_isMember(groupId, memberId)) {
      throw const GroupException(GroupError.notOwner);
    }
    final theirs = server.owners[memberId];
    if (theirs != null && server.groups[theirs]?.owner == memberId) {
      throw const GroupException(GroupError.alreadyOwner);
    }
    g.owner = memberId;
    g.gen++;
    g.since = server.stamp();
    server.owners
      ..remove(me)
      ..[memberId] = groupId;
    _cost(writes: 3);
  }

  @override
  Future<void> claim(String groupId) async {
    final me = _me;
    final g = server.groups[groupId];
    _cost(reads: 3);
    if (g == null) throw const GroupException(GroupError.gone);
    if (!_isMember(groupId, me)) _denied();
    final head = server.headOf(groupId, g.owner);
    final now = server.clock().millisecondsSinceEpoch;
    final life = GroupBackend.orphanAfter.inMilliseconds;
    final silent = head != null &&
        now - head.at > life &&
        (g.since == 0 || now - g.since > life);
    if (g.owner == me || (head != null && !silent)) {
      throw const GroupException(GroupError.notOwner);
    }
    final mine = server.owners[me];
    if (mine != null && server.groups[mine]?.owner == me) {
      throw const GroupException(GroupError.alreadyOwner);
    }
    server.owners.remove(g.owner);
    g.owner = me;
    g.gen++;
    g.since = server.stamp();
    server.owners[me] = groupId;
    _cost(writes: 2);
  }

  @override
  Future<void> deleteGroup(String groupId) async {
    final me = _me;
    final g = server.groups[groupId];
    if (g == null) return;
    if (g.owner != me) throw const GroupException(GroupError.notOwner);
    _cost(
        writes: 2 + (server.docs[groupId]?.length ?? 0) + g.persons.length);
    server.groups.remove(groupId);
    server.docs.remove(groupId);
    server.banned.remove(groupId);
    server.watch.remove(groupId);
    server.owners.remove(me);
  }

  // ── «Ver a la vez» ────────────────────────────────────────────────────────

  @override
  Duration get minWatchGap => MemoryGroupServer.watchGap;

  @override
  Future<void> putWatch(String groupId, Uint8List blob) async {
    if (blob.length > 2048) throw const GroupException(GroupError.tooLarge);
    final me = _me;
    _cost(reads: 1);
    final all = server.watch[groupId] ??= {};
    final old = all[me];
    final now = server.stamp();
    if (!_isMember(groupId, me) ||
        (old != null &&
            now - old.at < MemoryGroupServer.watchGap.inMilliseconds)) {
      throw const GroupException(GroupError.server, 'estado rechazado');
    }
    all[me] = GroupDoc(
        memberId: me, part: GroupPart.head, blob: blob, at: now);
    _cost(writes: 1);
  }

  @override
  Future<List<GroupDoc>> readWatch(String groupId) async {
    final me = _me;
    if (!_isMember(groupId, me)) {
      _cost(reads: 1);
      _denied();
    }
    final out = [...?server.watch[groupId]?.values];
    _cost(reads: 1 + (out.isEmpty ? 1 : out.length));
    return out;
  }

  @override
  Future<void> clearWatch(String groupId) async {
    final me = _me;
    final old = server.watch[groupId]?[me];
    if (old == null) return;
    if (server.stamp() - old.at < MemoryGroupServer.watchGap.inMilliseconds) {
      throw const GroupException(GroupError.server, 'retirada rechazada');
    }
    server.watch[groupId]?.remove(me);
    _cost(writes: 1);
  }

  @override
  Future<void> setMeta(String groupId, Uint8List meta) async {
    final me = _me;
    final g = server.groups[groupId];
    if (g == null) throw const GroupException(GroupError.gone);
    if (g.owner != me || meta.length > 2048) {
      throw const GroupException(GroupError.notOwner);
    }
    final now = server.stamp();
    if (g.metaAt != 0 &&
        now - g.metaAt < MemoryGroupServer.writeGap.inMilliseconds) {
      throw const GroupException(GroupError.server, 'demasiado pronto');
    }
    g.metaAt = now;
    g.meta = meta;
    g.gen++;
    _cost(writes: 1);
  }
}
