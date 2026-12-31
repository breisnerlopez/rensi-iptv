import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'trakt_endpoints.dart';
import 'trakt_models.dart';

class TraktTokens {
  const TraktTokens({
    required this.access,
    required this.refresh,
    required this.issuedAt,
    required this.expiresAt,
    required this.clientId,
  });

  final String access;
  final String refresh;
  final DateTime issuedAt;
  final DateTime expiresAt;

  /// Los tokens solo valen con la app que los pidió: si el usuario cambia de
  /// identificador, la renovación debe seguir usando el original.
  final String clientId;

  /// Renovar con un día de margen (los tokens duran siete), o con el último
  /// cuarto de vida si duran menos.
  bool needsRefresh(DateTime now) {
    final life = expiresAt.difference(issuedAt);
    final quarter = Duration(microseconds: life.inMicroseconds ~/ 4);
    const day = Duration(days: 1);
    return !now.isBefore(expiresAt.subtract(quarter < day ? quarter : day));
  }

  Map<String, dynamic> toJson() => {
        'access': access,
        'refresh': refresh,
        'issuedAt': issuedAt.millisecondsSinceEpoch,
        'expiresAt': expiresAt.millisecondsSinceEpoch,
        'clientId': clientId,
      };

  static TraktTokens? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final access = raw['access'], refresh = raw['refresh'];
    final issued = raw['issuedAt'], expires = raw['expiresAt'];
    final client = raw['clientId'];
    if (access is! String || access.isEmpty) return null;
    if (refresh is! String || refresh.isEmpty) return null;
    if (issued is! int || expires is! int || client is! String) return null;
    return TraktTokens(
      access: access,
      refresh: refresh,
      issuedAt: DateTime.fromMillisecondsSinceEpoch(issued),
      expiresAt: DateTime.fromMillisecondsSinceEpoch(expires),
      clientId: client,
    );
  }
}

abstract class TraktTokenStore {
  Future<TraktTokens?> read();
  Future<void> write(TraktTokens? tokens);
}

class SecureTraktTokenStore implements TraktTokenStore {
  const SecureTraktTokenStore();

  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );
  static const _key = 'trakt.tokens';

  @override
  Future<TraktTokens?> read() async {
    try {
      final raw = await _storage.read(key: _key);
      return raw == null ? null : TraktTokens.fromJson(jsonDecode(raw));
    } catch (_) {
      return null; // almacén ilegible tras restaurar el sistema: reconectar
    }
  }

  @override
  Future<void> write(TraktTokens? tokens) => tokens == null
      ? _storage.delete(key: _key)
      : _storage.write(key: _key, value: jsonEncode(tokens.toJson()));
}

class MemoryTraktTokenStore implements TraktTokenStore {
  MemoryTraktTokenStore([this.tokens]);
  TraktTokens? tokens;

  @override
  Future<TraktTokens?> read() async => tokens;

  @override
  Future<void> write(TraktTokens? value) async => tokens = value;
}

class TraktDeviceCode {
  const TraktDeviceCode({
    required this.deviceCode,
    required this.userCode,
    required this.verificationUrl,
    required this.expiresIn,
    required this.interval,
  });
  final String deviceCode;
  final String userCode;
  final String verificationUrl;
  final Duration expiresIn;
  final Duration interval;

  /// Dirección con el código ya puesto: el teléfono no tiene que escribirlo.
  String get directUrl => '$verificationUrl/$userCode';
}

enum TraktPoll { pending, slowDown, approved, expired, denied }

/// Sesión del segundo flujo (código de autorización con PKCE).
class TraktPkceSession {
  const TraktPkceSession(this.verifier, this.authorizeUrl);
  final String verifier;
  final String authorizeUrl;
}

/// Conexión con la cuenta: código de dispositivo, PKCE, renovación y baja.
class TraktAuth {
  TraktAuth({
    required this.config,
    required http.Client httpClient,
    required TraktTokenStore store,
    DateTime Function()? now,
    this.userAgent = 'RensiIPTV',
  })  : _http = httpClient,
        _store = store,
        _now = now ?? DateTime.now;

  TraktConfig config;
  String userAgent;
  final http.Client _http;
  final TraktTokenStore _store;
  final DateTime Function() _now;
  Future<TraktTokens>? _refreshing;

  static const _timeout = Duration(seconds: 15);

  Future<TraktTokens?> tokens() async {
    final t = await _store.read();
    _live ??= t;
    return t;
  }

  /// Sesión en uso. No se relee del almacén: tras restaurar una copia, allí
  /// puede haber otra más vieja con su renovación (de un solo uso) ya gastada.
  TraktTokens? _live;

