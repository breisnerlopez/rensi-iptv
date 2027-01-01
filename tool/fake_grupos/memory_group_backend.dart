import 'dart:typed_data';

import 'package:rensi_iptv/services/groups/group_backend.dart';

/// El servicio de grupos en memoria, con las mismas condiciones que las reglas
/// de `docs/dev/grupos.rules`. Varios [MemoryGroupBackend] sobre el mismo
/// servidor son varios aparatos.
class MemoryGroupServer {
  MemoryGroupServer({DateTime Function()? clock})
      : clock = clock ?? DateTime.now;

  DateTime Function() clock;

  /// Sin red: todo falla con [GroupError.offline].
  bool offline = false;

  static const maxBlob = 700000;

  final groups = <String, ({String owner, Uint8List meta})>{};
  final members = <String, Map<String, GroupMemberDoc>>{};
  final banned = <String, Set<String>>{};
  final invites = <String, ({GroupInvite invite, String by})>{};

  /// Cuántas veces se leyó y se escribió, para medir el gasto.
  int reads = 0, writes = 0;
  var _users = 0;
  int _last = 0;

  String newUser() => 'u${++_users}';

  /// Cada escritura lleva una hora distinta, como en el servicio real.
  int stamp() {
    final now = clock().millisecondsSinceEpoch;
    return _last = now > _last ? now : _last + 1;
  }
}

class MemoryGroupBackend implements GroupBackend {
  MemoryGroupBackend(this.server);

  final MemoryGroupServer server;
  String? _uid;

  String get _me {
    if (server.offline) throw const GroupException(GroupError.offline);
    return _uid ??= server.newUser();
  }

  Never _denied() => throw const GroupException(GroupError.expelled);

  void _size(Uint8List blob) {
    if (blob.length > MemoryGroupServer.maxBlob) {
      throw const GroupException(GroupError.tooLarge);
    }
  }

  bool _isMember(String groupId) =>
      server.members[groupId]?.containsKey(_me) ?? false;

  @override
  Future<String> signIn() async => _me;

  @override
  Future<DateTime> now() async {
    _me;
    return server.clock();
  }

  @override
  Future<void> createGroup(
      String groupId, Uint8List meta, Uint8List blob) async {
    final me = _me;
    _size(blob);
    if (server.groups.containsKey(groupId)) _denied();
    server.groups[groupId] = (owner: me, meta: meta);
    server.members[groupId] = {
      me: GroupMemberDoc(id: me, blob: blob, at: server.stamp()),
    };
    server.writes += 2;
  }

  @override
  Future<GroupInfo> group(String groupId) async {
    _me;
    server.reads++;
    final g = server.groups[groupId];
    if (g == null) throw const GroupException(GroupError.gone);
    return GroupInfo(ownerId: g.owner, meta: g.meta);
  }

  @override
  Future<void> putInvite(GroupInvite invite) async {
    final me = _me;
    if (server.groups[invite.groupId]?.owner != me) {
      throw const GroupException(GroupError.notOwner);
    }
    server.invites[invite.id] = (invite: invite, by: me);
    server.writes++;
  }

  @override
  Future<void> deleteInvite(String inviteId) async {
    final me = _me;
    final i = server.invites[inviteId];
    if (i == null) return;
    if (i.by != me) throw const GroupException(GroupError.notOwner);
    server.invites.remove(inviteId);
    server.writes++;
  }

  @override
  Future<GroupInvite?> findInvite(String inviteId) async {
    _me;
    server.reads++;
    return server.invites[inviteId]?.invite;
  }

  @override
  Future<void> join(String groupId, String inviteId, Uint8List blob) async {
    final me = _me;
    _size(blob);
    final i = server.invites[inviteId]?.invite;
    final all = server.members[groupId];
    if (i == null ||
        all == null ||
        i.groupId != groupId ||
        !i.expires.isAfter(server.clock()) ||
        (server.banned[groupId]?.contains(me) ?? false) ||
        all.containsKey(me)) {
      _denied();
    }
    all[me] = GroupMemberDoc(id: me, blob: blob, at: server.stamp());
    server.writes++;
  }

  @override
  Future<List<GroupMemberDoc>> members(String groupId, {int since = 0}) async {
    if (!_isMember(groupId)) _denied();
    final out = [
      for (final d in server.members[groupId]!.values)
        if (d.at > since) d,
    ]..sort((a, b) => a.at.compareTo(b.at));
    // Una consulta vacía también cuesta una lectura.
    server.reads += out.isEmpty ? 1 : out.length;
    return out;
  }

  @override
  Future<void> put(String groupId, Uint8List blob) async {
    final me = _me;
    _size(blob);
    if (!_isMember(groupId)) _denied();
    server.members[groupId]![me] =
        GroupMemberDoc(id: me, blob: blob, at: server.stamp());
    server.writes++;
  }

  @override
  Future<void> remove(String groupId, String memberId,
      {bool ban = false}) async {
    final me = _me;
    final owner = server.groups[groupId]?.owner;
    if (memberId != me && owner != me) {
      throw const GroupException(GroupError.notOwner);
    }
    if (ban && owner == me) {
      (server.banned[groupId] ??= {}).add(memberId);
      server.writes++;
    }
    if (server.members[groupId]?.remove(memberId) != null) server.writes++;
  }

  @override
  Future<void> deleteGroup(String groupId) async {
    final me = _me;
    final g = server.groups[groupId];
    if (g == null) return;
    if (g.owner != me) throw const GroupException(GroupError.notOwner);
    server.writes += 1 + (server.members[groupId]?.length ?? 0);
    server.groups.remove(groupId);
    server.members.remove(groupId);
    server.banned.remove(groupId);
    server.invites.removeWhere((_, i) => i.invite.groupId == groupId);
  }
}
