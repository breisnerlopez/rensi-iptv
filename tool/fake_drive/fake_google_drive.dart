// Google Drive y su OAuth, simulados. Lo usan los tests (importándolo) y la app
// QA (`dart tool/fake_drive/serve.dart`, con `qa_base_drive` y
// `qa_base_google_oauth` apuntando a él). Solo dart:*, sin dependencias.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

class FakeFile {
  FakeFile({
    required this.id,
    required this.name,
    this.mimeType = 'application/octet-stream',
    this.parents = const ['root'],
    this.bytes = const [],
    this.path,
    this.properties = const {},
    DateTime? modified,
    this.shortcutTarget,
    this.shortcutMime,
    this.appCreated = false,
    this.md5,
  }) : modified = modified ?? DateTime.utc(2026, 1, 1);

  final String id;
  final String name;
  final String mimeType;
  final List<String> parents;
  final List<int> bytes;

  /// Archivo real de disco en lugar de [bytes] (clips grandes).
  final String? path;
  final Map<String, String> properties;
  final DateTime modified;
  final String? shortcutTarget;
  final String? shortcutMime;

  /// Creado por Rensi: visible con `drive.file`.
  final bool appCreated;
  final String? md5;

  int get size => path == null ? bytes.length : File(path!).lengthSync();

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'mimeType': mimeType,
        'parents': parents,
        'modifiedTime': modified.toUtc().toIso8601String(),
        if (mimeType != folderMime) 'size': '$size',
        'properties': properties,
        if (md5 != null) 'md5Checksum': md5,
        if (shortcutTarget != null)
          'shortcutDetails': {
            'targetId': shortcutTarget,
            'targetMimeType': shortcutMime,
          },
      };
}

const folderMime = 'application/vnd.google-apps.folder';
const _file = 'https://www.googleapis.com/auth/drive.file';
const _readonly = 'https://www.googleapis.com/auth/drive.readonly';

/// Con [status] 0 el servidor cierra la conexión sin responder.
class FakeResponse {
  FakeResponse(this.status, this.body, {this.headers = const {}});
  FakeResponse.json(this.status, Object body, {this.headers = const {}})
      : body = utf8.encode(jsonEncode(body));
  final int status;
  final List<int> body;
  final Map<String, String> headers;
}

class FakeGoogleDrive {
  /// Dirección pública del simulado (para la sesión de subida).
  String base = 'http://fake';

  final files = <String, FakeFile>{};
  final sharedDrives = <String, String>{};
  String apiKey = 'qa';

  /// Compartidos con «cualquiera que tenga el enlace».
  final byLink = <String>{};

  /// Elegidos en el selector de Google: visibles con `drive.file`. Elegir una
  /// carpeta no enseña su contenido, que es el caso peor.
  final picked = <String>{};

  /// Lo que se marca en el selector al aceptar por HTTP (ver `/fake/pick`).
  List<String> nextPicks = const [];

  /// Identificadores compartidos por otras personas.
  final sharedWithMe = <String>{};
  String account = 'persona@example.org';
  Duration accessLifetime = const Duration(hours: 1);
  DateTime Function() now = DateTime.now;

  // Estado de OAuth.
  var _seq = 0;
  final _access = <String, ({Set<String> scopes, DateTime expires})>{};
  final _refresh = <String, Set<String>>{};
  final _devices = <String, String>{}; // device_code -> pending|ok|denied
  final _codes = <String, ({Set<String> scopes, String challenge, String redirect})>{};
  final _uploads = <String, Map<String, dynamic>>{};
  final _received = <String, List<int>>{};
  final _finished = <String, FakeResponse>{};

  /// Corta la subida tras tantos bytes (una entrada por envío): lo anterior se
  /// queda en la sesión y quien sube no recibe respuesta.
  final uploadCuts = <int>[];

  void Function()? onUploadCut;

  /// Caducan las sesiones de subida abiertas.
  void expireUploads() {
    _uploads.clear();
    _received.clear();
  }

  /// Lo que se ha pedido, para comprobarlo en los tests.
  final log = <String>[];
  int refreshes = 0;

  /// Respuestas de error a inyectar, por orden: (parte de la ruta, respuesta).
  final failures = <(String, FakeResponse)>[];

  /// Corta el envío de un archivo tras tantos bytes (una vez por entrada).
  final cutAfter = <int>[];

  /// Aprueba sola el código de dispositivo tras tantos sondeos.
  int? autoApproveAfter;
  int _polls = 0;

