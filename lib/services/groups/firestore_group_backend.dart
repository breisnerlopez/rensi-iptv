import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:rensi_iptv/repositories/prefs/grupos_prefs.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_endpoints.dart';

/// Dónde se guarda la identidad anónima de esta instalación.
class GroupIdentityStore {
  const GroupIdentityStore();
  Future<String?> read() => groupIdentity.read();
  Future<void> write(String value) => groupIdentity.write(value);
  Future<void> delete() => groupIdentity.delete();
}

/// Respuesta del servicio que no es un éxito.
class _Rejected implements Exception {
  const _Rejected(this.status, this.code);
  final int status;

  /// `PERMISSION_DENIED`, `NOT_FOUND`, `RESOURCE_EXHAUSTED`…
  final String code;

  bool get denied => status == 403 || code == 'PERMISSION_DENIED';
  bool get missing => status == 404 || code == 'NOT_FOUND';
}

/// Los grupos sobre Firestore, hablando REST: sin el SDK de Firebase, sin
/// `google-services.json` y sin depender de los servicios de Google Play, que
/// muchas TV no tienen al día.
///
/// - Identidad: anónima (Identity Toolkit). No pide correo ni cuenta.
/// - Documentos: los de `docs/dev/grupos.md`. Las condiciones de quién puede
///   qué están en las reglas publicadas (`docs/dev/grupos.rules`), no aquí:
///   este código solo traduce sus negativas.
/// - Todo va por HTTPS a tres servicios de Google; nada más sale del aparato.
class FirestoreGroupBackend extends GroupBackend {
  FirestoreGroupBackend({
    required this.config,
    http.Client? client,
    this.identity = const GroupIdentityStore(),
    DateTime Function()? clock,
    this.timeout = const Duration(seconds: 20),
  })  : _http = client ?? http.Client(),
        _clock = clock ?? DateTime.now;

  final GroupConfig config;
  final GroupIdentityStore identity;
  final Duration timeout;
  final http.Client _http;
  final DateTime Function() _clock;

  static const format = 1;

  String? _uid, _refresh, _token;
  DateTime _tokenUntil = DateTime.fromMillisecondsSinceEpoch(0);
  bool _loaded = false;

  /// Hora del servicio menos hora de aquí; null hasta la primera respuesta.
  Duration? _skew;

  /// Un minuto exigen las reglas; el margen cubre relojes y redes lentas.
  @override
  Duration get minWriteGap => const Duration(seconds: 65);

  void _cost({int reads = 0, int writes = 0}) =>
      onCost?.call(reads: reads, writes: writes);

  /// Lo que admiten las reglas. Se comprueba aquí para decirlo claro y no
  /// gastar una petición que se va a rechazar.
  static const maxHead = 4096, maxPart = 200000;

  static void _size(Uint8List blob, GroupPart part) {
    if (blob.length > (part == GroupPart.head ? maxHead : maxPart)) {
      throw const GroupException(GroupError.tooLarge);
    }
  }

  // ── Transporte ────────────────────────────────────────────────────────────

  Future<Object?> _send(
    String method,
    Uri uri, {
    Object? body,
    bool auth = true,
    bool form = false,
  }) async {
    final http.Response r;
    try {
      final request = http.Request(method, uri);
      if (auth) request.headers['Authorization'] = 'Bearer ${await _bearer()}';
      if (body != null) {
        if (form) {
          request.bodyFields = (body as Map).cast<String, String>();
        } else {
          request.headers['Content-Type'] = 'application/json';
          request.body = jsonEncode(body);
        }
      }
      r = await http.Response.fromStream(
          await _http.send(request).timeout(timeout));
    } on GroupException {
      rethrow;
    } on _Rejected {
      rethrow;
    } on SocketException {
      throw const GroupException(GroupError.offline);
    } on http.ClientException {
      throw const GroupException(GroupError.offline);
    } on TimeoutException {
      throw const GroupException(GroupError.offline);
    } on HandshakeException {
      throw const GroupException(GroupError.offline);
    }
    final date = r.headers['date'];
    if (date != null) {
      try {
        _skew = HttpDate.parse(date).difference(_clock());
      } catch (_) {
        // Sin fecha legible se sigue con la anterior.
      }
    }
    Object? json;
    try {
      json = r.body.isEmpty ? null : jsonDecode(r.body);
    } catch (_) {
      json = null;
    }
    if (r.statusCode >= 200 && r.statusCode < 300) return json;
    // Una consulta devuelve una lista, y el error viene dentro.
    final error = switch (json) {
      {'error': final Map e} => e,
      [{'error': final Map e}, ...] => e,
      _ => const <String, dynamic>{},
    };
    final code = '${error['status'] ?? error['message'] ?? ''}';
    if (r.statusCode == 429 || code == 'RESOURCE_EXHAUSTED') {
      throw GroupException(GroupError.quota, '$method ${uri.path}');
    }
    if (r.statusCode >= 500) {
      throw GroupException(GroupError.server, '${r.statusCode}');
    }
    throw _Rejected(r.statusCode, code);
  }

