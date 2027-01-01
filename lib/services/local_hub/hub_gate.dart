// Puerta HTTP del servicio de control: por aquí entran los navegadores (la
// página del QR) y las páginas de un solo uso. Sin cifrar, así que con menos
// permisos: quien entra por aquí tiene papel `web` o `guest`, nunca `device`,
// y por aquí no hay huellas de dirección ni nada del proveedor.
//
//   POST /api/v1/pair   {s | code, name}  → cookie de sesión
//   POST /api/v1/leave                    → olvida este navegador
//   GET  /api/v1/ws     (cookie)          → {i, m, a} ⇄ {i, ok, e?, r?} · {ev, d}
//   GET|POST /o/<ruta>                    → página de un solo uso
//
// No abre puertos: recibe las peticiones de un LanListener (ya filtradas a la
// red local y con `Host` local). Contrato: docs/dev/servicio-de-control.md
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../commands/app_commands.dart';
import 'hub_sessions.dart';

String _random(int bytes) {
  final r = Random.secure();
  return base64Url
      .encode([for (var i = 0; i < bytes; i++) r.nextInt(256)]).replaceAll('=', '');
}

/// Comparación que tarda lo mismo acierte o no.
bool _same(String a, String b) {
  final x = utf8.encode(a), y = utf8.encode(b);
  var diff = x.length ^ y.length;
  for (var i = 0; i < x.length && i < y.length; i++) {
    diff |= x[i] ^ y[i];
  }
  return diff == 0;
}

