import 'dart:typed_data';

import 'package:rensi_iptv/services/groups/group_backend.dart';

/// El servicio de grupos en memoria, con las mismas condiciones que las reglas
/// de `docs/dev/grupos.rules` y el mismo coste en lecturas y escrituras.
/// Varios [MemoryGroupBackend] sobre el mismo servidor son varios aparatos.
class MemoryGroupServer {
  MemoryGroupServer({DateTime Function()? clock})
      : clock = clock ?? DateTime.now;

  DateTime Function() clock;

  /// Sin red: todo falla con [GroupError.offline].
  bool offline = false;

  /// Cuota diaria agotada: todo falla con [GroupError.quota].
  bool exhausted = false;

  static const maxBlob = 200000, maxHead = 4096;
  static const maxMembers = 8;
  static const writeGap = Duration(minutes: 1);

  final groups = <String, ({String owner, Uint8List meta, int gen})>{};

  /// Grupo → «miembro|parte» → documento.
  final docs = <String, Map<String, GroupDoc>>{};
  final banned = <String, Set<String>>{};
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

  Set<String> membersOf(String groupId) => {
        for (final d in docs[groupId]?.values ?? const <GroupDoc>[])
          if (d.part == GroupPart.head) d.memberId,
      };

  void bump(String groupId) {
    final g = groups[groupId]!;
    groups[groupId] = (owner: g.owner, meta: g.meta, gen: g.gen + 1);
  }
}

class MemoryGroupBackend extends GroupBackend {
  MemoryGroupBackend(this.server);

  final MemoryGroupServer server;
  String? _uid;

  @override
  Duration get minWriteGap => MemoryGroupServer.writeGap;

  /// Toda petición pasa por aquí: llega al servicio o no llega.
  String get _me {
    if (server.offline) throw const GroupException(GroupError.offline);
    server.requests++;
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
      server.docs[groupId]
          ?.containsKey(MemoryGroupServer.keyOf(uid, GroupPart.head)) ??
      false;

  @override
  Future<String> signIn() async => _me;

  @override
  Future<DateTime> now() async {
    if (server.offline) throw const GroupException(GroupError.offline);
    return server.clock();
  }

  @override
  Future<void> createGroup(
      String groupId, Uint8List meta, Uint8List head) async {
    final me = _me;
    _size(head);
    if (server.owners.containsKey(me)) {
      throw const GroupException(GroupError.alreadyOwner);
    }
    if (server.groups.containsKey(groupId)) _denied();
    server.groups[groupId] = (owner: me, meta: meta, gen: 1);
    server.owners[me] = groupId;
    server.docs[groupId] = {
      MemoryGroupServer.keyOf(me, GroupPart.head): GroupDoc(
          memberId: me, part: GroupPart.head, blob: head, at: server.stamp()),
    };
    _cost(reads: 3, writes: 3);
  }

  @override
  Future<GroupInfo> group(String groupId) async {
    _me;
    _cost(reads: 1);
    final g = server.groups[groupId];
    if (g == null) throw const GroupException(GroupError.gone);
    return GroupInfo(ownerId: g.owner, meta: g.meta, gen: g.gen);
  }

  @override
  Future<void> putInvite(GroupInvite invite) async {
    final me = _me;
    _cost(reads: 1);
    final life = invite.expires.difference(server.clock());
    if (server.groups[invite.groupId]?.owner != me ||
        life <= Duration.zero ||
        life > const Duration(days: 7) ||
        invite.wrappedKey.length > 128) {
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
    if (i.by != me) throw const GroupException(GroupError.notOwner);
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
  Future<void> join(String groupId, String inviteId, Uint8List head) async {
    final me = _me;
    _size(head);
    // Las reglas consultan la invitación, el veto y el grupo.
    _cost(reads: 4);
    final i = server.invites[inviteId]?.invite;
    final all = server.docs[groupId];
    if (i == null ||
        all == null ||
        i.groupId != groupId ||
        !i.expires.isAfter(server.clock()) ||
        (server.banned[groupId]?.contains(me) ?? false) ||
        _isMember(groupId, me)) {
      _denied();
    }
    if (server.membersOf(groupId).length >= MemoryGroupServer.maxMembers) {
      throw const GroupException(GroupError.full);
    }
    all[MemoryGroupServer.keyOf(me, GroupPart.head)] = GroupDoc(
        memberId: me, part: GroupPart.head, blob: head, at: server.stamp());
    server.bump(groupId);
    _cost(writes: 2);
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
    if (!_isMember(groupId, me)) {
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
    server.docs[groupId]![key] =
        GroupDoc(memberId: me, part: part, blob: blob, at: now);
    _cost(writes: 1);
  }

  @override
  Future<void> remove(String groupId, String memberId,
      {bool ban = false}) async {
    final me = _me;
    final owner = server.groups[groupId]?.owner;
    _cost(reads: 1);
    if (memberId != me && owner != me) {
      throw const GroupException(GroupError.notOwner);
    }
    if (ban && owner == me) {
      (server.banned[groupId] ??= {}).add(memberId);
      _cost(writes: 1);
    }
    final all = server.docs[groupId];
    if (all == null || !_isMember(groupId, memberId)) return;
    all.removeWhere((_, d) => d.memberId == memberId);
    server.bump(groupId);
    _cost(writes: 4);
  }

  @override
  Future<void> deleteGroup(String groupId) async {
    final me = _me;
    final g = server.groups[groupId];
    if (g == null) return;
    if (g.owner != me) throw const GroupException(GroupError.notOwner);
    _cost(writes: 2 + (server.docs[groupId]?.length ?? 0));
    server.groups.remove(groupId);
    server.docs.remove(groupId);
    server.banned.remove(groupId);
    server.owners.remove(me);
    server.invites.removeWhere((_, i) => i.invite.groupId == groupId);
  }
}
