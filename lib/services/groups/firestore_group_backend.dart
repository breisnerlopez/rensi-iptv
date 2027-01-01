import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:rensi_iptv/repositories/prefs/grupos_prefs.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_endpoints.dart';
import 'package:rensi_iptv/services/groups/group_watch.dart';

/// Dónde se guarda la identidad anónima de esta instalación.
class GroupIdentityStore {
  const GroupIdentityStore();
  Future<String?> read() => groupIdentity.read();
  Future<void> write(String value) => groupIdentity.write(value);
  Future<void> delete() => groupIdentity.delete();
}

/// Respuesta del servicio que no es un éxito.
class _Rejected implements Exception {
  const _Rejected(this.status, this.code, [this.message = '']);
  final int status;

  /// `PERMISSION_DENIED`, `NOT_FOUND`, `RESOURCE_EXHAUSTED`…
  final String code;

  /// El detalle: en la identidad, el motivo (`USER_NOT_FOUND`…).
  final String message;

  /// La identidad ya no existe en el servicio: ni renovando vale.
  bool get identityGone => const [
        'USER_NOT_FOUND',
        'USER_DISABLED',
        'INVALID_REFRESH_TOKEN',
        'TOKEN_EXPIRED',
      ].any(message.contains);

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
class FirestoreGroupBackend extends GroupBackend implements GroupWatchChannel {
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
    bool retry = true,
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
    // El permiso ya no vale (caducó antes de lo previsto o se revocó): se
    // renueva y se repite, una vez.
    if (auth && retry && (r.statusCode == 401 || code == 'UNAUTHENTICATED')) {
      _token = null;
      return _send(method, uri, body: body, form: form, retry: false);
    }
    if (r.statusCode == 401 || code == 'UNAUTHENTICATED') {
      throw GroupException(GroupError.server, 'sin permiso');
    }
    throw _Rejected(r.statusCode, code, '${error['message'] ?? ''}');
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
      } on _Rejected catch (e) {
        // Solo si la identidad ya no existe en el servicio se estrena otra
        // (para el grupo será un desconocido, y así se le dirá). Cualquier
        // otra negativa es un fallo pasajero: se conserva quién soy.
        if (!e.identityGone) {
          throw GroupException(GroupError.server, 'permiso ${e.status}');
        }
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

  /// Vacío hasta que hay identidad.
  String get uid => _uid ?? '';

  /// Para probar las reglas: una escritura tal cual, como la mandaría un
  /// cliente modificado. Devuelve si el servicio la aceptó.
  @visibleForTesting
  Future<bool> debugCommit(List<Map<String, dynamic>> writes) async {
    try {
      await _commit(writes);
      return true;
    } on _Rejected catch (e) {
      if (e.denied || e.missing || e.code == 'FAILED_PRECONDITION') {
        return false;
      }
      _unexpected(e, 'prueba');
    }
  }

  @visibleForTesting
  String debugName(String path) => config.name(path);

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

  static const _suffix = {
    GroupPart.head: '',
    GroupPart.progress: '.p',
    GroupPart.list: '.l',
    GroupPart.keys: '.k',
  };

  String _member(String groupId, String memberId, GroupPart part) =>
      'groups/$groupId/members/$memberId${_suffix[part]}';

  String _person(String groupId, String person) =>
      'groups/$groupId/persons/$person';

  Never _unexpected(_Rejected e, String what) => throw GroupException(
      GroupError.invalidResponse, '$what ${e.status} ${e.code}');

  /// Cambia campos sueltos de un documento y, de paso, mueve contadores en
  /// el servicio sin leerlos antes.
  Map<String, dynamic> _patch(
    String path, {
    Map<String, dynamic> fields = const {},
    Map<String, int> add = const {},
    String? stamp,
  }) =>
      fields.isEmpty
          ? {
              'transform': {
                'document': config.name(path),
                'fieldTransforms': [
                  for (final e in add.entries)
                    {'fieldPath': e.key, 'increment': _int(e.value)},
                ],
              },
              'currentDocument': {'exists': true},
            }
          : {
              'update': {'name': config.name(path), 'fields': fields},
              'updateMask': {'fieldPaths': fields.keys.toList()},
              'updateTransforms': [
                for (final e in add.entries)
                  {'fieldPath': e.key, 'increment': _int(e.value)},
                if (stamp != null)
                  {'fieldPath': stamp, 'setToServerValue': _serverTime},
              ],
              'currentDocument': {'exists': true},
            };

  Map<String, dynamic> _plain(String path, Map<String, dynamic> fields) => {
        'update': {'name': config.name(path), 'fields': fields},
        'currentDocument': {'exists': false},
      };

  // ── Grupos ────────────────────────────────────────────────────────────────

  Future<void> _create(String me, String groupId, Uint8List meta,
          Uint8List head, GroupSeat seat) =>
      _commit([
        _plain('owners/$me', {'g': _str(groupId)}),
        _set(
          'groups/$groupId',
          {
            'owner': _str(me),
            'meta': _bytes(meta),
            'n': _int(1),
            'pn': _int(1),
            'gen': _int(1),
          },
          isNew: true,
          stamp: 'created',
        ),
        _plain(_person(groupId, seat.person), {
          'n': _int(1),
          'h': _str(seat.lock),
          'i': _int(seat.index),
        }),
        _set(
          _member(groupId, me, GroupPart.head),
          {
            'blob': _bytes(head),
            'inv': _str(''),
            'v': _int(format),
            'p': _str(seat.person),
          },
          isNew: true,
        ),
      ]);

  @override
  Future<void> createGroup(
      String groupId, Uint8List meta, Uint8List head, GroupSeat seat) async {
    _size(head, GroupPart.head);
    final me = await signIn();
    try {
      await _create(me, groupId, meta, head, seat);
      // Las reglas consultan cuatro documentos: cada uno, una lectura.
      _cost(reads: 4, writes: 4);
      return;
    } on _Rejected catch (e) {
      // Lo único que lo impide con datos bien formados: ya consto como dueño
      // de un grupo.
      final mine = await _get('owners/$me');
      _cost(reads: 1);
      if (mine == null) _unexpected(e, 'crear');
      final old = await _get('groups/${_readStr(mine['g'])}');
      _cost(reads: 1);
      if (old != null && _readStr(old['owner']) == me) {
        throw const GroupException(GroupError.alreadyOwner);
      }
    }
    // El apunte era de un grupo que ya no existe o que ya no es mío.
    try {
      await _commit([_delete('owners/$me')]);
      _cost(reads: 1, writes: 1);
      await _create(me, groupId, meta, head, seat);
      _cost(reads: 4, writes: 4);
    } on _Rejected catch (e) {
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
      persons: _readInt(f['pn']),
      devices: _readInt(f['n']),
    );
  }

  @override
  Future<void> putInvite(GroupInvite invite) async {
    final me = await signIn();
    try {
      await _commit([
        _plain('invites/${invite.id}', {
          'g': _str(invite.groupId),
          'k': _bytes(invite.wrappedKey),
          'exp': _time(invite.expires),
          'by': _str(me),
          if (invite.isForDevice) 'p': _str(invite.person),
        }),
      ]);
      _cost(reads: 1, writes: 1);
    } on _Rejected catch (e) {
      _cost(reads: 1);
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
      person: _readStr(f['p']),
    );
  }

  @override
  Future<GroupSeatInfo?> seat(String groupId, String person) async {
    final f = await _get(_person(groupId, person));
    _cost(reads: 1);
    if (f == null) return null;
    return GroupSeatInfo(devices: _readInt(f['n']), index: _readInt(f['i']));
  }

  @override
  Future<void> join(GroupInvite invite, Uint8List head, GroupSeat seat) async {
    _size(head, GroupPart.head);
    final me = await signIn();
    final groupId = invite.groupId;
    final seatPath = _person(groupId, seat.person);
    final isReturn = !invite.isForDevice && seat.proof.isNotEmpty;
    final isNew = !invite.isForDevice && !isReturn;
    try {
      await _commit([
        _set(
          _member(groupId, me, GroupPart.head),
          {
            'blob': _bytes(head),
            'inv': _str(invite.id),
            'v': _int(format),
            'p': _str(seat.person),
          },
          isNew: true,
        ),
        if (isNew)
          _plain(seatPath, {
            'n': _int(1),
            'h': _str(seat.lock),
            'i': _int(seat.index),
          })
        else if (isReturn)
          _patch(
            seatPath,
            fields: {
              'h': _str(seat.lock),
              'i': _int(seat.index),
              'proof': _str(seat.proof),
            },
            add: const {'n': 1},
          )
        else
          _patch(seatPath, add: const {'n': 1}),
        // La de aparato se gasta al usarla.
        if (invite.isForDevice) _delete('invites/${invite.id}'),
        _patch('groups/$groupId',
            add: {'n': 1, 'pn': isNew ? 1 : 0, 'gen': 1}),
      ]);
      // Grupo, invitación, quien la creó, veto, persona y mi cabecera.
      _cost(reads: 6, writes: invite.isForDevice ? 4 : 3);
    } on _Rejected catch (e) {
      _cost(reads: 6);
      if (!e.denied && !e.missing && e.code != 'ALREADY_EXISTS') {
        _unexpected(e, 'unirse');
      }
      // Las reglas no dicen por qué: se mira si es que no cabe nadie más.
      final f = await _get('groups/$groupId');
      _cost(reads: 1);
      if (f == null) throw const GroupException(GroupError.gone);
      final known = await _seatOrNull(groupId, seat.person);
      if (known != null &&
          known.devices >= GroupBackend.maxDevicesPerPerson) {
        throw const GroupException(GroupError.tooManyDevices);
      }
      if (_readInt(f['n']) >= GroupBackend.maxDevices ||
          (known == null && _readInt(f['pn']) >= GroupBackend.maxPersons)) {
        throw const GroupException(GroupError.full);
      }
      // ¿Me quitaron? Cada cual puede leer su propio veto.
      try {
        final ban = await _get('groups/$groupId/banned/$me');
        _cost(reads: 1);
        if (ban != null) throw const GroupException(GroupError.banned);
      } on _Rejected {
        _cost(reads: 1);
      }
      // La invitación dejó de valer entretanto (caducó, la anularon o quien
      // la creó ya no está).
      throw const GroupException(GroupError.codeExpired);
    }
  }

  @override
  Future<void> setMeta(String groupId, Uint8List meta) async {
    try {
      await _commit([
        _patch('groups/$groupId',
            fields: {'meta': _bytes(meta)},
            add: const {'gen': 1},
            stamp: 'mt'),
      ]);
      _cost(writes: 1);
    } on _Rejected catch (e) {
      if (e.missing) throw const GroupException(GroupError.gone);
      if (!e.denied) _unexpected(e, 'nombre');
      // O no llevo el grupo, o es demasiado pronto tras el último cambio.
      final f = await _get('groups/$groupId');
      _cost(reads: 1);
      if (f == null) throw const GroupException(GroupError.gone);
      if (_readStr(f['owner']) != await signIn()) {
        throw const GroupException(GroupError.notOwner);
      }
      throw GroupException(GroupError.server, 'nombre rechazado ${e.code}');
    }
  }

  Future<GroupSeatInfo?> _seatOrNull(String groupId, String person) async {
    try {
      return await seat(groupId, person);
    } on _Rejected {
      return null;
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
        var part = GroupPart.head, member = id;
        for (final e in _suffix.entries) {
          if (e.value.isNotEmpty && id.endsWith(e.value)) {
            part = e.key;
            member = id.substring(0, id.length - e.value.length);
          }
        }
        out.add(GroupDoc(
          memberId: member,
          part: part,
          blob: _readBytes(fields['blob']),
          at: _readMicros(fields['at']),
          written: _readMicros(fields['at']) ~/ 1000,
          person: part == GroupPart.head ? _readStr(fields['p']) : '',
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
          // La cabecera conserva la invitación con la que entró y su persona.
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

  /// Todo lo de un aparato: sus documentos y su estado de «Ver a la vez».
  List<Map<String, dynamic>> _deleteAll(String groupId, String memberId) => [
        for (final part in GroupPart.values)
          _delete(_member(groupId, memberId, part)),
        _delete(_watch(groupId, memberId)),
      ];

  // ── «Ver a la vez» ────────────────────────────────────────────────────────

  String _watch(String groupId, String memberId) =>
      'groups/$groupId/watch/$memberId';

  /// Cinco segundos exigen las reglas; uno más por si los relojes.
  @override
  Duration get minWatchGap => const Duration(seconds: 6);

  @override
  Future<void> putWatch(String groupId, Uint8List blob) async {
    if (blob.length > 2048) throw const GroupException(GroupError.tooLarge);
    final me = await signIn();
    try {
      await _commit([
        _set(_watch(groupId, me), {'blob': _bytes(blob), 'v': _int(format)}),
      ]);
      _cost(reads: 1, writes: 1);
    } on _Rejected catch (e) {
      _cost(reads: 1);
      if (!e.denied) _unexpected(e, 'ver a la vez');
      // Demasiado seguido o ya no soy miembro; lo segundo lo dirá la
      // siguiente consulta del grupo.
      throw GroupException(GroupError.server, 'estado rechazado ${e.code}');
    }
  }

  @override
  Future<List<GroupDoc>> readWatch(String groupId) async {
    final Object? j;
    try {
      j = await _send('POST', config.query('groups/$groupId'), body: {
        'structuredQuery': {
          'from': [
            {'collectionId': 'watch'},
          ],
        },
      });
    } on _Rejected catch (e) {
      _cost(reads: 1);
      if (e.denied) throw const GroupException(GroupError.expelled);
      _unexpected(e, 'ver a la vez');
    }
    final out = <GroupDoc>[];
    if (j is List) {
      for (final row in j) {
        final doc = row is Map ? row['document'] : null;
        if (doc is! Map || doc['fields'] is! Map) continue;
        final fields = doc['fields'] as Map;
        out.add(GroupDoc(
          memberId: '${doc['name']}'.split('/').last,
          part: GroupPart.head,
          blob: _readBytes(fields['blob']),
          at: _readMicros(fields['at']),
          written: _readMicros(fields['at']) ~/ 1000,
        ));
      }
    }
    _cost(reads: 1 + (out.isEmpty ? 1 : out.length));
    return out;
  }

  @override
  Future<void> clearWatch(String groupId) async {
    final me = await signIn();
    try {
      await _commit([_delete(_watch(groupId, me))]);
      _cost(writes: 1);
    } on _Rejected catch (e) {
      if (e.missing) return;
      if (!e.denied) _unexpected(e, 'ver a la vez');
      // Demasiado pronto tras la última escritura: quien llama espera.
      throw GroupException(GroupError.server, 'retirada rechazada ${e.code}');
    }
  }

  @override
  Future<void> remove(String groupId, String memberId,
      {bool ban = false}) async {
    final me = await signIn();
    final isMe = memberId == me;
    // De quién es el aparato que sale y cuántos le quedan a esa persona.
    Map<String, dynamic>? head;
    try {
      head = await _get(_member(groupId, memberId, GroupPart.head));
      _cost(reads: 2);
    } on _Rejected catch (e) {
      _cost(reads: 1);
      if (!e.denied) _unexpected(e, 'salir');
      // No me dejan leer: o no soy miembro, o el grupo ya no existe.
      final left = await _get('groups/$groupId');
      _cost(reads: 1);
      if (left != null) {
        throw GroupException(isMe ? GroupError.expelled : GroupError.notOwner);
      }
      if (!isMe) throw const GroupException(GroupError.notOwner);
      // Solo queda retirar lo mío.
      try {
        await _commit(_deleteAll(groupId, me));
        _cost(reads: 1, writes: GroupPart.values.length + 1);
      } on _Rejected {
        // Ya no quedaba nada.
      }
      return;
    }
    final banDoc = _set('groups/$groupId/banned/$memberId', const {});
    if (head == null) {
      if (isMe) throw const GroupException(GroupError.expelled);
      // Ya no está: como mucho, que no vuelva.
      try {
        await _commit([
          if (ban) banDoc,
          for (final part in GroupPart.values)
            if (part != GroupPart.head)
              _delete(_member(groupId, memberId, part)),
        ]);
        _cost(reads: 1, writes: ban ? 4 : 3);
      } on _Rejected catch (e) {
        _cost(reads: 1);
        if (e.denied) throw const GroupException(GroupError.notOwner);
        _unexpected(e, 'quitar');
      }
      return;
    }
    final person = _readStr(head['p']);
    final seatPath = _person(groupId, person);
    final known = await _get(seatPath);
    _cost(reads: 1);
    final isLast = known == null || _readInt(known['n']) <= 1;
    try {
      await _commit([
        if (ban) banDoc,
        ..._deleteAll(groupId, memberId),
        if (isLast) _delete(seatPath) else _patch(seatPath, add: const {'n': -1}),
        _patch(
          'groups/$groupId',
          fields: {'out': _str(memberId)},
          add: {'n': -1, 'pn': isLast ? -1 : 0, 'gen': 1},
        ),
      ]);
      // Grupo, la cabecera que sale y su persona; si no es la mía, la mía.
      _cost(
        reads: isMe ? 3 : 4,
        writes: GroupPart.values.length + 3 + (ban ? 1 : 0),
      );
    } on _Rejected catch (e) {
      _cost(reads: isMe ? 3 : 4);
      if (!e.denied && !e.missing) _unexpected(e, 'salir');
      throw GroupException(isMe ? GroupError.expelled : GroupError.notOwner);
    }
  }

  @override
  Future<void> transfer(String groupId, String memberId) async {
    final me = await signIn();
    try {
      await _commit([
        _patch('groups/$groupId',
            fields: {'owner': _str(memberId)},
            add: const {'gen': 1},
            stamp: 'since'),
        _delete('owners/$me'),
        _plain('owners/$memberId', {'g': _str(groupId)}),
      ]);
      _cost(reads: 4, writes: 3);
    } on _Rejected catch (e) {
      _cost(reads: 4);
      if (e.code == 'ALREADY_EXISTS') {
        throw const GroupException(GroupError.alreadyOwner);
      }
      if (e.missing) throw const GroupException(GroupError.gone);
      if (e.denied) throw const GroupException(GroupError.notOwner);
      _unexpected(e, 'traspasar');
    }
  }

  @override
  Future<void> claim(String groupId) async {
    final me = await signIn();
    final f = await _get('groups/$groupId');
    _cost(reads: 1);
    if (f == null) throw const GroupException(GroupError.gone);
    final old = _readStr(f['owner']);
    if (old == me) throw const GroupException(GroupError.notOwner);
    Future<void> attempt() => _commit([
          _patch('groups/$groupId',
              fields: {'owner': _str(me)},
              add: const {'gen': 1},
              stamp: 'since'),
          _plain('owners/$me', {'g': _str(groupId)}),
          _delete('owners/$old'),
        ]);
    try {
      try {
        await attempt();
      } on _Rejected catch (e) {
        if (e.code != 'ALREADY_EXISTS') rethrow;
        _cost(reads: 4);
        // Consto como dueño de otro grupo: si ya no lo soy, se limpia.
        final mine = await _get('owners/$me');
        final other =
            mine == null ? null : await _get('groups/${_readStr(mine['g'])}');
        _cost(reads: 2);
        if (other != null && _readStr(other['owner']) == me) {
          throw const GroupException(GroupError.alreadyOwner);
        }
        await _commit([_delete('owners/$me')]);
        _cost(reads: 1, writes: 1);
        await attempt();
      }
      _cost(reads: 4, writes: 3);
    } on _Rejected catch (e) {
      _cost(reads: 4);
      if (e.denied) {
        // O no soy miembro, o el grupo tiene dueño.
        try {
          await _get(_member(groupId, me, GroupPart.head));
          _cost(reads: 2);
        } on _Rejected {
          _cost(reads: 1);
          throw const GroupException(GroupError.expelled);
        }
        throw const GroupException(GroupError.notOwner);
      }
      if (e.missing) throw const GroupException(GroupError.gone);
      _unexpected(e, 'recoger');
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
    // Los vetos solo los ve y los borra quien lleva el grupo, mientras
    // existe.
    final banned = <String>[];
    try {
      final j = await _send('POST', config.query('groups/$groupId'), body: {
        'structuredQuery': {
          'from': [
            {'collectionId': 'banned'},
          ],
        },
      });
      if (j is List) {
        for (final row in j) {
          final doc = row is Map ? row['document'] : null;
          if (doc is Map) banned.add('${doc['name']}'.split('/').last);
        }
      }
      _cost(reads: 1 + (banned.isEmpty ? 1 : banned.length));
    } on _Rejected catch (e) {
      _cost(reads: 1);
      if (e.denied) throw const GroupException(GroupError.notOwner);
      _unexpected(e, 'borrar');
    }
    // Antes, todos los demás fuera: el grupo solo se borra cuando queda un
    // aparato, para que nadie siga dentro de algo que ya no se cuenta. Si se
    // corta a medias, el grupo sigue existiendo y se puede repetir.
    final others = {
      for (final d in all)
        if (d.memberId != me) d.memberId,
    };
    for (final id in others) {
      await remove(groupId, id);
    }
    var person = '';
    for (final d in all) {
      if (d.memberId == me && d.part == GroupPart.head) person = d.person;
    }
    // Lo último, de una vez: vetos, el grupo, mi apunte de dueño, mi persona
    // y mis documentos.
    try {
      await _commit([
        for (final u in banned.take(200)) _delete('groups/$groupId/banned/$u'),
        _delete('groups/$groupId'),
        _delete('owners/$me'),
        if (person.isNotEmpty) _delete(_person(groupId, person)),
        ..._deleteAll(groupId, me),
      ]);
      _cost(
        reads: 2,
        writes: (banned.length > 200 ? 200 : banned.length) +
            (person.isNotEmpty ? 3 : 2) +
            GroupPart.values.length +
            1,
      );
    } on _Rejected catch (e) {
      _cost(reads: 2);
      if (e.denied) throw const GroupException(GroupError.notOwner);
      _unexpected(e, 'borrar');
    }
  }
}