  static FakeResponse apiError(int status, String reason) =>
      FakeResponse.json(status, {
        'error': {
          'code': status,
          'errors': [
            {'reason': reason}
          ],
        }
      });

  void add(FakeFile f) => files[f.id] = f;
  void addFolder(String id, String name, {String parent = 'root'}) => add(
      FakeFile(id: id, name: name, mimeType: folderMime, parents: [parent]));

  void approveDevices() => _devices.updateAll((_, __) => 'ok');

  /// El código de dispositivo caduca sin que nadie lo acepte.
  void expireDevices() => _devices.updateAll((_, __) => 'expired');

  /// Los próximos sondeos reciben `slow_down`: se está preguntando muy deprisa.
  int slowDowns = 0;

  /// Sondeos del código de dispositivo recibidos, con su hora.
  final devicePolls = <DateTime>[];

  /// El último código de usuario emitido.
  String lastUserCode = '';

  /// La persona acepta sin marcar la casilla de Drive.
  bool deviceWithoutDrive = false;

  /// Lo que hace la página `vincular/` con el selector de Google (cliente web
  /// del MISMO proyecto): lo marcado queda concedido a la app, y por tanto lo
  /// ve también el permiso `drive.file` de la TV. Una carpeta se concede sin
  /// su contenido. Devuelve lo que el selector entrega a la página.
  List<Map<String, dynamic>> webPick(Iterable<String> ids) {
    final out = <Map<String, dynamic>>[];
    for (final id in ids) {
      final f = files[id];
      if (f == null) continue;
      picked.add(id);
      out.add({
        'id': f.id,
        'name': f.name,
        'mimeType': f.mimeType,
        'type': f.mimeType == folderMime ? 'folder' : 'video',
      });
    }
    return out;
  }
  void denyDevices() => _devices.updateAll((_, __) => 'denied');
  void expireAccess() => _access.clear();
  void revokeAll() {
    _access.clear();
    _refresh.clear();
  }

  /// Lo que haría la persona al aceptar en el navegador: devuelve la dirección
  /// a la que Google la manda.
  Uri consent(
    Uri url, {
    bool grantRead = true,
    Iterable<String> picks = const [],
  }) {
    final q = url.queryParameters;
    final code = '4/code${++_seq}';
    final scopes = q['scope']!.split(' ').toSet();
    if (!grantRead) scopes.clear();
    final onePick = q['trigger_onepick'] == 'true';
    if (onePick) {
      // Google no lo admite con ningún otro alcance.
      if (q['scope'] != _file) throw StateError('invalid_scope');
      picked.addAll(picks);
    }
    _codes[code] = (
      scopes: scopes,
      challenge: q['code_challenge']!,
      redirect: q['redirect_uri']!,
    );
    return Uri.parse(q['redirect_uri']!)
        .replace(queryParameters: {
      'state': q['state'],
      'code': code,
      if (onePick) 'picked_file_ids': picks.join(','),
    });
  }

  Map<String, dynamic> _issue(Set<String> scopes, {bool refresh = true}) {
    final access = 'at-${++_seq}';
    _access[access] = (scopes: scopes, expires: now().add(accessLifetime));
    final out = <String, dynamic>{
      'access_token': access,
      'expires_in': accessLifetime.inSeconds,
      'scope': scopes.join(' '),
      'token_type': 'Bearer',
    };
    if (refresh) {
      final r = 'rt-${++_seq}';
      _refresh[r] = scopes;
      out['refresh_token'] = r;
    }
    return out;
  }

  /// Emite un permiso sin pasar por la pantalla.
  Map<String, dynamic> grant({bool read = false}) =>
      _issue({_file, if (read) _readonly});

  FakeResponse handle(
    String method,
    Uri uri,
    Map<String, String> headers,
    List<int> body, {
    bool Function(String verifier, String challenge)? checkPkce,
  }) {
    final path = uri.path;
    log.add('$method $path');
    for (final f in failures) {
      if (path.contains(f.$1)) {
        failures.remove(f);
        return f.$2;
      }
    }
    if (path == '/device/code' || path == '/token' || path == '/revoke') {
      return _oauth(path, Uri.splitQueryString(utf8.decode(body)), checkPkce);
    }
    if (path == '/o/oauth2/v2/auth') {
      final to = consent(uri, picks: nextPicks);
      return FakeResponse(302, const [], headers: {'location': '$to'});
    }
    // Una sesión de subida ya está autorizada por su propia dirección.
    if (path.startsWith('/upload-session/')) {
      return _uploadContent(path.split('/').last, headers, body);
    }
    // Con clave de API solo se ve lo compartido por enlace.
    if (!headers.containsKey('authorization') &&
        uri.queryParameters['key'] == apiKey) {
      return _api(method, uri, headers, body, const {});
    }
    final token = (headers['authorization'] ?? '').replaceFirst('Bearer ', '');
    final access = _access[token];
    if (access == null || !now().isBefore(access.expires)) {
      return apiError(401, 'authError');
    }
    return _api(method, uri, headers, body, access.scopes);
  }