/// Una línea, sin caracteres de control, con tope.
String _cleanName(Object? raw, [int max = 24]) {
  if (raw is! String) return '';
  final one = raw
      .replaceAll(RegExp(r'[\u0000-\u001f\u007f-\u009f\u202a-\u202e\u2066-\u2069]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final runes = one.runes.toList();
  return runes.length <= max ? one : String.fromCharCodes(runes.take(max)).trim();
}

/// Invitación en pantalla: el QR lleva [secret]; quien no puede escanear
/// escribe [code]. Vale una vez y poco tiempo.
class HubInvite {
  HubInvite._(this.secret, this.code, this.expires, this.role);
  final String secret;
  final String code;
  final DateTime expires;
  final CommandRole role;
  int _failures = 0;

  /// Lo que codifica el QR. El secreto va tras `#`: el navegador no lo manda
  /// al pedir la página ni queda en historiales de servidor.
  Uri uri(Uri base) => base.replace(path: '/', fragment: 's=$secret');
}

class OneTimePage {
  const OneTimePage(
      {required this.html, this.fields = const {}, this.maxBytes = 4096});

  /// Página completa; no puede cargar nada de fuera.
  final String html;

  /// Campo → largo máximo. Lo no declarado se descarta.
  final Map<String, int> fields;
  final int maxBytes;
}

class OneTimeReply {
  /// Hecho: la página se retira.
  const OneTimeReply.done([this.html = '']) : code = null;

  /// No vale: cuenta como intento fallido y la página sigue en su dirección.
  /// Con [html], el navegador ve esa página (el formulario otra vez, con el
  /// aviso) en vez de un JSON; las páginas no llevan scripts.
  const OneTimeReply.retry(String this.code, [this.html = '']);
  final String? code;
  final String html;
}

class OneTimeSession {
  OneTimeSession._(this.address, this.expires, this._page, this._onSubmit,
      this._tries, this._remove);
  final Uri address;
  final DateTime expires;
  final OneTimePage _page;
  final Future<OneTimeReply> Function(Map<String, String> fields) _onSubmit;
  int _tries;
  final void Function() _remove;
  final _closed = Completer<void>();
  bool _busy = false;

  /// Usada, caducada, agotada o cerrada.
  Future<void> get closed => _closed.future;

  Future<void> close() async {
    _remove();
    if (!_closed.isCompleted) _closed.complete();
  }
}

class HubGate {
  HubGate({
    required this.commands,
    required this.sessions,
    this.enabled,
    DateTime Function()? now,
    this.pages,
    this.maxSockets = 8,
    this.maxCallsPerSecond = 20,
    this.maxCallsPerMinute = 300,
  }) : _now = now ?? DateTime.now;

  final AppCommands commands;
  final HubSessions sessions;

  /// Interruptor de Ajustes. Apagado: todo contesta 404 salvo las páginas de
  /// un solo uso que ya estén publicadas.
  final bool Function()? enabled;
  final DateTime Function() _now;

  /// Quien sirve la página del navegador (archivos estáticos). true si
  /// contestó. Solo recibe GET fuera de `/api/` y `/o/`.
  Future<bool> Function(HttpRequest request)? pages;

  /// Nombre de este aparato, para que la página diga con quién habla.
  String Function()? deviceName;

  final int maxSockets;

  /// Pestañas a la vez con un mismo pase: uno solo no acapara la puerta.
  static const maxSocketsPerPass = 2;
  final int maxCallsPerSecond;
  final int maxCallsPerMinute;

  static const cookieName = 'rensi_hub';
  static const _maxBody = 2048;
  static const _maxFrame = 16 * 1024;

  HubInvite? _invite;
  final Map<WebSocket, String> _sockets = {};
  final Map<String, OneTimeSession> _once = {};
  final Map<String, List<DateTime>> _pairTries = {};

  bool get _on => enabled?.call() ?? true;

  // ── Invitación ────────────────────────────────────────────────────────────

  /// Pone una invitación nueva (la anterior deja de valer).
  HubInvite invite({
    CommandRole role = CommandRole.web,
    Duration life = const Duration(minutes: 5),
  }) {
    assert(role == CommandRole.web || role == CommandRole.guest,
        'por la puerta sin cifrar solo entran navegadores y visitas');
    final r = Random.secure();
    return _invite = HubInvite._(
      _random(16),
      [for (var i = 0; i < 6; i++) r.nextInt(10)].join(),
      _now().add(life),
      role == CommandRole.guest ? CommandRole.guest : CommandRole.web,
    );
  }

  void cancelInvite() => _invite = null;

  // ── Página de un solo uso ─────────────────────────────────────────────────

  static const maxOneTimePages = 4;

  /// Publica [page] en una ruta al azar de [base] hasta que se use, caduque o
  /// se agoten los intentos. Null si ya hay demasiadas.
  OneTimeSession? publishOnce({
    required Uri base,
    required OneTimePage page,
    required Future<OneTimeReply> Function(Map<String, String> fields) onSubmit,
    Duration life = const Duration(minutes: 10),
    int maxTries = 5,
  }) {
    _sweep();
    if (_once.length >= maxOneTimePages) return null;
    if (life > const Duration(minutes: 30)) life = const Duration(minutes: 30);
    final path = _random(16); // 128 bits
    final session = OneTimeSession._(
      base.replace(path: '/o/$path'),
      _now().add(life),
      page,
      onSubmit,
      maxTries.clamp(1, 20),
      () => _once.remove(path),
    );
    return _once[path] = session;
  }

  void _sweep() {
    final now = _now();
    for (final s in _once.values.where((s) => !s.expires.isAfter(now)).toList()) {
      unawaited(s.close());
    }
  }

  // ── Peticiones ────────────────────────────────────────────────────────────

  /// Atiende [request] (de un `LanListener.requests`). Nunca lanza.
  Future<void> handle(HttpRequest request) async {
    final res = request.response;
    res.headers
      ..set(HttpHeaders.cacheControlHeader, 'no-store')
      ..set('X-Content-Type-Options', 'nosniff')
      ..set('Referrer-Policy', 'no-referrer')
      ..set('X-Frame-Options', 'DENY')
      ..removeAll(HttpHeaders.serverHeader);
    try {
      final path = request.uri.path;
      if (path.startsWith('/o/')) return await _oneTime(request, path.substring(3));
      if (!_on) return await _end(request, HttpStatus.notFound);
      switch (path) {
        case '/api/v1/pair':
          return await _pair(request);
        case '/api/v1/leave':
          return await _leave(request);
        case '/api/v1/ws':
          return await _socket(request);
        case '/api/v1/me':
          return await _me(request);
      }
      if (path.startsWith('/api/')) return await _end(request, HttpStatus.notFound);
      if (request.method == 'GET' && await (pages?.call(request) ?? Future.value(false))) {
        return;
      }
      await _end(request, HttpStatus.notFound);
    } catch (_) {
      // Nada de lo recibido acaba en un registro ni en la respuesta.
      try {
        await _end(request, HttpStatus.badRequest);
      } catch (_) {}
    }
  }

  Future<void> _end(HttpRequest request, int status,
      [Map<String, dynamic>? json]) async {
    final res = request.response..statusCode = status;
    if (json != null) {
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode(json));
    }
    await res.close();
  }

  /// La petición la hace una página servida por ESTA dirección: el `Origin`
  /// coincide con el `Host` (que ya se sabe local). Corta a otra web que el
  /// navegador tenga abierta y quiera usar su cookie o adivinar el código.
  bool _sameOrigin(HttpRequest request) {
    final origin = request.headers.value('origin');
    final host = request.headers.value(HttpHeaders.hostHeader);
    if (origin == null || host == null) return false;
    final o = Uri.tryParse(origin);
    return o != null && o.scheme == 'http' && o.hasAuthority && o.authority == host;
  }

  Future<Map<String, dynamic>?> _body(HttpRequest request, [int max = _maxBody]) async {
    if (request.contentLength > max) return null;
    final bytes = <int>[];
    await for (final chunk in request) {
      bytes.addAll(chunk);
      if (bytes.length > max) return null;
    }
    try {
      final j = jsonDecode(utf8.decode(bytes));
      return j is Map ? Map<String, dynamic>.from(j) : null;
    } catch (_) {
      return null;
    }
  }

  String? _token(HttpRequest request) {
    for (final c in request.cookies) {
      if (c.name == cookieName && c.value.isNotEmpty) return c.value;
    }
    return null;
  }

  /// Freno por dirección: 6 intentos por minuto.
  bool _mayTry(HttpRequest request) {
    final ip = request.connectionInfo?.remoteAddress.address ?? '';
    final now = _now();
    // Lo viejo se va de todas las direcciones, no solo de esta.
    _pairTries.removeWhere((_, t) {
      t.removeWhere((at) => now.difference(at) > const Duration(minutes: 1));
      return t.isEmpty;
    });
    // Además del freno por dirección, uno de todos: cambiar de dirección no
    // da más intentos contra el código de 6 cifras.
    if (_pairTries.values.fold<int>(0, (n, t) => n + t.length) >= 20) {
      return false;
    }
    final times = _pairTries.putIfAbsent(ip, () => []);
    if (times.length >= 6) return false;
    times.add(now);
    return true;
  }

  Future<void> _pair(HttpRequest request) async {
    if (request.method != 'POST') return _end(request, HttpStatus.methodNotAllowed);
    if (!_sameOrigin(request)) return _end(request, HttpStatus.forbidden);
    if (!_mayTry(request)) {
      return _end(request, HttpStatus.tooManyRequests, {'ok': false, 'e': CommandError.rate});
    }
    final body = await _body(request);
    final invite = _invite;
    if (body == null) return _end(request, HttpStatus.badRequest, {'ok': false, 'e': CommandError.bad});
    if (invite == null || !invite.expires.isAfter(_now())) {
      _invite = null;
      return _end(request, HttpStatus.forbidden, {'ok': false, 'e': 'expired'});
    }
    final s = body['s'], code = body['code'];
    final ok = (s is String && _same(s, invite.secret)) ||
        (code is String && _same(code, invite.code));
    if (!ok) {
      // Cinco fallos queman la invitación: el código no se adivina a golpes.
      if (++invite._failures >= 5) _invite = null;
      sessions.notify(const HubNotice(HubNotice.refused));
      return _end(request, HttpStatus.forbidden, {'ok': false, 'e': 'code'});
    }
    _invite = null; // un uso
    // Un navegador que ya tenía pase y vuelve a emparejarse deja atrás el
    // viejo. Solo si era de navegador: una cookie no retira el de un aparato.
    final old = _webPass(request);
    if (old != null) sessions.revoke(old.token);
    final name = _cleanName(body['name']);
    final tv = _cleanName(deviceName?.call());
    final session = sessions.add(_random(32),
        role: invite.role, face: CommandFace.web, name: name);
    sessions.notify(HubNotice(HubNotice.connected, id: session.id, name: name));
    request.response.headers.add(
        HttpHeaders.setCookieHeader,
        '$cookieName=${session.token}; Path=/api; HttpOnly; SameSite=Strict; '
        'Max-Age=${invite.role == CommandRole.guest ? sessions.guestLife.inSeconds : sessions.webIdle.inSeconds}');
    await _end(request, HttpStatus.ok, {
      'ok': true,
      'r': {
        'role': session.role.name,
        'commands': commands.namesFor(session.role),
        if (tv.isNotEmpty) 'tv': tv,
      },
    });
  }

  Future<void> _leave(HttpRequest request) async {
    if (request.method != 'POST') return _end(request, HttpStatus.methodNotAllowed);
    if (!_sameOrigin(request)) return _end(request, HttpStatus.forbidden);
    final token = _token(request);
    if (token != null) sessions.revoke(token);
    request.response.headers.add(HttpHeaders.setCookieHeader,
        '$cookieName=; Path=/api; HttpOnly; SameSite=Strict; Max-Age=0');
    await _end(request, HttpStatus.ok, {'ok': true});
  }

  /// El pase de un navegador que vale ahora, o null.
  HubSession? _webPass(HttpRequest request) {
    final token = _token(request);
    final session = token == null ? null : sessions.find(token);
    if (session == null || !sessions.touch(session.token)) return null;
    // Por esta puerta solo valen los pases que se dieron por esta puerta: el
    // de un aparato con la app no sirve en claro aunque alguien lo tuviera.
    if (session.role != CommandRole.web && session.role != CommandRole.guest) {
      return null;
    }
    return session;
  }

  /// «¿Sigo teniendo pase?»: la página distingue «me olvidaron» (401) de
  /// «apagado» (404) y de «no contesta».
  Future<void> _me(HttpRequest request) async {
    if (request.method != 'GET') return _end(request, HttpStatus.methodNotAllowed);
    // Un GET de la propia página no lleva Origin; si lo lleva, que sea este.
    if (request.headers.value('origin') != null && !_sameOrigin(request)) {
      return _end(request, HttpStatus.forbidden);
    }
    final session = _webPass(request);
    if (session == null) return _end(request, HttpStatus.unauthorized);
    final tv = _cleanName(deviceName?.call());
    await _end(request, HttpStatus.ok, {
      'ok': true,
      'r': {
        'role': session.role.name,
        'commands': commands.namesFor(session.role),
        if (tv.isNotEmpty) 'tv': tv,
      },
    });
  }

  bool hasSocket(String token) => _sockets.containsValue(token);

  /// Cierra todos los sockets (al apagar el interruptor).
  void dropAll() {
    for (final ws in _sockets.keys.toList()) {
      unawaited(ws.close(WebSocketStatus.policyViolation));
    }
  }

  Future<void> _socket(HttpRequest request) async {
    if (!WebSocketTransformer.isUpgradeRequest(request)) {
      return _end(request, HttpStatus.badRequest);
    }
    if (!_sameOrigin(request)) return _end(request, HttpStatus.forbidden);
    final session = _webPass(request);
    if (session == null) return _end(request, HttpStatus.unauthorized);
    if (_sockets.length >= maxSockets ||
        _sockets.values.where((t) => t == session.token).length >=
            maxSocketsPerPass) {
      return _end(request, HttpStatus.serviceUnavailable);
    }
    final ws = await WebSocketTransformer.upgrade(request);
    _sockets[ws] = session.token;
    final times = <DateTime>[];
    Future<void> send(Map<String, dynamic> m) async {
      if (ws.readyState == WebSocket.open) ws.add(jsonEncode(m));
    }

    // El contexto de este socket como está AHORA; null si el pase ya no vale
    // o la puerta se apagó. Lo usan cada orden y cada aviso.
    CommandContext? context() {
      final current = _on ? sessions.find(session.token) : null;
      if (current == null) return null;
      return CommandContext(
        role: current.role,
        face: CommandFace.web,
        deviceId: current.id,
        deviceName: current.name,
        allowed: current.allowed,
        connection: ws,
        send: (event, d) => send({'ev': event, 'd': d}),
        refresh: context,
      );
    }

    ws.listen((data) async {
      if (data is! String || data.length > _maxFrame) {
        return unawaited(ws.close(WebSocketStatus.policyViolation));
      }
      Object? id;
      try {
        final j = jsonDecode(data);
        if (j is! Map) return;
        id = j['i'];
        if (id is! int) return;
        final now = _now();
        times
          ..removeWhere((t) => now.difference(t) > const Duration(minutes: 1))
          ..add(now);
        final burst = times
            .where((t) => now.difference(t) < const Duration(seconds: 1))
            .length;
        if (times.length > maxCallsPerMinute || burst > maxCallsPerSecond) {
          return unawaited(send({'i': id, 'ok': false, 'e': CommandError.rate}));
        }
        // El pase y el interruptor se miran en cada orden: «Olvidar», los
        // permisos y apagar valen ya.
        final current = context();
        if (current == null || !sessions.touch(session.token)) {
          return unawaited(ws.close(WebSocketStatus.policyViolation));
        }
        final name = j['m'], args = j['a'];
        if (name is! String) {
          return unawaited(send({'i': id, 'ok': false, 'e': CommandError.bad}));
        }
        final result = await commands.dispatch(
          current,
          name,
          args is Map ? Map<String, dynamic>.from(args) : const {},
        );
        await send({'i': id, ...result.toJson()});
      } catch (_) {
        if (id is int) {
          unawaited(send({'i': id, 'ok': false, 'e': CommandError.bad}));
        }
      }
    }, onDone: () {
      _sockets.remove(ws);
      commands.events.unsubscribe(ws);
    }, onError: (_) {});
  }

  /// Corta las conexiones abiertas con [token] (lo llama «Olvidar»).
  void dropToken(String token) {
    for (final ws
        in _sockets.entries.where((e) => e.value == token).map((e) => e.key).toList()) {
      unawaited(ws.close(WebSocketStatus.policyViolation));
    }
  }

  Future<void> _oneTime(HttpRequest request, String path) async {
    _sweep();
    final session = _once[path];
    // Ruta desconocida, ya usada o caducada: lo mismo, sin distinguir.
    if (session == null) return _end(request, HttpStatus.notFound);
    final res = request.response;
    void html(String body) {
      res.headers
        ..contentType = ContentType.html
        ..set('Content-Security-Policy',
            "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'");
      res.write(body);
    }

    if (request.method == 'GET') {
      html(session._page.html);
      return res.close();
    }
    if (request.method != 'POST') return _end(request, HttpStatus.notFound);
    if (!_sameOrigin(request) ||
        request.headers.contentType?.mimeType !=
            'application/x-www-form-urlencoded' ||
        request.contentLength > session._page.maxBytes ||
        session._busy) {
      return _end(request, HttpStatus.forbidden);
    }
    session._busy = true;
    try {
      final bytes = <int>[];
      await for (final chunk in request) {
        bytes.addAll(chunk);
        if (bytes.length > session._page.maxBytes) {
          return await _end(request, HttpStatus.requestEntityTooLarge);
        }
      }
      final sent = Uri.splitQueryString(utf8.decode(bytes));
      final fields = <String, String>{
        for (final MapEntry(key: k, value: max) in session._page.fields.entries)
          if (sent[k] case final String v when v.length <= max) k: v
      };
      OneTimeReply reply;
      try {
        reply = await session._onSubmit(fields);
      } catch (_) {
        reply = const OneTimeReply.retry(CommandError.failed);
      }
      if (reply.code == null) {
        await session.close();
        if (reply.html.isEmpty) return await _end(request, HttpStatus.noContent);
        html(reply.html);
        return await res.close();
      }
      if (--session._tries <= 0) await session.close();
      if (reply.html.isEmpty) {
        return await _end(request, HttpStatus.unprocessableEntity,
            {'ok': false, 'e': reply.code});
      }
      res.statusCode = HttpStatus.unprocessableEntity;
      html(reply.html);
      await res.close();
    } finally {
      session._busy = false;
    }
  }

  Future<void> close() async {
    _invite = null;
    for (final s in _once.values.toList()) {
      await s.close();
    }
    for (final ws in _sockets.keys.toList()) {
      unawaited(ws.close(WebSocketStatus.goingAway));
    }
    _sockets.clear();
  }
}
