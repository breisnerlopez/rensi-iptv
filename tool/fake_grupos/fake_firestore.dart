// Firestore y la identidad anónima de Firebase, simulados en memoria para
// probar `FirestoreGroupBackend` sin red: las mismas rutas REST, las mismas
// respuestas y las condiciones de `docs/dev/grupos.rules` escritas a mano.
//
// NO es el emulador oficial: lo que aquí pasa solo demuestra que el cliente y
// esta lectura de las reglas casan. Que las reglas publicadas digan lo mismo
// se comprueba aparte, contra el emulador o el proyecto real.
//
// Dart puro (sin Flutter): `dart run tool/fake_grupos/serve.dart` lo sirve en
// 127.0.0.1.
import 'dart:convert';

class FakeResponse {
  FakeResponse(this.status, this.body, this.date);
  final int status;
  final Object? body;
  final DateTime date;

  String get text => body == null ? '' : jsonEncode(body);
}

/// Una petición rechazada, con el código que daría Firestore.
class _Refused implements Exception {
  _Refused(this.http, this.status, [this.message = '']);
  final int http;
  final String status;
  final String message;
}

typedef _Fields = Map<String, dynamic>;

/// Lo que ve una regla: el estado antes de la escritura y el que quedaría.
class _Rules {
  _Rules(this.before, this.after, this.uid, this.now);

  final Map<String, _Fields> before, after;
  final String? uid;

  /// Hora de la petición, en microsegundos.
  final int now;

  /// Documentos consultados: cada uno se cobra como una lectura.
  final touched = <String>{};

  _Fields? get(String path) {
    touched.add(path);
    return before[path];
  }

  bool exists(String path) => get(path) != null;

  _Fields? getAfter(String path) {
    touched.add(path);
    return after[path];
  }

  bool existsAfter(String path) => getAfter(path) != null;
}

class FakeFirestore {
  FakeFirestore({DateTime Function()? clock, this.project = 'qa'})
      : clock = clock ?? DateTime.now;

  DateTime Function() clock;
  final String project;

  /// Ruta (`groups/g1/members/u1`) → campos, en el JSON de Firestore.
  final docs = <String, _Fields>{};

  /// Cuota diaria agotada: todo Firestore responde 429.
  bool exhausted = false;

  /// Lo cobrado en total y cuántas peticiones llegaron a Firestore.
  int reads = 0, writes = 0, requests = 0;

  /// Todo lo pedido, para comprobar qué sale del aparato.
  final log = <String>[];

  static const maxMembers = 8;
  static const _writeGap = 60 * 1000000;

  final _tokens = <String, String>{};
  final _refresh = <String, String>{};
  var _users = 0;
  int _last = 0;

  String get _prefix => 'projects/$project/databases/(default)/documents/';

  /// Cada escritura lleva una hora distinta, como en el servicio real.
  int _stamp() {
    final now = clock().microsecondsSinceEpoch;
    return _last = now > _last ? now : _last + 1;
  }

  static String _iso(int micros) {
    final t = DateTime.fromMicrosecondsSinceEpoch(micros, isUtc: true);
    final s = t.toIso8601String();
    // Siempre con seis decimales, como Firestore.
    final base = s.substring(0, 19);
    return '$base.${'${micros % 1000000}'.padLeft(6, '0')}Z';
  }

  static int _micros(Object? value) {
    final raw = value is Map ? value['timestampValue'] : null;
    if (raw is! String) return -1;
    final m = RegExp(r'^(.*?)(?:\.(\d+))?Z$').firstMatch(raw);
    final whole = m == null ? null : DateTime.tryParse('${m.group(1)}Z');
    if (whole == null) return -1;
    final fraction = (m!.group(2) ?? '').padRight(6, '0').substring(0, 6);
    return whole.millisecondsSinceEpoch * 1000 + int.parse(fraction);
  }

