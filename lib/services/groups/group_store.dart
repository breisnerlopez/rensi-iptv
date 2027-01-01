import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:rensi_iptv/repositories/prefs/grupos_prefs.dart';
import 'package:rensi_iptv/services/groups/group_quota.dart';
import 'package:rensi_iptv/services/groups/group_records.dart';
import 'package:rensi_iptv/services/sync/merge_rules.dart';

/// El grupo de este aparato y lo que hace falta para hablar en él. Es un
/// secreto: lleva la clave del grupo. No viaja en la copia.
class GroupMembership {
  const GroupMembership({
    required this.groupId,
    required this.keys,
    required this.memberId,
    required this.person,
    required this.seed,
    required this.box,
    required this.name,
    required this.nick,
    this.epoch = 0,
    this.isOwner = false,
    this.share = true,
    this.inviteCode = '',
    this.inviteId = '',
    this.inviteExpires = 0,
  });

  final String groupId;

  /// Las claves del grupo que conozco, la vigente al final. Las anteriores
  /// solo sirven para leer lo que otros aún no han vuelto a subir.
  final List<Uint8List> keys;

  /// Cuántas veces se ha cambiado la clave.
  final int epoch;

  /// La clave con la que escribo.
  Uint8List get key => keys.last;

  /// Este aparato en el servicio.
  final String memberId;

  /// La persona que soy en el grupo (varios aparatos, un miembro), y su
  /// semilla: con ella invito a otro aparato mío.
  final String person;
  final Uint8List seed;

  /// El secreto con el que este aparato abre la clave nueva cuando se
  /// reparte.
  final Uint8List box;

  /// Nombre del grupo.
  final String name;

  /// Cómo me ven los demás.
  final String nick;

  /// Este aparato es el que lleva el grupo.
  final bool isOwner;

  /// Cuento al grupo lo que veo.
  final bool share;

  /// La invitación viva, si la creé yo. Solo se guarda aquí.
  final String inviteCode, inviteId;

  /// En la hora del servicio (ms).
  final int inviteExpires;

  GroupMembership copyWith({
    List<Uint8List>? keys,
    int? epoch,
    String? name,
    String? nick,
    bool? isOwner,
    bool? share,
    String? inviteCode,
    String? inviteId,
    int? inviteExpires,
  }) =>
      GroupMembership(
        groupId: groupId,
        keys: keys ?? this.keys,
        epoch: epoch ?? this.epoch,
        memberId: memberId,
        person: person,
        seed: seed,
        box: box,
        name: name ?? this.name,
        nick: nick ?? this.nick,
        isOwner: isOwner ?? this.isOwner,
        share: share ?? this.share,
        inviteCode: inviteCode ?? this.inviteCode,
        inviteId: inviteId ?? this.inviteId,
        inviteExpires: inviteExpires ?? this.inviteExpires,
      );

