import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:rensi_iptv/repositories/prefs/grupos_prefs.dart';
import 'package:rensi_iptv/services/drive/drive_sync.dart' show DriveSyncMemory;
import 'package:rensi_iptv/services/sync/merge_rules.dart';

/// El grupo de este aparato y lo que hace falta para hablar en él. Es un
/// secreto: lleva la clave del grupo.
class GroupMembership {
  const GroupMembership({
    required this.groupId,
    required this.key,
    required this.memberId,
    required this.name,
    required this.nick,
    this.isOwner = false,
    this.share = true,
    this.adopt = false,
    this.inviteCode = '',
    this.inviteId = '',
    this.inviteExpires = 0,
  });

  final String groupId;
  final Uint8List key;

  /// Mi identidad en el servicio.
  final String memberId;

  /// Nombre del grupo.
  final String name;

  /// Cómo me ven los demás.
  final String nick;
  final bool isOwner;

  /// Cuento al grupo lo que veo.
  final bool share;

  /// Los avances del grupo pasan a mi «Continuar viendo».
  final bool adopt;

  /// La invitación viva, si la creé yo. Solo se guarda aquí.
  final String inviteCode, inviteId;

  /// En la hora del servicio (ms).
  final int inviteExpires;

  GroupMembership copyWith({
    String? name,
    String? nick,
    bool? share,
    bool? adopt,
    String? inviteCode,
    String? inviteId,
    int? inviteExpires,
  }) =>
      GroupMembership(
        groupId: groupId,
        key: key,
        memberId: memberId,
        name: name ?? this.name,
        nick: nick ?? this.nick,
        isOwner: isOwner,
        share: share ?? this.share,
        adopt: adopt ?? this.adopt,
        inviteCode: inviteCode ?? this.inviteCode,
        inviteId: inviteId ?? this.inviteId,
        inviteExpires: inviteExpires ?? this.inviteExpires,
      );

  String encode() => jsonEncode({
        'g': groupId,
        'k': base64Encode(key),
        'm': memberId,
        'name': name,
        'nick': nick,
        'owner': isOwner,
        'share': share,
        'adopt': adopt,
        'code': inviteCode,
        'invite': inviteId,
        'exp': inviteExpires,
      });

  static GroupMembership? tryDecode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      return GroupMembership(
        groupId: j['g'] as String,
        key: base64Decode(j['k'] as String),
        memberId: j['m'] as String,
        name: j['name'] as String,
        nick: j['nick'] as String,
        isOwner: j['owner'] == true,
        share: j['share'] != false,
        adopt: j['adopt'] == true,
        inviteCode: j['code'] as String? ?? '',
        inviteId: j['invite'] as String? ?? '',
        inviteExpires: j['exp'] as int? ?? 0,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Dónde se guarda la pertenencia. En la app, el almacén seguro del aparato.
class GroupSecrets {
  const GroupSecrets();
  Future<String?> read() => groupMembership.read();
  Future<void> write(String value) => groupMembership.write(value);
  Future<void> delete() => groupMembership.delete();
}

/// Cómo se pudo leer el documento de un miembro.
enum GroupPeerState {
  ok,

  /// Lo escribió una versión posterior de la app: no se lee.
  newer,

  /// No se puede abrir. Se ignora solo a ese miembro.
  damaged,
}

/// Lo último que se supo de otro miembro.
class GroupPeer {
  const GroupPeer({
    required this.id,
    this.name = '',
    this.device = '',
    this.share = false,
    this.at = 0,
    this.state = GroupPeerState.ok,
    this.progress = const {},
    this.list = const {},
  });

  final String id;
  final String name, device;
  final bool share;

  /// Cuándo escribió por última vez, en la hora del servicio (ms).
  final int at;
  final GroupPeerState state;
  final SyncRecords progress, list;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'device': device,
        'share': share,
        'at': at,
        'state': state.name,
        'progress': DriveSyncMemory.encode(progress),
        'list': DriveSyncMemory.encode(list),
      };

  static GroupPeer? tryParse(Object? j) {
    if (j is! Map || j['id'] is! String) return null;
    return GroupPeer(
      id: j['id'] as String,
      name: j['name'] is String ? j['name'] as String : '',
      device: j['device'] is String ? j['device'] as String : '',
      share: j['share'] == true,
      at: j['at'] is int ? j['at'] as int : 0,
      state: GroupPeerState.values.asNameMap()['${j['state']}'] ??
          GroupPeerState.ok,
      progress: DriveSyncMemory.decode(j['progress']),
      list: DriveSyncMemory.decode(j['list']),
    );
  }
}

/// Lo que este aparato recuerda del grupo entre una sincronización y otra.
/// Con esto las pantallas enseñan lo último conocido aunque no haya red.
class GroupMemory {
  const GroupMemory({
    this.progress = const SyncMemory(),
    this.list = const {},
    this.peers = const {},
    this.ownerId = '',
    this.since = 0,
    this.fullAt = 0,
    this.skewMs = 0,
    this.uploaded = '',
    this.uploadedAt = 0,
    this.lastAt = 0,
  });