  static String? _str(Object? v) =>
      v is Map && v['stringValue'] is String ? v['stringValue'] as String : null;
  static int? _int(Object? v) =>
      v is Map && v.containsKey('integerValue')
          ? int.tryParse('${v['integerValue']}')
          : null;
  static int? _bytesLength(Object? v) {
    if (v is! Map || v['bytesValue'] is! String) return null;
    try {
      return base64Decode(v['bytesValue'] as String).length;
    } catch (_) {
      return null;
    }
  }

  // ── Entrada ───────────────────────────────────────────────────────────────

  Future<FakeResponse> handle(
    String method,
    Uri uri,
    Map<String, String> headers,
    String body,
  ) async {
    final now = clock();
    final path = uri.path;
    log.add('$method $path $body');
    try {
      if (path.endsWith('/accounts:signUp')) {
        return FakeResponse(200, _signUp(), now);
      }
      if (path.endsWith('/v1/token')) {
        return FakeResponse(200, _renew(Uri.splitQueryString(body)), now);
      }
      requests++;
      if (exhausted) {
        throw _Refused(429, 'RESOURCE_EXHAUSTED', 'Quota exceeded.');
      }
      final auth = headers.entries
          .firstWhere((e) => e.key.toLowerCase() == 'authorization',
              orElse: () => const MapEntry('', ''))
          .value;
      final uid = _tokens[auth.replaceFirst('Bearer ', '')];
      final json = body.isEmpty ? null : jsonDecode(body);
      final decoded = Uri.decodeComponent(path);
      if (decoded.endsWith('/documents:commit')) {
        return FakeResponse(200, _commit(uid, json as Map), now);
      }
      final at = decoded.indexOf(_prefix);
      if (at < 0) throw _Refused(404, 'NOT_FOUND');
      final rest = decoded.substring(at + _prefix.length);
      if (rest.endsWith(':runQuery')) {
        final parent = rest.substring(0, rest.length - ':runQuery'.length);
        return FakeResponse(200, _query(uid, parent, json as Map), now);
      }
      if (method == 'GET') return FakeResponse(200, _get(uid, rest), now);
      throw _Refused(404, 'NOT_FOUND');
    } on _Refused catch (e) {
      final error = {
        'error': {'code': e.http, 'message': e.message, 'status': e.status},
      };
      // Las consultas devuelven una lista también al fallar.
      return FakeResponse(
          e.http, path.endsWith(':runQuery') ? [error] : error, now);
    }
  }

  // ── Identidad ─────────────────────────────────────────────────────────────

  Map<String, dynamic> _signUp() {
    final uid = 'u${++_users}';
    _tokens['t-$uid'] = uid;
    _refresh['r-$uid'] = uid;
    return {
      'idToken': 't-$uid',
      'refreshToken': 'r-$uid',
      'localId': uid,
      'expiresIn': '3600',
    };
  }

  Map<String, dynamic> _renew(Map<String, String> form) {
    final uid = _refresh[form['refresh_token']];
    if (uid == null) {
      throw _Refused(400, 'INVALID_ARGUMENT', 'INVALID_REFRESH_TOKEN');
    }
    return {
      'id_token': 't-$uid',
      'refresh_token': 'r-$uid',
      'user_id': uid,
      'expires_in': '3600',
    };
  }

  /// Borra una identidad en el servicio, como haría su dueño desde la consola.
  void forgetUser(String uid) {
    _tokens.removeWhere((_, u) => u == uid);
    _refresh.removeWhere((_, u) => u == uid);
  }

  // ── Lecturas ──────────────────────────────────────────────────────────────

  Map<String, dynamic> _shape(String path, _Fields fields) => {
        'name': '$_prefix$path',
        'fields': {
          for (final e in fields.entries)
            if (!e.key.startsWith('__')) e.key: e.value,
        },
        'updateTime': _iso(fields['__at'] as int),
      };