  /// Protocolo reanudable: `bytes */N` pregunta, `bytes a-b/N` continúa.
  FakeResponse _uploadContent(
      String id, Map<String, String> headers, List<int> body) {
    final done = _finished[id];
    if (done != null) return done;
    final meta = _uploads[id];
    if (meta == null) return apiError(404, 'notFound');
    final got = _received[id] ??= [];
    final range = headers['content-range'];
    FakeResponse incomplete() => FakeResponse(308, const [], headers: {
          if (got.isNotEmpty) 'range': 'bytes=0-${got.length - 1}',
        });
    if (range != null && range.startsWith('bytes */')) return incomplete();
    final m = RegExp(r'bytes (\d+)-(\d+)/(\d+)').firstMatch(range ?? '');
    final from = m == null ? 0 : int.parse(m.group(1)!);
    final total = m == null ? body.length : int.parse(m.group(3)!);
    // Repetir desde el principio lo ya recibido no es lo que pide Google.
    if (from != got.length) return apiError(400, 'badRequest');
    final cut = uploadCuts.isEmpty ? null : uploadCuts.removeAt(0);
    got.addAll(cut == null ? body : body.take(cut));
    if (cut != null) onUploadCut?.call();
    if (got.length < total) {
      return cut == null ? incomplete() : FakeResponse(0, const []);
    }
    _uploads.remove(id);
    final out = _finished[id] = _store(meta, _received.remove(id)!);
    return cut == null ? out : FakeResponse(0, const []);
  }

  FakeResponse _store(Map<String, dynamic> meta, List<int> body) {
    final replaced = files[meta['__replace']];
    if (replaced != null) {
      final f = FakeFile(
        id: replaced.id,
        name: replaced.name,
        mimeType: replaced.mimeType,
        parents: replaced.parents,
        properties: replaced.properties,
        bytes: body,
        modified: now().add(Duration(milliseconds: ++_seq)),
        appCreated: true,
      );
      files[f.id] = f;
      return FakeResponse.json(200, f.toJson());
    }
    return FakeResponse.json(200, _create(meta, body).toJson());
  }

  FakeResponse _oauth(
    String path,
    Map<String, String> form,
    bool Function(String, String)? checkPkce,
  ) {
    FakeResponse error(int status, String e) =>
        FakeResponse.json(status, {'error': e});
    if (path == '/device/code') {
      if (form['scope'] != _file) return error(400, 'invalid_scope');
      final code = 'dev${++_seq}';
      _devices[code] = 'pending';
      _polls = 0;
      return FakeResponse.json(200, {
        'device_code': code,
        'user_code': lastUserCode = 'ABCD-EFG$_seq',
        'expires_in': 1800,
        'interval': 1,
        'verification_url': 'https://www.google.com/device',
      });
    }
    if (path == '/revoke') {
      if (!_refresh.containsKey(form['token'])) {
        return error(400, 'invalid_token');
      }
      // Google retira el acceso del proyecto entero: dejan de valer todos los
      // permisos de todos los aparatos, no solo el que se manda.
      revokeAll();
      return FakeResponse.json(200, {});
    }
    switch (form['grant_type']) {
      case 'refresh_token':
        refreshes++;
        final scopes = _refresh[form['refresh_token']];
        if (scopes == null) return error(400, 'invalid_grant');
        return FakeResponse.json(200, _issue(scopes, refresh: false));
      case 'authorization_code':
        final c = _codes.remove(form['code']);
        if (c == null || c.redirect != form['redirect_uri']) {
          return error(400, 'invalid_grant');
        }
        if (checkPkce != null &&
            !checkPkce(form['code_verifier'] ?? '', c.challenge)) {
          return error(400, 'invalid_grant');
        }
        return FakeResponse.json(200, _issue(c.scopes));
      default:
        if ((form['client_secret'] ?? '').isEmpty) {
          return error(400, 'invalid_request');
        }
        devicePolls.add(now());
        if (slowDowns > 0) {
          slowDowns--;
          return error(403, 'slow_down');
        }
        final auto = autoApproveAfter;
        if (auto != null && ++_polls >= auto) approveDevices();
        switch (_devices[form['device_code']]) {
          case 'ok':
            _devices.remove(form['device_code']);
            return FakeResponse.json(
                200, _issue(deviceWithoutDrive ? <String>{} : {_file}));
          case 'expired':
            return error(400, 'expired_token');
          case 'pending':
            return error(428, 'authorization_pending');
          case 'denied':
            return error(403, 'access_denied');
          default:
            return error(400, 'invalid_grant');
        }
    }
  }