  static const version = 1;

  /// Mis avances, como los recuerda la fusión.
  final SyncMemory progress;

  /// La lista común, ya fusionada.
  final SyncRecords list;
  final Map<String, GroupPeer> peers;
  final String ownerId;

  /// Hasta qué hora del servicio se han leído documentos.
  final int since;

  /// Cuándo se leyó el grupo entero por última vez (hora de aquí, ms).
  final int fullAt;

  /// Lo que hay que sumar a la hora de aquí para tener la del servicio.
  final int skewMs;

  /// Lo último subido, para no repetir una subida sin cambios.
  final String uploaded;
  final int uploadedAt;

  /// La última sincronización que terminó bien (hora de aquí, ms).
  final int lastAt;

  GroupMemory copyWith({
    SyncMemory? progress,
    SyncRecords? list,
    Map<String, GroupPeer>? peers,
    String? ownerId,
    int? since,
    int? fullAt,
    int? skewMs,
    String? uploaded,
    int? uploadedAt,
    int? lastAt,
  }) =>
      GroupMemory(
        progress: progress ?? this.progress,
        list: list ?? this.list,
        peers: peers ?? this.peers,
        ownerId: ownerId ?? this.ownerId,
        since: since ?? this.since,
        fullAt: fullAt ?? this.fullAt,
        skewMs: skewMs ?? this.skewMs,
        uploaded: uploaded ?? this.uploaded,
        uploadedAt: uploadedAt ?? this.uploadedAt,
        lastAt: lastAt ?? this.lastAt,
      );

  Map<String, dynamic> toJson() => {
        'v': version,
        'progress': {
          'records': DriveSyncMemory.encode(progress.records),
          'ignored': progress.ignored,
          'pending': progress.pending.toList(),
        },
        'list': DriveSyncMemory.encode(list),
        'peers': [for (final p in peers.values) p.toJson()],
        'owner': ownerId,
        'since': since,
        'full': fullAt,
        'skew': skewMs,
        'uploaded': uploaded,
        'uploadedAt': uploadedAt,
        'last': lastAt,
      };

  factory GroupMemory.fromJson(Map<String, dynamic> j) {
    if (j['v'] != version) return const GroupMemory();
    final p = j['progress'] as Map;
    return GroupMemory(
      progress: SyncMemory(
        records: DriveSyncMemory.decode(p['records']),
        ignored: (p['ignored'] as Map).cast<String, int>(),
        pending: (p['pending'] as List).cast<String>().toSet(),
      ),
      list: DriveSyncMemory.decode(j['list']),
      peers: {
        for (final raw in j['peers'] as List)
          if (GroupPeer.tryParse(raw) case final peer?) peer.id: peer,
      },
      ownerId: j['owner'] as String,
      since: j['since'] as int,
      fullAt: j['full'] as int,
      skewMs: j['skew'] as int,
      uploaded: j['uploaded'] as String,
      uploadedAt: j['uploadedAt'] as int,
      lastAt: j['last'] as int,
    );
  }
}

class GroupStore {
  const GroupStore({this.directory});
  final Directory? directory;

  Future<File> _file() async => File(
      '${(directory ?? await getApplicationSupportDirectory()).path}'
      '/groups_sync.json');

  Future<GroupMemory> read() async {
    try {
      final f = await _file();
      if (!f.existsSync()) return const GroupMemory();
      return GroupMemory.fromJson(
          jsonDecode(await f.readAsString()) as Map<String, dynamic>);
    } catch (_) {
      return const GroupMemory();
    }
  }

  Future<void> write(GroupMemory m) async {
    final f = await _file();
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode(m.toJson()));
    await tmp.rename(f.path);
  }

  Future<void> clear() async {
    try {
      final f = await _file();
      if (f.existsSync()) await f.delete();
    } catch (_) {}
  }
}