  String encode() => jsonEncode({
        'g': groupId,
        'keys': [for (final k in keys) base64Encode(k)],
        'epoch': epoch,
        'm': memberId,
        'person': person,
        'seed': base64Encode(seed),
        'box': base64Encode(box),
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
      final keys = [
        for (final k in j['keys'] as List) base64Decode(k as String),
      ];
      if (keys.isEmpty) return null;
      return GroupMembership(
        groupId: j['g'] as String,
        keys: keys,
        epoch: j['epoch'] as int? ?? 0,
        memberId: j['m'] as String,
        person: j['person'] as String,
        seed: base64Decode(j['seed'] as String),
        box: base64Decode(j['box'] as String),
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
    this.person = '',
    this.box = '',
    this.headAt = 0,
    this.hasHead = true,
    this.state = GroupPeerState.ok,
    this.progress = const {},
    this.list = const {},
    this.marks = const {},
    this.dates = const {},
  });

  /// El aparato.
  final String id;
  final String name, device;
  final bool share;

  /// De qué persona es, según el servicio. Vacío si aún no se sabe.
  final String person;

  /// La persona a efectos de juntar aparatos: sin etiqueta, cada aparato es
  /// la suya.
  String get personId => person.isEmpty ? id : person;

  /// Su clave pública para repartirle la clave nueva del grupo.
  final String box;

  /// Cuándo escribió por última vez, en la hora del servicio.
  final int at;

  /// Cuándo escribió su cabecera: así se sabe si quien lleva el grupo sigue
  /// dando señal.
  final int headAt;

  /// Se conoce su cabecera: sin ella aún no se sabe quién es y no se enseña.
  final bool hasHead;
  final GroupPeerState state;
  final SyncRecords progress, list;

  /// Lo que dice de cada título de la lista: «la vi» o «me apunto».
  final SyncRecords marks;

  /// Las citas para ver algo a la vez, como las conoce.
  final SyncRecords dates;

  GroupPeer copyWith({
    String? name,
    String? device,
    bool? share,
    int? at,
    String? person,
    String? box,
    int? headAt,
    bool? hasHead,
    GroupPeerState? state,
    SyncRecords? progress,
    SyncRecords? list,
    SyncRecords? marks,
    SyncRecords? dates,
  }) =>
      GroupPeer(
        id: id,
        name: name ?? this.name,
        device: device ?? this.device,
        share: share ?? this.share,
        at: at ?? this.at,
        person: person ?? this.person,
        box: box ?? this.box,
        headAt: headAt ?? this.headAt,
        hasHead: hasHead ?? this.hasHead,
        state: state ?? this.state,
        progress: progress ?? this.progress,
        list: list ?? this.list,
        marks: marks ?? this.marks,
        dates: dates ?? this.dates,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'device': device,
        'share': share,
        'at': at,
        'person': person,
        'box': box,
        'headAt': headAt,
        'head': hasHead,
        'state': state.name,
        'progress': encodeRecords(progress),
        'list': encodeRecords(list),
        'marks': encodeRecords(marks),
        'dates': encodeRecords(dates),
      };

  static GroupPeer? tryParse(Object? j) {
    if (j is! Map || j['id'] is! String) return null;
    return GroupPeer(
      id: j['id'] as String,
      name: j['name'] is String ? j['name'] as String : '',
      device: j['device'] is String ? j['device'] as String : '',
      share: j['share'] == true,
      at: j['at'] is int ? j['at'] as int : 0,
      person: j['person'] is String ? j['person'] as String : '',
      box: j['box'] is String ? j['box'] as String : '',
      headAt: j['headAt'] is int ? j['headAt'] as int : 0,
      hasHead: j['head'] != false,
      state: GroupPeerState.values.asNameMap()['${j['state']}'] ??
          GroupPeerState.ok,
      progress: decodeRecords(j['progress']),
      list: decodeRecords(j['list']),
      marks: decodeRecords(j['marks']),
      dates: decodeRecords(j['dates']),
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
    this.dates = const {},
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
    this.hidden = const {},
    this.expelling = const {},
    this.keysDoc = const {},
    this.claimAt = 0,
    this.device = '',
  });

  static const version = 1;

  /// Mis avances, como los recuerda la fusión.
  final SyncMemory progress;

  /// La lista común, ya fusionada.
  final SyncRecords list;

  /// Mis marcas sobre la lista.
  final SyncRecords marks;

  /// Las citas para ver algo a la vez, ya fusionadas: son de todos.
  final SyncRecords dates;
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

  /// Títulos que he pedido no compartir, por clave de contenido.
  final Set<String> hidden;

  /// Personas que estoy quitando y aún pueden tener algún aparato dentro: no
  /// reciben la clave nueva y se termina de quitarlas en cuanto haya red.
  final Set<String> expelling;

  /// Si llevo el grupo y se cambió la clave: el reparto que publico (a cada
  /// aparato, la clave vigente cifrada para él).
  final Map<String, dynamic> keysDoc;

  /// La última vez que intenté recoger el grupo por estar sin dueño (hora de
  /// aquí, ms).
  final int claimAt;

  /// Cómo se llama este aparato, como lo ven los demás.
  final String device;

  GroupMemory copyWith({
    SyncMemory? progress,
    SyncRecords? list,
    SyncRecords? marks,
    SyncRecords? dates,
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
    Set<String>? hidden,
    Set<String>? expelling,
    Map<String, dynamic>? keysDoc,
    int? claimAt,
    String? device,
  }) =>
      GroupMemory(
        progress: progress ?? this.progress,
        list: list ?? this.list,
        marks: marks ?? this.marks,
        dates: dates ?? this.dates,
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
        hidden: hidden ?? this.hidden,
        expelling: expelling ?? this.expelling,
        keysDoc: keysDoc ?? this.keysDoc,
        claimAt: claimAt ?? this.claimAt,
        device: device ?? this.device,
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
        'dates': encodeRecords(dates),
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
        'hidden': hidden.toList()..sort(),
        if (expelling.isNotEmpty) 'expelling': expelling.toList()..sort(),
        'keysDoc': keysDoc,
        'claimAt': claimAt,
        'device': device,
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
      dates: decodeRecords(j['dates']),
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
      hidden: {
        if (j['hidden'] is List)
          for (final k in j['hidden'] as List)
            if (k is String) k,
      },
      expelling: {
        if (j['expelling'] is List)
          for (final k in j['expelling'] as List)
            if (k is String) k,
      },
      keysDoc: j['keysDoc'] is Map
          ? (j['keysDoc'] as Map).cast<String, dynamic>()
          : const {},
      claimAt: j['claimAt'] is int ? j['claimAt'] as int : 0,
      device: j['device'] is String ? j['device'] as String : '',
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