  Map<String, dynamic> _get(String? uid, String path) {
    final rules = _Rules(docs, docs, uid, _stamp());
    final ok = _allow(rules, 'get', path, docs[path], null);
    reads += rules.touched.length;
    if (!ok) throw _Refused(403, 'PERMISSION_DENIED');
    final doc = docs[path];
    reads++;
    if (doc == null) throw _Refused(404, 'NOT_FOUND');
    return _shape(path, doc);
  }

  List<Map<String, dynamic>> _query(String? uid, String parent, Map body) {
    final q = body['structuredQuery'] as Map;
    final collection = ((q['from'] as List).single as Map)['collectionId'];
    final prefix = '$parent/$collection/';
    final rules = _Rules(docs, docs, uid, _stamp());
    final ok = _allow(rules, 'list', '${prefix}x', null, null);
    reads += rules.touched.length;
    if (!ok) throw _Refused(403, 'PERMISSION_DENIED');
    var since = -1;
    final where = q['where'];
    if (where is Map) {
      final f = where['fieldFilter'] as Map;
      if ((f['field'] as Map)['fieldPath'] != 'at' ||
          f['op'] != 'GREATER_THAN') {
        throw _Refused(400, 'INVALID_ARGUMENT', 'consulta no simulada');
      }
      since = _micros(f['value']);
    }
    final found = [
      for (final e in docs.entries)
        if (e.key.startsWith(prefix) &&
            !e.key.substring(prefix.length).contains('/') &&
            _micros(e.value['at']) > since)
          e,
    ]..sort((a, b) =>
        _micros(a.value['at']).compareTo(_micros(b.value['at'])));
    reads += found.isEmpty ? 1 : found.length;
    final readTime = _iso(_stamp());
    if (found.isEmpty) {
      return [
        {'readTime': readTime},
      ];
    }
    return [
      for (final e in found)
        {'document': _shape(e.key, e.value), 'readTime': readTime},
    ];
  }

  // ── Escrituras ────────────────────────────────────────────────────────────

  String _pathOf(Object? name) {
    final s = '$name';
    if (!s.startsWith(_prefix)) throw _Refused(400, 'INVALID_ARGUMENT', s);
    return s.substring(_prefix.length);
  }

  Map<String, dynamic> _commit(String? uid, Map body) {
    final now = _stamp();
    final after = {for (final e in docs.entries) e.key: {...e.value}};
    final changes = <({String path, String op})>[];
    for (final raw in body['writes'] as List) {
      final w = raw as Map;
      if (w['delete'] != null) {
        final path = _pathOf(w['delete']);
        after.remove(path);
        changes.add((path: path, op: 'delete'));
        continue;
      }
      final transform = w['transform'];
      final update = w['update'];
      final path = _pathOf(transform is Map ? transform['document'] : (update as Map)['name']);
      final old = docs[path];
      final precondition = (w['currentDocument'] as Map?)?['exists'];
      if (precondition == false && old != null) {
        throw _Refused(409, 'ALREADY_EXISTS');
      }
      if (precondition == true && old == null) {
        throw _Refused(404, 'NOT_FOUND');
      }
      final _Fields next;
      if (update is Map) {
        final fields = ((update['fields'] as Map?) ?? const {})
            .cast<String, dynamic>();
        final mask = (w['updateMask'] as Map?)?['fieldPaths'] as List?;
        if (mask == null) {
          next = {...fields};
        } else {
          next = {...?after[path]}..remove('__at');
          for (final f in mask) {
            if (fields.containsKey(f)) {
              next['$f'] = fields[f];
            } else {
              next.remove(f);
            }
          }
        }
      } else {
        if (after[path] == null) throw _Refused(404, 'NOT_FOUND');
        next = {...after[path]!}..remove('__at');
      }
      for (final t in [
        ...?(w['updateTransforms'] as List?),
        ...?((transform as Map?)?['fieldTransforms'] as List?),
      ]) {
        final field = '${(t as Map)['fieldPath']}';
        if (t['setToServerValue'] == 'REQUEST_TIME') {
          next[field] = {'timestampValue': _iso(now)};
        } else if (t['increment'] != null) {
          next[field] = {
            'integerValue':
                '${(_int(next[field]) ?? 0) + (_int(t['increment']) ?? 0)}',
          };
        } else {
          throw _Refused(400, 'INVALID_ARGUMENT', 'transformación no simulada');
        }
      }
      next['__at'] = now;
      after[path] = next;
      changes.add((path: path, op: old == null ? 'create' : 'update'));
    }
    final rules = _Rules(docs, after, uid, now);
    var ok = true;
    for (final c in changes) {
      ok = ok && _allow(rules, c.op, c.path, docs[c.path], after[c.path]);
    }
    reads += rules.touched.length;
    if (!ok) throw _Refused(403, 'PERMISSION_DENIED');
    docs
      ..clear()
      ..addAll(after);
    writes += changes.length;
    return {'commitTime': _iso(now)};
  }

