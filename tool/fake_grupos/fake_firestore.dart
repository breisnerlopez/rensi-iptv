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

import 'package:crypto/crypto.dart' show sha256;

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

  /// Renovar el permiso falla con este código (un fallo pasajero, no una
  /// identidad borrada).
  int? refreshFails;

  /// Firestore no reconoce ningún permiso (401), ni los recién renovados.
  bool rejectAll = false;

  /// A partir de esta petición, el servicio falla (503): la red se fue a
  /// mitad de algo.
  int? failAfter;

  /// Los permisos ya emitidos dejan de valer; renovando se obtiene otro.
  void revokeTokens() {
    _tokens.clear();
    _generation++;
  }

  var _generation = 0;

  /// Lo cobrado en total y cuántas peticiones llegaron a Firestore.
  int reads = 0, writes = 0, requests = 0;

  /// Todo lo pedido, para comprobar qué sale del aparato.
  final log = <String>[];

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
      if (failAfter != null && requests > failAfter!) {
        throw _Refused(503, 'UNAVAILABLE');
      }
      if (exhausted) {
        throw _Refused(429, 'RESOURCE_EXHAUSTED', 'Quota exceeded.');
      }
      final auth = headers.entries
          .firstWhere((e) => e.key.toLowerCase() == 'authorization',
              orElse: () => const MapEntry('', ''))
          .value;
      final uid = _tokens[auth.replaceFirst('Bearer ', '')];
      if (auth.isNotEmpty && (uid == null || rejectAll)) {
        throw _Refused(401, 'UNAUTHENTICATED');
      }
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
    if (refreshFails != null) {
      throw _Refused(refreshFails!, 'INVALID_ARGUMENT', 'API key not valid.');
    }
    final uid = _refresh[form['refresh_token']];
    if (uid == null) {
      throw _Refused(400, 'INVALID_ARGUMENT', 'INVALID_REFRESH_TOKEN');
    }
    final token = _generation == 0 ? 't-$uid' : 't$_generation-$uid';
    _tokens[token] = uid;
    return {
      'id_token': token,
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
      _only(d, {'blob', 'at', 'inv', 'v', 'p'}) &&
      (_str(d['p'])?.length ?? 0) >= 16 &&
      _str(d['p'])!.length <= 64 &&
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
    final seg = path.split('/');
    String head(String g, String u) => 'groups/$g/members/$u';
    String person(String g, String p) => 'groups/$g/persons/$p';
    bool isMember(String g) => r.exists(head(g, me));
    String? ownerOf(String g) => _str(r.get('groups/$g')?['owner']);
    String? myPerson(String g) => _str(r.get(head(g, me))?['p']);
    bool entering(String g) =>
        !r.exists(head(g, me)) && r.existsAfter(head(g, me));
    bool countMoves(String g, int devices, int persons) {
      final a = r.getAfter('groups/$g'), b = r.get('groups/$g');
      if (a == null || b == null) return false;
      return _int(a['n']) == _int(b['n'])! + devices &&
          _int(a['pn']) == _int(b['pn'])! + persons &&
          _int(a['gen']) == _int(b['gen'])! + 1;
    }

    bool leavingNow(String g) {
      final a = r.getAfter('groups/$g'), b = r.get('groups/$g');
      if (a == null || b == null) return false;
      final out = _str(a['out']);
      return _int(a['gen']) == _int(b['gen'])! + 1 &&
          out != null &&
          r.exists(head(g, out)) &&
          !r.existsAfter(head(g, out));
    }

    String? leavingPerson(String g) => _str(
        r.get(head(g, _str(r.getAfter('groups/$g')?['out']) ?? ''))?['p']);

    bool personShrinks(String g, String p) {
      final b = r.get(person(g, p));
      if (b == null) return false;
      final n = _int(b['n'])!;
      if (n > 1) {
        return _int(r.getAfter(person(g, p))?['n']) == n - 1 &&
            countMoves(g, -1, 0);
      }
      return !r.existsAfter(person(g, p)) && countMoves(g, -1, -1);
    }

    bool validPerson(_Fields d) =>
        _only(d, {'n', 'h', 'i', 'proof'}) &&
        _int(d['n']) != null &&
        _str(d['h'])?.length == 64 &&
        _int(d['i']) != null;

    Set<String> changed(_Fields a, _Fields b) => {
          for (final k in {...a.keys, ...b.keys})
            if (!k.startsWith('__') && jsonEncode(a[k]) != jsonEncode(b[k])) k,
        };

    if (seg.length == 2 && seg[0] == 'owners') {
      final u = seg[1];
      switch (op) {
        case 'get':
          return u == me;
        case 'create':
          final g = _str(after!['g']);
          return _only(after, {'g'}) &&
              g != null &&
              _str(r.getAfter('groups/$g')?['owner']) == u &&
              (u == me || ownerOf(g) == me);
        case 'delete':
          if (before == null) return false;
          final g = _str(before['g']);
          final next = r.getAfter('groups/$g');
          return (u == me && (next == null || _str(next['owner']) != me)) ||
              (u != me && next != null && _str(next['owner']) == me);
      }
      return false;
    }

    if (seg.length == 2 && seg[0] == 'invites') {
      switch (op) {
        case 'get':
          return true;
        case 'create':
          final d = after!;
          final exp = _micros(d['exp']);
          final g = _str(d['g']);
          if (!(_only(d, {'g', 'k', 'exp', 'by', 'p'}) &&
              _str(d['by']) == me &&
              g != null &&
              (_bytesLength(d['k']) ?? 1 << 30) <= 160 &&
              exp > r.now)) {
            return false;
          }
          return d.containsKey('p')
              ? _str(d['p']) != null &&
                  _str(d['p']) == myPerson(g) &&
                  exp <= r.now + 10 * 60 * 1000000
              : ownerOf(g) == me && exp <= r.now + 7 * 24 * 3600 * 1000000;
        case 'delete':
          if (before == null) return false;
          if (_str(before['by']) == me) return true;
          final g = _str(before['g'])!;
          if (!before.containsKey('p')) return ownerOf(g) == me;
          return before.containsKey('p') &&
              entering(g) &&
              _str(r.getAfter(head(g, me))?['inv']) == seg[1];
      }
      return false;
    }

    if (seg.length == 2 && seg[0] == 'groups') {
      final g = seg[1];
      switch (op) {
        case 'get':
          return true;
        case 'create':
          final d = after!;
          return _only(d, {'owner', 'meta', 'n', 'pn', 'gen', 'created'}) &&
              _str(d['owner']) == me &&
              _int(d['n']) == 1 &&
              _int(d['pn']) == 1 &&
              _int(d['gen']) == 1 &&
              (_bytesLength(d['meta']) ?? 1 << 30) <= 2048 &&
              _micros(d['created']) == r.now &&
              _str(r.getAfter('owners/$me')?['g']) == g &&
              entering(g);
        case 'update':
          final a = after!, b = before!;
          if (_int(a['gen']) != (_int(b['gen']) ?? 0) + 1) return false;
          final keys = changed(a, b);
          if (keys.every({'n', 'pn', 'gen', 'out'}.contains)) {
            final n = _int(a['n']), pn = _int(a['pn']);
            final n0 = _int(b['n']), pn0 = _int(b['pn']);
            if (n == null || pn == null || n0 == null || pn0 == null) {
              return false;
            }
            if (n > 16 || pn > 8 || pn < 1 || n < pn) return false;
            if (keys.every({'n', 'pn', 'gen'}.contains) &&
                n == n0 + 1 &&
                pn >= pn0 &&
                pn <= pn0 + 1 &&
                entering(g)) {
              return true;
            }
            final out = _str(a['out']);
            return n == n0 - 1 &&
                pn <= pn0 &&
                pn >= pn0 - 1 &&
                out != null &&
                out.length <= 128 &&
                r.exists(head(g, out)) &&
                !r.existsAfter(head(g, out));
          }
          if (keys.every({'owner', 'gen', 'since'}.contains) &&
              _micros(a['since']) == r.now) {
            final next = _str(a['owner']), old = _str(b['owner']);
            if (next == null ||
                !r.exists(head(g, next)) ||
                _str(r.getAfter('owners/$next')?['g']) != g) {
              return false;
            }
            if (old == me && next != me && !r.existsAfter('owners/$me')) {
              return true;
            }
            if (next != me) return false;
            const life = 45 * 24 * 3600 * 1000000;
            final theirs = r.get(head(g, old ?? ''));
            return theirs == null ||
                (_micros(theirs['at']) < r.now - life &&
                    (!b.containsKey('since') ||
                        _micros(b['since']) < r.now - life));
          }
          if (keys.every({'meta', 'gen', 'mt'}.contains)) {
            return _str(b['owner']) == me &&
                (_bytesLength(a['meta']) ?? 1 << 30) <= 2048 &&
                _micros(a['mt']) == r.now &&
                (!b.containsKey('mt') ||
                    r.now >= _micros(b['mt']) + _writeGap);
          }
          return false;
        case 'delete':
          return before != null &&
              _str(before['owner']) == me &&
              _int(before['n']) == 1 &&
              r.exists(head(g, me)) &&
              !r.existsAfter(head(g, me));
      }
      return false;
    }

    if (seg.length == 4 && seg[0] == 'groups' && seg[2] == 'persons') {
      final g = seg[1], p = seg[3];
      switch (op) {
        case 'get':
          return true;
        case 'create':
          return validPerson(after!) &&
              _int(after['n']) == 1 &&
              !after.containsKey('proof') &&
              entering(g) &&
              _str(r.getAfter(head(g, me))?['p']) == p;
        case 'update':
          final a = after!, b = before!;
          if (!validPerson(a)) return false;
          final n = _int(a['n'])!, n0 = _int(b['n'])!;
          final keys = changed(a, b);
          final onlyN = keys.every({'n'}.contains);
          bool mine() =>
              entering(g) && _str(r.getAfter(head(g, me))?['p']) == p;
          if (onlyN && n == n0 + 1 && n <= 4 && mine()) {
            final inv = _str(r.getAfter(head(g, me))?['inv']);
            if (_str(r.get('invites/$inv')?['p']) == p) return true;
          }
          if (n == n0 + 1 &&
              n <= 4 &&
              _int(a['i']) == _int(b['i'])! + 1 &&
              _str(a['proof']) != null &&
              sha256.convert(utf8.encode(_str(a['proof'])!)).toString() ==
                  _str(b['h']) &&
              mine()) {
            return true;
          }
          return onlyN &&
              n == n0 - 1 &&
              n >= 1 &&
              leavingNow(g) &&
              leavingPerson(g) == p;
        case 'delete':
          if (before == null) return false;
          return (_int(before['n'])! <= 1 &&
                  leavingNow(g) &&
                  leavingPerson(g) == p) ||
              !r.exists('groups/$g') ||
              !r.existsAfter('groups/$g');
      }
      return false;
    }

    if (seg.length == 4 && seg[0] == 'groups' && seg[2] == 'members') {
      final g = seg[1], d = seg[3];
      final isPart = RegExp(r'^.*[.][plk]$').hasMatch(d);
      final isMyPart = d == '$me.p' || d == '$me.l' || d == '$me.k';
      switch (op) {
        case 'get':
        case 'list':
          return isMember(g);
        case 'create':
          if (d == me) {
            if (!_validHead(after!, r.now)) return false;
            final p = _str(after['p'])!;
            if (!r.exists('groups/$g') &&
                _str(r.getAfter('groups/$g')?['owner']) == me &&
                _int(r.getAfter(person(g, p))?['n']) == 1) {
              return true;
            }
            final invite = r.get('invites/${_str(after['inv'])}');
            if (invite == null ||
                _str(invite['g']) != g ||
                _micros(invite['exp']) <= r.now ||
                !r.exists(head(g, _str(invite['by']) ?? '')) ||
                r.exists('groups/$g/banned/$me')) {
              return false;
            }
            final seat = r.get(person(g, p)), next = r.getAfter(person(g, p));
            if (invite.containsKey('p')) {
              return _str(invite['p']) == p &&
                  !r.existsAfter('invites/${_str(after['inv'])}') &&
                  seat != null &&
                  _int(next?['n']) == _int(seat['n'])! + 1 &&
                  countMoves(g, 1, 0);
            }
            if (_str(invite['by']) != ownerOf(g)) return false;
            if (seat == null) {
              return _int(next?['n']) == 1 && countMoves(g, 1, 1);
            }
            return _int(next?['i']) == _int(seat['i'])! + 1 &&
                countMoves(g, 1, 0);
          }
          return isMyPart && isMember(g) && _validPart(after!, r.now);
        case 'update':
          if (d == me) {
            return _validHead(after!, r.now) &&
                _str(after['inv']) == _str(before!['inv']) &&
                _str(after['p']) == _str(before['p']) &&
                _notTooSoon(before, r.now);
          }
          return isMyPart &&
              isMember(g) &&
              _validPart(after!, r.now) &&
              _notTooSoon(before!, r.now);
        case 'delete':
          if (isMyPart &&
              (!r.existsAfter(head(g, me)) ||
                  (before != null && _notTooSoon(before, r.now)))) {
            return true;
          }
          if (!r.exists('groups/$g') && (d == me || r.exists(head(g, me)))) {
            return true;
          }
          if (d == me && !r.existsAfter('groups/$g')) return true;
          if (isPart) {
            if (isMyPart) return false;
            if (ownerOf(g) == me) return true;
            return isMember(g) && !r.existsAfter(head(g, d.split('.').first));
          }
          if (before == null) return false;
          final p = _str(before['p']);
          return _str(r.getAfter('groups/$g')?['out']) == d &&
              (d == me || ownerOf(g) == me || myPerson(g) == p) &&
              p != null &&
              personShrinks(g, p);
      }
      return false;
    }

    if (seg.length == 4 && seg[0] == 'groups' && seg[2] == 'watch') {
      final g = seg[1], u = seg[3];
      bool valid(_Fields d) =>
          _only(d, {'blob', 'at', 'v'}) &&
          (_bytesLength(d['blob']) ?? 1 << 30) <= 2048 &&
          _micros(d['at']) == r.now &&
          _int(d['v']) != null;
      switch (op) {
        case 'get':
        case 'list':
          return isMember(g);
        case 'create':
          return u == me && isMember(g) && valid(after!);
        case 'update':
          return u == me &&
              isMember(g) &&
              valid(after!) &&
              r.now >= _micros(before!['at']) + 5 * 1000000;
        case 'delete':
          return (u == me &&
                  (before == null ||
                      !r.existsAfter(head(g, me)) ||
                      r.now >= _micros(before['at']) + 5 * 1000000)) ||
              !r.exists('groups/$g') ||
              (isMember(g) && !r.existsAfter(head(g, u)));
      }
      return false;
    }

    if (seg.length == 4 && seg[0] == 'groups' && seg[2] == 'banned') {
      if (op == 'get' && seg[3] == me) return true;
      if (ownerOf(seg[1]) != me) return false;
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
              !RegExp(r'[.][plk]$').hasMatch(path))
            path.split('/').last,
      };

  Iterable<String> get groupIds => [
        for (final path in docs.keys)
          if (path.split('/') case ['groups', final g]) g,
      ];
}