  /// Repone la sesión en uso si una copia restaurada la pisó o la borró.
  Future<bool> keepLiveSession() async {
    final live = _live;
    if (live == null) return false;
    final stored = await _store.read();
    if (stored?.refresh != live.refresh) await _store.write(live);
    return true;
  }

  /// La sesión en uso ya no vale: la siguiente lectura parte del almacén.
  void forgetLiveSession() => _live = null;

  /// ¿Admite esta app el segundo método? Las de producción de Trakt no aceptan
  /// la redirección «fuera de banda» y lo dicen antes de pedir la cuenta. Ante
  /// la duda (sin red) se responde que sí.
  Future<bool> pkceAccepted(TraktPkceSession session) async {
    var uri = Uri.parse(session.authorizeUrl);
    try {
      for (var hop = 0; hop < 3; hop++) {
        final req = http.Request('GET', uri)
          ..followRedirects = false
          ..headers['User-Agent'] = userAgent;
        final r = await _http.send(req).timeout(_timeout);
        await r.stream.drain<void>();
        final next = r.headers['location'];
        // Un rechazo pasajero (403, 429) no dice nada de la app.
        if (next == null) return true;
        uri = uri.resolve(next);
        if (uri.queryParameters.containsKey('error')) return false;
        if (uri.path.endsWith('/signin')) return true;
      }
    } catch (_) {
      // Sin red no se sabe.
    }
    return true;
  }

  Future<http.Response> _post(String path, Map<String, String> body) async {
    try {
      return await _http
          .post(
            Uri.parse('${config.authBase}$path'),
            headers: {
              'Content-Type': 'application/json',
              'User-Agent': userAgent,
            },
            body: jsonEncode(body),
          )
          .timeout(_timeout);
    } catch (_) {
      throw const TraktException(TraktErrorKind.network);
    }
  }

  static Map<String, dynamic> _json(http.Response r) {
    try {
      final v = jsonDecode(utf8.decode(r.bodyBytes));
      return v is Map<String, dynamic> ? v : const {};
    } catch (_) {
      return const {};
    }
  }

  static TraktException _error(http.Response r) {
    final raw = _json(r)['error'];
    final code = raw is String ? raw : null;
    final kind = switch (r.statusCode) {
      429 => TraktErrorKind.rateLimited,
      >= 500 => TraktErrorKind.server,
      _ when code == 'invalid_grant' => TraktErrorKind.sessionExpired,
      _ => TraktErrorKind.client,
    };
    return TraktException(
      kind,
      status: r.statusCode,
      code: code,
      retryAfter: parseRetryAfter(r.headers['retry-after']),
    );
  }

  static Duration? parseRetryAfter(String? raw) {
    final s = int.tryParse(raw ?? '');
    return s == null || s < 0 ? null : Duration(seconds: s);
  }

  // ── Código de dispositivo ─────────────────────────────────────────────────

  Future<TraktDeviceCode> requestDeviceCode() async {
    final r = await _post('/oauth/device/code', {'client_id': config.clientId});
    if (r.statusCode != 200) throw _error(r);
    final j = _json(r);
    final device = j['device_code'], user = j['user_code'];
    if (device is! String || user is! String) {
      throw const TraktException(TraktErrorKind.server);
    }
    return TraktDeviceCode(
      deviceCode: device,
      userCode: user,
      verificationUrl: j['verification_url'] is String
          ? j['verification_url'] as String
          : 'https://auth.trakt.tv/activate',
      expiresIn: Duration(seconds: (j['expires_in'] as num?)?.toInt() ?? 600),
      interval: Duration(seconds: (j['interval'] as num?)?.toInt() ?? 5),
    );
  }

  /// Un sondeo. Un error de cliente (`invalid_client`…) se lanza como
  /// [TraktErrorKind.client]: es la señal para ofrecer el segundo flujo.
  Future<TraktPoll> pollDevice(TraktDeviceCode code) async {
    final r = await _post('/oauth/device/token', {
      'code': code.deviceCode,
      'client_id': config.clientId,
    });
    switch (r.statusCode) {
      case 200:
        await _save(r);
        return TraktPoll.approved;
      case 400:
        // «Pendiente» llega con el cuerpo vacío o con el código de RFC 8628;
        // cualquier otro error con nombre es un rechazo del canje.
        final err = _json(r)['error'];
        if (err == null || err == 'authorization_pending') {
          return TraktPoll.pending;
        }
        if (err == 'slow_down') return TraktPoll.slowDown;
        if (err == 'expired_token') return TraktPoll.expired;
        if (err == 'access_denied') return TraktPoll.denied;
        throw _error(r);
      case 404: // código desconocido
      case 409: // ya canjeado
      case 410:
        return TraktPoll.expired;
      case 418:
        return TraktPoll.denied;
      case 429:
        return TraktPoll.slowDown;
      default:
        throw _error(r);
    }
  }