  // ── Identidad ─────────────────────────────────────────────────────────────

  Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final j = jsonDecode(await identity.read() ?? '') as Map;
      _uid = j['uid'] as String;
      _refresh = j['refresh'] as String;
    } catch (_) {
      _uid = _refresh = null;
    }
  }

  Future<String> _bearer() async {
    await _load();
    final token = _token;
    if (token != null && _clock().isBefore(_tokenUntil)) return token;
    if (!config.isConfigured) {
      throw const GroupException(GroupError.notConfigured);
    }
    final refresh = _refresh;
    if (refresh != null) {
      try {
        final j = await _send('POST', config.refresh,
            auth: false,
            form: true,
            body: {'grant_type': 'refresh_token', 'refresh_token': refresh});
        if (j case {'id_token': final String id, 'user_id': final String uid}) {
          await _keep(uid, '${j['refresh_token'] ?? refresh}', id,
              j['expires_in']);
          return id;
        }
        throw const GroupException(GroupError.invalidResponse, 'token');
      } on _Rejected {
        // La identidad ya no vale (se borró en el servicio): se estrena otra.
        // Para el grupo será un desconocido, y así se le dirá.
      }
    }
    try {
      final j = await _send('POST', config.signUp,
          auth: false, body: {'returnSecureToken': true});
      if (j
          case {
            'idToken': final String id,
            'localId': final String uid,
            'refreshToken': final String fresh,
          }) {
        await _keep(uid, fresh, id, j['expiresIn']);
        return id;
      }
    } on _Rejected catch (e) {
      throw GroupException(GroupError.server, 'alta ${e.code}');
    }
    throw const GroupException(GroupError.invalidResponse, 'alta');
  }

  Future<void> _keep(
      String uid, String refresh, String token, Object? expiresIn) async {
    final seconds = int.tryParse('$expiresIn') ?? 3600;
    _token = token;
    _tokenUntil = _clock().add(Duration(seconds: seconds - 120));
    if (uid == _uid && refresh == _refresh) return;
    _uid = uid;
    _refresh = refresh;
    await identity.write(jsonEncode({'uid': uid, 'refresh': refresh}));
  }

  @override
  Future<String> signIn() async {
    await _bearer();
    return _uid!;
  }

  /// Borra esta identidad del servicio y del aparato. No borra documentos:
  /// antes hay que salir del grupo o borrarlo.
  Future<void> deleteAccount() async {
    final token = await _bearer();
    try {
      await _send('POST', config.deleteAccount,
          auth: false, body: {'idToken': token});
    } on _Rejected catch (e) {
      _unexpected(e, 'baja');
    }
    _uid = _refresh = _token = null;
    await identity.delete();
  }

  @override
  Future<DateTime> now() async {
    if (_skew == null) {
      // Cualquier respuesta trae la hora: la del permiso no gasta lecturas.
      _token = null;
      await _bearer();
    }
    return _clock().add(_skew ?? Duration.zero);
  }

  // ── Valores y escrituras ──────────────────────────────────────────────────

  static Map<String, dynamic> _str(String s) => {'stringValue': s};
  static Map<String, dynamic> _int(int n) => {'integerValue': '$n'};
  static Map<String, dynamic> _bytes(List<int> b) =>
      {'bytesValue': base64Encode(b)};
  static Map<String, dynamic> _time(DateTime t) =>
      {'timestampValue': t.toUtc().toIso8601String()};

  static String _readStr(Object? v) =>
      v is Map && v['stringValue'] is String ? v['stringValue'] as String : '';
  static int _readInt(Object? v) =>
      v is Map ? int.tryParse('${v['integerValue']}') ?? 0 : 0;
  static Uint8List _readBytes(Object? v) {
    try {
      return base64Decode((v as Map)['bytesValue'] as String);
    } catch (_) {
      return Uint8List(0);
    }
  }

  /// En microsegundos: con menos precisión, «lo escrito después de» volvería
  /// a traer siempre el último documento.
  static int _readMicros(Object? v) {
    final raw = v is Map ? v['timestampValue'] : null;
    if (raw is! String) return 0;
    final m = RegExp(r'^(.*?)(?:\.(\d+))?Z$').firstMatch(raw);
    if (m == null) return 0;
    final whole = DateTime.tryParse('${m.group(1)}Z');
    if (whole == null) return 0;
    final fraction = (m.group(2) ?? '').padRight(6, '0').substring(0, 6);
    return whole.millisecondsSinceEpoch * 1000 + int.parse(fraction);
  }

  static DateTime _readTime(Object? v) =>
      DateTime.fromMicrosecondsSinceEpoch(_readMicros(v), isUtc: true);

  static const _serverTime = 'REQUEST_TIME';

  /// Escribe el documento entero y pone `at` (u otro campo) a la hora del
  /// servicio. Con [isNew], solo si no existía.
  Map<String, dynamic> _set(
    String path,
    Map<String, dynamic> fields, {
    bool? isNew,
    String stamp = 'at',
    List<String>? only,
  }) =>
      {
        'update': {'name': config.name(path), 'fields': fields},
        if (only != null) 'updateMask': {'fieldPaths': only},
        'updateTransforms': [
          {'fieldPath': stamp, 'setToServerValue': _serverTime},
        ],
        if (isNew != null) 'currentDocument': {'exists': !isNew},
      };

  Map<String, dynamic> _delete(String path) => {'delete': config.name(path)};

  /// Entra o sale alguien: el contador y su número de cambios, en el servicio
  /// y sin leer antes.
  Map<String, dynamic> _count(String groupId, int step) => {
        'transform': {
          'document': config.name('groups/$groupId'),
          'fieldTransforms': [
            {'fieldPath': 'n', 'increment': _int(step)},
            {'fieldPath': 'gen', 'increment': _int(1)},
          ],
        },
      };

  Future<void> _commit(List<Map<String, dynamic>> writes) =>
      _send('POST', config.commit, body: {'writes': writes});

  Future<Map<String, dynamic>?> _get(String path) async {
    try {
      final j = await _send('GET', config.doc(path));
      return j is Map ? (j['fields'] as Map?)?.cast<String, dynamic>() ?? {} : {};
    } on _Rejected catch (e) {
      if (e.missing) return null;
      rethrow;
    }
  }

  static String _docId(String memberId, GroupPart part) => switch (part) {
        GroupPart.head => memberId,
        GroupPart.progress => '$memberId.p',
        GroupPart.list => '$memberId.l',
      };

  String _member(String groupId, String memberId, GroupPart part) =>
      'groups/$groupId/members/${_docId(memberId, part)}';

  Never _unexpected(_Rejected e, String what) => throw GroupException(
      GroupError.invalidResponse, '$what ${e.status} ${e.code}');

  // ── Grupos ────────────────────────────────────────────────────────────────

  @override
  Future<void> createGroup(
      String groupId, Uint8List meta, Uint8List head) async {
    _size(head, GroupPart.head);
    final me = await signIn();
    try {
      await _commit([
        _set('owners/$me', {'g': _str(groupId)}, isNew: true, stamp: 'at')
          ..remove('updateTransforms'),
        _set(
          'groups/$groupId',
          {'owner': _str(me), 'meta': _bytes(meta), 'n': _int(1), 'gen': _int(1)},
          isNew: true,
          stamp: 'created',
        ),
        _set(
          _member(groupId, me, GroupPart.head),
          {'blob': _bytes(head), 'inv': _str(''), 'v': _int(format)},
          isNew: true,
        ),
      ]);
      // Las reglas consultan tres documentos: cada uno, una lectura.
      _cost(reads: 3, writes: 3);
    } on _Rejected catch (e) {
      // Lo único que lo impide con datos bien formados: ya creé otro grupo.
      if (await _get('owners/$me') != null) {
        _cost(reads: 1);
        throw const GroupException(GroupError.alreadyOwner);
      }
      _unexpected(e, 'crear');
    }
  }

  @override
  Future<GroupInfo> group(String groupId) async {
    final f = await _get('groups/$groupId');
    _cost(reads: 1);
    if (f == null) throw const GroupException(GroupError.gone);
    return GroupInfo(
      ownerId: _readStr(f['owner']),
      meta: _readBytes(f['meta']),
      gen: _readInt(f['gen']),
    );
  }

  @override
  Future<void> putInvite(GroupInvite invite) async {
    final me = await signIn();
    try {
      await _commit([
        _set(
          'invites/${invite.id}',
          {
            'g': _str(invite.groupId),
            'k': _bytes(invite.wrappedKey),
            'exp': _time(invite.expires),
            'by': _str(me),
          },
          isNew: true,
        )..remove('updateTransforms'),
      ]);
      _cost(reads: 1, writes: 1);
    } on _Rejected catch (e) {
      if (e.denied) throw const GroupException(GroupError.notOwner);
      _unexpected(e, 'invitar');
    }
  }

  @override
  Future<void> deleteInvite(String inviteId) async {
    try {
      await _commit([_delete('invites/$inviteId')]);
      _cost(writes: 1);
    } on _Rejected catch (e) {
      // La que ya no existe se rechaza igual que la ajena: no hay nada que
      // borrar.
      if (!e.denied && !e.missing) _unexpected(e, 'anular');
    }
  }

  @override
  Future<GroupInvite?> findInvite(String inviteId) async {
    final f = await _get('invites/$inviteId');
    _cost(reads: 1);
    if (f == null) return null;
    return GroupInvite(
      id: inviteId,
      groupId: _readStr(f['g']),
      wrappedKey: _readBytes(f['k']),
      expires: _readTime(f['exp']),
    );
  }

  @override
  Future<void> join(String groupId, String inviteId, Uint8List head) async {
    _size(head, GroupPart.head);
    final me = await signIn();
    try {
      await _commit([
        _set(
          _member(groupId, me, GroupPart.head),
          {'blob': _bytes(head), 'inv': _str(inviteId), 'v': _int(format)},
          isNew: true,
        ),
        _count(groupId, 1),
      ]);
      // Grupo, invitación, veto y mi cabecera.
      _cost(reads: 4, writes: 2);
    } on _Rejected catch (e) {
      _cost(reads: 4);
      if (!e.denied && e.code != 'ALREADY_EXISTS') _unexpected(e, 'unirse');
      // Las reglas no dicen por qué: se mira si es que no cabe nadie más.
      final f = await _get('groups/$groupId');
      _cost(reads: 1);
      if (f == null) throw const GroupException(GroupError.gone);
      if (_readInt(f['n']) >= 8) throw const GroupException(GroupError.full);
      throw const GroupException(GroupError.expelled);
    }
  }

  @override
  Future<List<GroupDoc>> read(String groupId, {int since = 0}) async {
    final Object? j;
    try {
      j = await _send('POST', config.query('groups/$groupId'), body: {
        'structuredQuery': {
          'from': [
            {'collectionId': 'members'},
          ],
          if (since > 0)
            'where': {
              'fieldFilter': {
                'field': {'fieldPath': 'at'},
                'op': 'GREATER_THAN',
                'value': _time(
                    DateTime.fromMicrosecondsSinceEpoch(since, isUtc: true)),
              },
            },
          'orderBy': [
            {
              'field': {'fieldPath': 'at'},
              'direction': 'ASCENDING',
            },
          ],
        },
      });
    } on _Rejected catch (e) {
      _cost(reads: 1);
      if (e.denied) throw const GroupException(GroupError.expelled);
      _unexpected(e, 'leer');
    }
    final out = <GroupDoc>[];
    if (j is List) {
      for (final row in j) {
        final doc = row is Map ? row['document'] : null;
        if (doc is! Map) continue;
        final id = '${doc['name']}'.split('/').last;
        final fields = doc['fields'];
        if (fields is! Map) continue;
        final (member, part) = switch (id) {
          _ when id.endsWith('.p') =>
            (id.substring(0, id.length - 2), GroupPart.progress),
          _ when id.endsWith('.l') =>
            (id.substring(0, id.length - 2), GroupPart.list),
          _ => (id, GroupPart.head),
        };
        out.add(GroupDoc(
          memberId: member,
          part: part,
          blob: _readBytes(fields['blob']),
          at: _readMicros(fields['at']),
        ));
      }
    }
    // Una consulta vacía cuesta una lectura, y la regla que comprueba que soy
    // miembro, otra.
    _cost(reads: 1 + (out.isEmpty ? 1 : out.length));
    return out;
  }

  @override
  Future<void> put(String groupId, GroupPart part, Uint8List blob) async {
    _size(blob, part);
    final me = await signIn();
    final isHead = part == GroupPart.head;
    try {
      await _commit([
        _set(
          _member(groupId, me, part),
          {'blob': _bytes(blob), 'v': _int(format)},
          // La cabecera conserva la invitación con la que entró.
          only: isHead ? const ['blob', 'v'] : null,
          isNew: isHead ? false : null,
        ),
      ]);
      _cost(reads: isHead ? 0 : 1, writes: 1);
    } on _Rejected catch (e) {
      if (!e.denied && !e.missing && e.code != 'FAILED_PRECONDITION') {
        _unexpected(e, 'subir');
      }
      // Una negativa puede ser «demasiado pronto» o «ya no eres miembro». Solo
      // lo segundo acaba con el grupo en este aparato: se comprueba.
      _cost(reads: 2);
      try {
        if (await _get(_member(groupId, me, GroupPart.head)) != null) {
          throw GroupException(GroupError.server, 'subida rechazada ${e.code}');
        }
      } on _Rejected {
        // Ni leer mi cabecera me dejan.
      }
      throw const GroupException(GroupError.expelled);
    }
  }

  @override
  Future<void> remove(String groupId, String memberId,
      {bool ban = false}) async {
    final me = await signIn();
    final docs = [
      for (final part in GroupPart.values)
        _delete(_member(groupId, memberId, part)),
    ];
    try {
      await _commit([
        if (ban && memberId != me)
          _set('groups/$groupId/banned/$memberId', const {}, isNew: true),
        ...docs,
        _count(groupId, -1),
      ]);
      _cost(reads: 2, writes: docs.length + (ban && memberId != me ? 2 : 1));
    } on _Rejected catch (e) {
      _cost(reads: 2);
      if (!e.denied && !e.missing) _unexpected(e, 'salir');
      if (memberId != me) throw const GroupException(GroupError.notOwner);
      // Puede que el grupo ya no exista: entonces solo queda retirar lo mío.
      if (await _get('groups/$groupId') != null) {
        _cost(reads: 1);
        throw const GroupException(GroupError.expelled);
      }
      try {
        await _commit(docs);
        _cost(reads: 1, writes: docs.length);
      } on _Rejected {
        // Ya no quedaba nada.
      }
    }
  }

  @override
  Future<void> deleteGroup(String groupId) async {
    final me = await signIn();
    // Primero qué hay: después de borrar el grupo ya no se podría listar con
    // las mismas garantías.
    final List<GroupDoc> all;
    try {
      all = await read(groupId);
    } on GroupException catch (e) {
      if (e.error != GroupError.expelled) rethrow;
      // O no soy miembro, o ya no hay grupo que borrar.
      final left = await _get('groups/$groupId');
      _cost(reads: 1);
      if (left == null) return;
      throw const GroupException(GroupError.notOwner);
    }
    try {
      await _commit([_delete('groups/$groupId'), _delete('owners/$me')]);
      _cost(reads: 1, writes: 2);
    } on _Rejected catch (e) {
      if (e.denied) throw const GroupException(GroupError.notOwner);
      _unexpected(e, 'borrar');
    }
    // Lo de todos, y mi cabecera al final: mientras existe, puedo retirar lo
    // de los demás. De ocho en ocho, que es lo que admiten las reglas.
    final paths = [
      for (final d in all)
        if (!(d.memberId == me && d.part == GroupPart.head))
          _member(groupId, d.memberId, d.part),
    ];
    for (var i = 0; i < paths.length; i += 8) {
      final chunk = paths.sublist(i, i + 8 > paths.length ? paths.length : i + 8);
      try {
        await _commit([for (final p in chunk) _delete(p)]);
        // Mis partes las borro sin más; para las ajenas las reglas miran
        // que el grupo ya no existe y que yo estaba en él.
        final others = chunk.any((p) => !p.contains('/$me.'));
        _cost(reads: others ? 2 : 0, writes: chunk.length);
      } on _Rejected {
        // Lo que quede lo retira cada miembro al enterarse.
      }
    }
    try {
      await _commit([_delete(_member(groupId, me, GroupPart.head))]);
      _cost(reads: 1, writes: 1);
    } on _Rejected {
      // Ídem.
    }
  }
}