  FakeFile _create(Map<String, dynamic> meta, List<int> bytes) {
    final f = FakeFile(
      id: 'new${++_seq}',
      name: meta['name'] as String,
      mimeType: meta['mimeType'] as String,
      parents: (meta['parents'] as List?)?.cast<String>() ?? const ['root'],
      properties:
          (meta['properties'] as Map?)?.cast<String, String>() ?? const {},
      bytes: bytes,
      modified: DateTime.tryParse('${meta['modifiedTime']}') ??
          now().add(Duration(milliseconds: _seq)),
      appCreated: true,
    );
    add(f);
    return f;
  }

  FakeResponse _api(String method, Uri uri, Map<String, String> headers,
      List<int> body, Set<String> scopes) {
    final path = uri.path, q = uri.queryParameters;
    bool visible(FakeFile f) => scopes.isEmpty
        ? byLink.contains(f.id) || f.parents.any(byLink.contains)
        : scopes.contains(_readonly) ||
            f.appCreated ||
            (scopes.contains(_file) && picked.contains(f.id));
    if (path == '/drive/v3/about') {
      return FakeResponse.json(200, {
        'user': {'emailAddress': account},
        'storageQuota': {'limit': '1000', 'usage': '10'},
      });
    }
    if (path == '/drive/v3/drives') {
      return FakeResponse.json(200, {
        'drives': [
          for (final e in sharedDrives.entries) {'id': e.key, 'name': e.value}
        ],
      });
    }
    if (path == '/upload/drive/v3/files') {
      final id = 'up${++_seq}';
      _uploads[id] = jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
      return FakeResponse(200, const [],
          headers: {'location': '$base/upload-session/$id'});
    }
    if (path.startsWith('/upload/drive/v3/files/') && method == 'PATCH') {
      final target = path.split('/').last;
      if (!files.containsKey(target)) return apiError(404, 'notFound');
      final id = 'up${++_seq}';
      _uploads[id] = {'__replace': target};
      return FakeResponse(200, const [],
          headers: {'location': '$base/upload-session/$id'});
    }
    if (path == '/drive/v3/files' && method == 'POST') {
      final meta = jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
      return FakeResponse.json(200, _create(meta, const []).toJson());
    }
    if (path == '/drive/v3/files') {
      final query = q['q'] ?? '';
      final parents = RegExp("'((?:[^'\\\\]|\\\\.)*)' in parents")
          .allMatches(query)
          .map((m) => m.group(1))
          .toSet();
      // Una sola carpeta que no existe, o que no se ve, tumba la consulta.
      if (parents.any((id) =>
          id != 'root' &&
          !sharedDrives.containsKey(id) &&
          !(files[id] != null && visible(files[id]!)))) {
        return apiError(404, 'notFound');
      }
      final prop = RegExp("key='([^']*)' and value='([^']*)'").firstMatch(query);
      final found = files.values.where((f) {
        if (!visible(f)) return false;
        if (query.startsWith('sharedWithMe') && !sharedWithMe.contains(f.id)) {
          return false;
        }
        if (parents.isNotEmpty && !f.parents.any(parents.contains)) {
          return false;
        }
        return prop == null || f.properties[prop.group(1)] == prop.group(2);
      }).toList();
      if ((q['orderBy'] ?? '').startsWith('folder')) {
        found.sort((a, b) {
          final fa = a.mimeType == folderMime ? 0 : 1;
          final fb = b.mimeType == folderMime ? 0 : 1;
          return fa != fb ? fa - fb : a.name.compareTo(b.name);
        });
      }
      final start = int.tryParse(q['pageToken'] ?? '') ?? 0;
      final end = start + (pageLimit ?? int.parse(q['pageSize'] ?? '100'));
      return FakeResponse.json(200, {
        'files': [
          for (final f in found.skip(start).take(end - start)) f.toJson()
        ],
        if (end < found.length) 'nextPageToken': '$end',
      });
    }
    final id = Uri.decodeComponent(path.split('/').last);
    final f = files[id];
    if (f == null || !visible(f)) return apiError(404, 'notFound');
    if (method == 'DELETE') {
      files.remove(id);
      return FakeResponse(204, const []);
    }
    if (q['alt'] != 'media') return FakeResponse.json(200, f.toJson());
    return media(f, headers['range']);
  }