  // ── Reglas: docs/dev/grupos.rules, a mano ─────────────────────────────────

  static bool _only(_Fields d, Set<String> keys) =>
      d.keys.every((k) => k.startsWith('__') || keys.contains(k));

  bool _validHead(_Fields d, int now) =>
      _only(d, {'blob', 'at', 'inv', 'v'}) &&
      (_bytesLength(d['blob']) ?? 1 << 30) <= 4096 &&
      _micros(d['at']) == now &&
      _str(d['inv']) != null &&
      _str(d['inv'])!.length <= 64 &&
      _int(d['v']) != null;

  bool _validPart(_Fields d, int now) =>
      _only(d, {'blob', 'at', 'v'}) &&
      (_bytesLength(d['blob']) ?? 1 << 30) <= 200000 &&
      _micros(d['at']) == now &&
      _int(d['v']) != null;

  bool _notTooSoon(_Fields old, int now) =>
      now >= _micros(old['at']) + _writeGap;

  bool _allow(
      _Rules r, String op, String path, _Fields? before, _Fields? after) {
    final me = r.uid;
    if (me == null) return false;
    final p = path.split('/');
    bool isMember(String g) => r.exists('groups/$g/members/$me');
    String? ownerOf(String g) => _str(r.get('groups/$g')?['owner']);
    bool countMoves(String g, int step) {
      final a = r.getAfter('groups/$g'), b = r.get('groups/$g');
      if (a == null || b == null) return false;
      return _int(a['n']) == _int(b['n'])! + step &&
          _int(a['gen']) == _int(b['gen'])! + 1;
    }

    if (p.length == 2 && p[0] == 'owners') {
      final u = p[1];
      return switch (op) {
        'get' => u == me,
        'create' => u == me &&
            _only(after!, {'g'}) &&
            _str(after['g']) != null &&
            _str(r.getAfter('groups/${_str(after['g'])}')?['owner']) == me,
        'delete' => u == me &&
            before != null &&
            !r.existsAfter('groups/${_str(before['g'])}'),
        _ => false,
      };
    }

    if (p.length == 2 && p[0] == 'invites') {
      switch (op) {
        case 'get':
          return true;
        case 'create':
          final d = after!;
          final exp = _micros(d['exp']);
          return _only(d, {'g', 'k', 'exp', 'by'}) &&
              _str(d['by']) == me &&
              _str(d['g']) != null &&
              ownerOf(_str(d['g'])!) == me &&
              (_bytesLength(d['k']) ?? 1 << 30) <= 128 &&
              exp > r.now &&
              exp <= r.now + 7 * 24 * 3600 * 1000000;
        case 'delete':
          return before != null && _str(before['by']) == me;
      }
      return false;
    }

    if (p.length == 2 && p[0] == 'groups') {
      final g = p[1];
      switch (op) {
        case 'get':
          return true;
        case 'create':
          final d = after!;
          return _only(d, {'owner', 'meta', 'n', 'gen', 'created'}) &&
              _str(d['owner']) == me &&
              _int(d['n']) == 1 &&
              _int(d['gen']) == 1 &&
              (_bytesLength(d['meta']) ?? 1 << 30) <= 2048 &&
              _micros(d['created']) == r.now &&
              _str(r.getAfter('owners/$me')?['g']) == g &&
              r.existsAfter('groups/$g/members/$me');
        case 'update':
          final a = after!, b = before!;
          final changed = {
            for (final k in {...a.keys, ...b.keys})
              if (!k.startsWith('__') && jsonEncode(a[k]) != jsonEncode(b[k]))
                k,
          };
          if (!changed.every({'n', 'gen'}.contains)) return false;
          final n = _int(a['n']), old = _int(b['n']);
          if (n == null || old == null) return false;
          if (_int(a['gen']) != (_int(b['gen']) ?? 0) + 1) return false;
          final head = 'groups/$g/members/$me';
          return (n == old + 1 &&
                  n <= maxMembers &&
                  !r.exists(head) &&
                  r.existsAfter(head)) ||
              (n == old - 1 && r.exists(head) && !r.existsAfter(head)) ||
              (_str(b['owner']) == me && n == old - 1 && n >= 1);
        case 'delete':
          return before != null && _str(before['owner']) == me;
      }
      return false;
    }

    if (p.length == 4 && p[0] == 'groups' && p[2] == 'members') {
      final g = p[1], d = p[3];
      final isPart = RegExp(r'^.*[.][pl]$').hasMatch(d);
      final isMyPart = d == '$me.p' || d == '$me.l';
      switch (op) {
        case 'get':
        case 'list':
          return isMember(g);
        case 'create':
          if (d == me) {
            if (!_validHead(after!, r.now)) return false;
            if (!r.exists('groups/$g') &&
                _str(r.getAfter('groups/$g')?['owner']) == me) {
              return true;
            }
            final invite = r.get('invites/${_str(after['inv'])}');
            return invite != null &&
                _str(invite['g']) == g &&
                _micros(invite['exp']) > r.now &&
                !r.exists('groups/$g/banned/$me') &&
                countMoves(g, 1);
          }
          return isMyPart && isMember(g) && _validPart(after!, r.now);
        case 'update':
          if (d == me) {
            return _validHead(after!, r.now) &&
                _str(after['inv']) == _str(before!['inv']) &&
                _notTooSoon(before, r.now);
          }
          return isMyPart &&
              isMember(g) &&
              _validPart(after!, r.now) &&
              _notTooSoon(before!, r.now);
        case 'delete':
          if (isMyPart) return true;
          if (!r.exists('groups/$g') &&
              (d == me || r.exists('groups/$g/members/$me'))) {
            return true;
          }
          if (d != me && isPart && ownerOf(g) == me) return true;
          return !isPart &&
              (d == me || ownerOf(g) == me) &&
              countMoves(g, -1);
      }
      return false;
    }

    if (p.length == 4 && p[0] == 'groups' && p[2] == 'banned') {
      if (ownerOf(p[1]) != me) return false;
      return switch (op) {
        'get' || 'list' || 'delete' => true,
        'create' => _only(after!, {'at'}) && _micros(after['at']) == r.now,
        _ => false,
      };
    }
    return false;
  }

  // ── Para los tests ────────────────────────────────────────────────────────

  /// Identidades con cabecera en un grupo.
  Set<String> membersOf(String groupId) => {
        for (final path in docs.keys)
          if (path.startsWith('groups/$groupId/members/') &&
              !RegExp(r'[.][pl]$').hasMatch(path))
            path.split('/').last,
      };

  Iterable<String> get groupIds => [
        for (final path in docs.keys)
          if (path.split('/') case ['groups', final g]) g,
      ];
}