  // ── Código de autorización con PKCE ───────────────────────────────────────

  TraktPkceSession startPkce({Random? random}) {
    const chars =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';
    final rng = random ?? Random.secure();
    final verifier =
        List.generate(64, (_) => chars[rng.nextInt(chars.length)]).join();
    return TraktPkceSession(
      verifier,
      Uri.parse('${config.authBase}/oauth/authorize').replace(
        queryParameters: {
          'response_type': 'code',
          'client_id': config.clientId,
          'redirect_uri': TraktConfig.redirectUri,
          'code_challenge': challengeFor(verifier),
          'code_challenge_method': 'S256',
        },
      ).toString(),
    );
  }

  static String challengeFor(String verifier) => base64Url
      .encode(sha256.convert(ascii.encode(verifier)).bytes)
      .replaceAll('=', '');

  Future<void> exchangeCode(String code, TraktPkceSession session) async {
    final r = await _post('/oauth/token', {
      'code': code.trim(),
      'client_id': config.clientId,
      'redirect_uri': TraktConfig.redirectUri,
      'grant_type': 'authorization_code',
      'code_verifier': session.verifier,
    });
    if (r.statusCode != 200) throw _error(r);
    await _save(r);
  }

  // ── Uso, renovación y baja ────────────────────────────────────────────────

  Future<TraktTokens> _save(http.Response r, {String? clientId}) async {
    final j = _json(r);
    final access = j['access_token'], refresh = j['refresh_token'];
    if (access is! String || refresh is! String) {
      throw const TraktException(TraktErrorKind.server);
    }
    final now = _now();
    final tokens = TraktTokens(
      access: access,
      refresh: refresh,
      issuedAt: now,
      expiresAt: now.add(
        Duration(seconds: (j['expires_in'] as num?)?.toInt() ?? 86400),
      ),
      clientId: clientId ?? config.clientId,
    );
    _live = tokens;
    await _store.write(tokens);
    return tokens;
  }

  /// Tokens listos para usar, renovados si toca. Lanza
  /// [TraktErrorKind.unauthorized] si no hay cuenta conectada.
  Future<TraktTokens> validTokens() async {
    final t = await _store.read();
    if (t == null) throw const TraktException(TraktErrorKind.unauthorized);
    final now = _now();
    if (!t.needsRefresh(now)) return t;
    try {
      return await refresh(t);
    } on TraktException catch (e) {
      // Renovación anticipada fallida por la red: el token aún vale.
      if (e.isTransient && now.isBefore(t.expiresAt)) return t;
      rethrow;
    }
  }

  /// Renueva una sola vez aunque lo pidan varias llamadas a la vez: el token de
  /// renovación es de un solo uso y dos canjes simultáneos matan la sesión.
  Future<TraktTokens> refresh(TraktTokens used) =>
      _refreshing ??= _refresh(used).whenComplete(() => _refreshing = null);

  Future<TraktTokens> _refresh(TraktTokens used) async {
    final current = await _store.read();
    if (current == null) {
      throw const TraktException(TraktErrorKind.unauthorized);
    }
    if (current.access != used.access) return current; // ya renovado
    final r = await _post('/oauth/token', {
      'refresh_token': current.refresh,
      'client_id': current.clientId,
      'redirect_uri': TraktConfig.redirectUri,
      'grant_type': 'refresh_token',
    });
    if (r.statusCode != 200) {
      final e = _error(r);
      // Un 400 o un 401 sin más es que esta renovación ya no vale, aunque Trakt
      // no lo llame `invalid_grant`; los que nombran a la app son otra cosa.
      const app = {'invalid_client', 'unauthorized_client'};
      if ((r.statusCode == 400 || r.statusCode == 401) &&
          !app.contains(e.code)) {
        throw TraktException(TraktErrorKind.sessionExpired,
            status: r.statusCode, code: e.code);
      }
      throw e;
    }
    return _save(r, clientId: current.clientId);
  }

  /// Olvida la cuenta. Avisar a Trakt es de cortesía: sin red también se sale.
  Future<void> revoke() async {
    final t = await _store.read();
    _live = null;
    await _store.write(null);
    if (t == null) return;
    try {
      await _post('/oauth/revoke', {'token': t.access, 'client_id': t.clientId});
    } on TraktException {
      // El token caduca solo.
    }
  }
}
