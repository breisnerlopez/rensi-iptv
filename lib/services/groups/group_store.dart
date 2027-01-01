import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:rensi_iptv/repositories/prefs/grupos_prefs.dart';
import 'package:rensi_iptv/services/groups/group_quota.dart';
import 'package:rensi_iptv/services/groups/group_records.dart';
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

  /// La invitación viva, si la creé yo. Solo se guarda aquí.
  final String inviteCode, inviteId;

  /// En la hora del servicio (ms).
  final int inviteExpires;

  GroupMembership copyWith({
    String? name,
    String? nick,
    bool? share,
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
    this.hasHead = true,
    this.state = GroupPeerState.ok,
    this.progress = const {},
    this.list = const {},
    this.marks = const {},
  });

  final String id;
  final String name, device;
  final bool share;

  /// Cuándo escribió por última vez, en la hora del servicio (ms).
  final int at;

  /// Se conoce su cabecera: sin ella aún no se sabe quién es y no se enseña.
  final bool hasHead;
  final GroupPeerState state;
  final SyncRecords progress, list;

  /// Lo que dice de cada título de la lista: «la vi» o «me apunto».
  final SyncRecords marks;

  GroupPeer copyWith({
    String? name,
    String? device,
    bool? share,
    int? at,
    bool? hasHead,
    GroupPeerState? state,
    SyncRecords? progress,
    SyncRecords? list,
    SyncRecords? marks,
  }) =>
      GroupPeer(
        id: id,
        name: name ?? this.name,
        device: device ?? this.device,
        share: share ?? this.share,
        at: at ?? this.at,
        hasHead: hasHead ?? this.hasHead,
        state: state ?? this.state,
        progress: progress ?? this.progress,
        list: list ?? this.list,
        marks: marks ?? this.marks,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'device': device,
        'share': share,
        'at': at,
        'head': hasHead,
        'state': state.name,
        'progress': encodeRecords(progress),
        'list': encodeRecords(list),
        'marks': encodeRecords(marks),
      };

  static GroupPeer? tryParse(Object? j) {
    if (j is! Map || j['id'] is! String) return null;
    return GroupPeer(
      id: j['id'] as String,
      name: j['name'] is String ? j['name'] as String : '',
      device: j['device'] is String ? j['device'] as String : '',
      share: j['share'] == true,
      at: j['at'] is int ? j['at'] as int : 0,
      hasHead: j['head'] != false,
      state: GroupPeerState.values.asNameMap()['${j['state']}'] ??
          GroupPeerState.ok,
      progress: decodeRecords(j['progress']),
      list: decodeRecords(j['list']),
      marks: decodeRecords(j['marks']),
    );
  }
}

/// Un avance que tomé de otro miembro porque lo pedí, con lo que había antes
/// para poder deshacerlo.
class GroupFollow {
  const GroupFollow({
    required this.key,
    required this.from,
    required this.playlistId,
    required this.streamId,
    required this.at,
    this.before,
  });

  final String key;

  /// Apodo de quien iba por ahí.
  final String from;
  final String playlistId, streamId;

  /// Cuándo lo tomé (hora de aquí, ms).
  final int at;

  /// Mi avance de antes (`p` posición, `d` duración, `at` fecha, `w` visto);
  /// null si no lo había empezado.
  final Map<String, dynamic>? before;

  Map<String, dynamic> toJson() => {
        'key': key,
        'from': from,
        'p': playlistId,
        's': streamId,
        'at': at,
        if (before != null) 'before': before,
      };

  static GroupFollow? tryParse(Object? j) {
    if (j is! Map || j['key'] is! String || j['p'] is! String) return null;
    final before = j['before'];
    return GroupFollow(
      key: j['key'] as String,
      from: '${j['from'] ?? ''}',
      playlistId: j['p'] as String,
      streamId: '${j['s'] ?? ''}',
      at: j['at'] is int ? j['at'] as int : 0,
      before: before is Map ? before.cast<String, dynamic>() : null,
    );
  }
}

/// Lo que este aparato recuerda del grupo entre una sincronización y otra.
/// Con esto las pantallas enseñan lo último conocido aunque no haya red.
class GroupMemory {
  const GroupMemory({
    this.progress = const SyncMemory(),
    this.list = const {},
    this.marks = const {},
    this.peers = const {},
    this.follows = const {},
    this.ownerId = '',
    this.gen = 0,
    this.since = 0,
    this.checkedAt = 0,
    this.skewMs = 0,
    this.uploaded = const {},
    this.uploadedAt = const {},
    this.lastAt = 0,
    this.usage = const GroupUsage(),
    this.quotaUntil = 0,
  });