  /// Fuerza páginas pequeñas para probar la paginación.
  int? pageLimit;

  FakeResponse media(FakeFile f, String? range) {
    final m = range == null
        ? null
        : RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range);
    if (m == null) return FakeResponse(200, f.bytes);
    final start = int.parse(m.group(1)!);
    if (start >= f.size) return FakeResponse(416, const []);
    var end = m.group(2)!.isEmpty ? f.size - 1 : int.parse(m.group(2)!);
    if (end >= f.size) end = f.size - 1;
    return FakeResponse(
      206,
      f.path == null ? f.bytes.sublist(start, end + 1) : const [],
      headers: {'content-range': 'bytes $start-$end/${f.size}'},
    );
  }

  // ── Servidor real ────────────────────────────────────────────────────────

  Future<HttpServer> serve({int port = 0, InternetAddress? address}) async {
    final server =
        await HttpServer.bind(address ?? InternetAddress.loopbackIPv4, port);
    base = 'http://${server.address.address}:${server.port}';
    server.listen((r) => unawaited(_serve(r).catchError((_) {})));
    return server;
  }

  Future<void> _serve(HttpRequest r) async {
    final body = await r.fold<List<int>>([], (a, b) => a..addAll(b));
    final headers = <String, String>{};
    r.headers.forEach((k, v) => headers[k] = v.join(','));
    if (r.uri.path == '/fake/approve') approveDevices();
    if (r.uri.path == '/fake/expire') expireAccess();
    if (r.uri.path == '/fake/deny') denyDevices();
    if (r.uri.path == '/fake/expire-device') expireDevices();
    if (r.uri.path == '/fake/web-pick') {
      // `/fake/web-pick?name=a.mkv`: lo marcado en la página del selector.
      final names = r.uri.queryParametersAll['name'] ?? const [];
      r.response.write(jsonEncode(webPick([
        for (final f in files.values)
          if (names.contains(f.name)) f.id,
      ])));
    }
    if (r.uri.path == '/fake/pick') {
      // `/fake/pick?name=a.mkv&name=Carpeta`: lo que «marcará» la persona en el
      // selector de Google la próxima vez que acepte.
      final names = r.uri.queryParametersAll['name'] ?? const [];
      nextPicks = [
        for (final f in files.values)
          if (names.contains(f.name)) f.id,
      ];
      r.response.write(nextPicks.join(','));
    }
    if (r.uri.path.startsWith('/fake/')) return r.response.close();
    final out = handle(r.method, r.uri, headers, body);
    if (out.status == 0) {
      (await r.response.detachSocket(writeHeaders: false)).destroy();
      return;
    }
    r.response.statusCode = out.status;
    r.response.headers.date = now();
    out.headers.forEach(r.response.headers.set);
    final f = files[r.uri.pathSegments.last];
    if (f?.path != null && out.status < 300 &&
        r.uri.queryParameters['alt'] == 'media') {
      final range = out.headers['content-range'];
      final m = RegExp(r'(\d+)-(\d+)/').firstMatch(range ?? '');
      final start = m == null ? 0 : int.parse(m.group(1)!);
      final end = m == null ? f!.size - 1 : int.parse(m.group(2)!);
      r.response.contentLength = end - start + 1;
      await r.response.addStream(File(f!.path!).openRead(start, end + 1));
      return r.response.close();
    }
    if (r.uri.queryParameters['alt'] == 'media' && cutAfter.isNotEmpty) {
      final cut = cutAfter.removeAt(0);
      if (cut < out.body.length) {
        final socket = await _headersOnly(r.response, out);
        socket.add(out.body.sublist(0, cut));
        await socket.flush();
        socket.destroy();
        return;
      }
    }
    r.response.contentLength = out.body.length;
    r.response.add(out.body);
    await r.response.close();
  }

  Future<Socket> _headersOnly(HttpResponse r, FakeResponse out) async {
    r.contentLength = out.body.length;
    return r.detachSocket();
  }
}