  static const version = 1;

  /// Mis avances, como los recuerda la fusión.
  final SyncMemory progress;

  /// La lista común, ya fusionada.
  final SyncRecords list;

  /// Mis marcas sobre la lista.
  final SyncRecords marks;
  final Map<String, GroupPeer> peers;

  /// Lo que seguí de otros, por clave de contenido.
  final Map<String, GroupFollow> follows;
  final String ownerId;

  /// Hasta qué hora del servicio se han leído documentos.
  final int since;

  /// El estado de altas y bajas del grupo con el que se leyó quién está.
  final int gen;

  /// Cuándo se comprobó por última vez si alguien entró o salió (hora de
  /// aquí, ms).
  final int checkedAt;

  /// Lo que hay que sumar a la hora de aquí para tener la del servicio.
  final int skewMs;

  /// Lo último subido de cada parte, y cuándo (hora de aquí, ms): para no
  /// repetir una subida sin cambios ni adelantarse al mínimo entre dos.
  final Map<String, String> uploaded;
  final Map<String, int> uploadedAt;

  /// La última sincronización que terminó bien (hora de aquí, ms).
  final int lastAt;

  /// Lo gastado hoy por este aparato.
  final GroupUsage usage;

  /// El servicio agotó su cuota: no se le pide nada hasta entonces (hora de
  /// aquí, ms). 0 = no.
  final int quotaUntil;

  GroupMemory copyWith({
    SyncMemory? progress,
    SyncRecords? list,
    SyncRecords? marks,
    Map<String, GroupPeer>? peers,
    Map<String, GroupFollow>? follows,
    String? ownerId,
    int? gen,
    int? since,
    int? checkedAt,
    int? skewMs,
    Map<String, String>? uploaded,
    Map<String, int>? uploadedAt,
    int? lastAt,
    GroupUsage? usage,
    int? quotaUntil,
  }) =>
      GroupMemory(
        progress: progress ?? this.progress,
        list: list ?? this.list,
        marks: marks ?? this.marks,
        peers: peers ?? this.peers,
        follows: follows ?? this.follows,
        ownerId: ownerId ?? this.ownerId,
        gen: gen ?? this.gen,
        since: since ?? this.since,
        checkedAt: checkedAt ?? this.checkedAt,
        skewMs: skewMs ?? this.skewMs,
        uploaded: uploaded ?? this.uploaded,
        uploadedAt: uploadedAt ?? this.uploadedAt,
        lastAt: lastAt ?? this.lastAt,
        usage: usage ?? this.usage,
        quotaUntil: quotaUntil ?? this.quotaUntil,
      );

  Map<String, dynamic> toJson() => {
        'v': version,
        'progress': {
          'records': encodeRecords(progress.records),
          'ignored': progress.ignored,
          'pending': progress.pending.toList(),
        },
        'list': encodeRecords(list),
        'marks': encodeRecords(marks),
        'peers': [for (final p in peers.values) p.toJson()],
        'follows': [for (final f in follows.values) f.toJson()],
        'owner': ownerId,
        'gen': gen,
        'since': since,
        'checked': checkedAt,
        'skew': skewMs,
        'uploaded': uploaded,
        'uploadedAt': uploadedAt,
        'last': lastAt,
        'usage': usage.toJson(),
        'quota': quotaUntil,
      };

  factory GroupMemory.fromJson(Map<String, dynamic> j) {
    if (j['v'] != version) return const GroupMemory();
    final p = j['progress'] as Map;
    return GroupMemory(
      progress: SyncMemory(
        records: decodeRecords(p['records']),
        ignored: (p['ignored'] as Map).cast<String, int>(),
        pending: (p['pending'] as List).cast<String>().toSet(),
      ),
      list: decodeRecords(j['list']),
      marks: decodeRecords(j['marks']),
      peers: {
        for (final raw in j['peers'] as List)
          if (GroupPeer.tryParse(raw) case final peer?) peer.id: peer,
      },
      follows: {
        if (j['follows'] is List)
          for (final raw in j['follows'] as List)
            if (GroupFollow.tryParse(raw) case final f?) f.key: f,
      },
      ownerId: j['owner'] as String,
      gen: j['gen'] as int,
      since: j['since'] as int,
      checkedAt: j['checked'] as int,
      skewMs: j['skew'] as int,
      uploaded: (j['uploaded'] as Map).cast<String, String>(),
      uploadedAt: (j['uploadedAt'] as Map).cast<String, int>(),
      lastAt: j['last'] as int,
      usage: GroupUsage.parse(j['usage']),
      quotaUntil: j['quota'] as int,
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
