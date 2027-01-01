import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' show sha256;
import 'package:http/http.dart' as http;
import 'package:rensi_iptv/services/drive/drive_endpoints.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';

/// Código que el usuario teclea en `google.com/device`.
class DriveDeviceCode {
  const DriveDeviceCode({
    required this.deviceCode,
    required this.userCode,
    required this.verificationUrl,
    required this.expiresAt,
    required this.interval,
  });

  final String deviceCode;
  final String userCode;
  final String verificationUrl;
  final DateTime expiresAt;
  final Duration interval;

  /// La dirección de Google con el código ya puesto, para un QR o un enlace:
  /// la persona no lo teclea. Google lo rellena aunque no lo documenta (ver
  /// `docs/dev/drive-sin-pegar.md`); el código se enseña siempre por si deja
  /// de hacerlo.
  String get verificationUrlComplete {
    final uri = Uri.tryParse(verificationUrl);
    if (uri == null || !uri.hasScheme) return verificationUrl;
    return uri.replace(queryParameters: {
      ...uri.queryParameters,
      'user_code': userCode,
    }).toString();
  }
}

/// Petición de consentimiento en el navegador (código + PKCE).
class DriveConsentRequest {
  const DriveConsentRequest({
    required this.url,
    required this.redirectUri,
    required this.state,
    required this.codeVerifier,
    this.pick = false,
  });

  final Uri url;
  final String redirectUri;
  final String state;
  final String codeVerifier;

  /// Solo lo que se elija en el selector de Google.
  final bool pick;

  /// Saca el código de lo que el usuario pega: la dirección completa a la que
  /// Google redirigió, solo su parte de parámetros, o el código a secas.
  String readCode(String pasted) {
    final text = pasted.trim();
    if (text.isEmpty) {
      throw const DriveException(DriveError.invalidResponse, 'empty');
    }
    final q = text.indexOf('?');
    if (q < 0 && !text.contains('code=')) {
      if (text.contains(RegExp(r'[\s:]'))) {
        throw const DriveException(DriveError.invalidResponse, 'no_code');
      }
      return Uri.decodeComponent(text);
    }
    final Map<String, String> params;
    try {
      final query = (q < 0 ? text : text.substring(q + 1)).split('#').first;
      params = Uri.splitQueryString(query);
    } catch (_) {
      throw const DriveException(DriveError.invalidResponse, 'no_code');
    }
    return fromParams(params);
  }

  String fromParams(Map<String, String> params) {
    // El estado se mira primero: una respuesta que no es de esta petición no
    // debe poder cancelarla.
    if (params['state'] != state) {
      throw const DriveException(DriveError.invalidResponse, 'state');
    }
    if (params['error'] != null) {
      throw DriveException(
        params['error'] == 'access_denied'
            ? DriveError.denied
            : DriveError.invalidResponse,
        params['error'],
      );
    }
    final code = params['code'];
    if (code == null || code.isEmpty) {
      throw const DriveException(DriveError.invalidResponse, 'no_code');
    }
    return code;
  }
}

/// Corta una espera en curso (salir de la pantalla del código).
class DriveCancelToken {
  final _completer = Completer<void>();
  bool get isCancelled => _completer.isCompleted;
  Future<void> get whenCancelled => _completer.future;
  void cancel() {
    if (!_completer.isCompleted) _completer.complete();
  }
}

/// OAuth con Google y custodia de los permisos. No guarda ni registra códigos.
class DriveAuth {
  DriveAuth({
    required DriveConfig config,
    required this.client,
    this.store = const DriveTokenStore(),
    DateTime Function()? now,
  })  : _config = config,
        now = now ?? DateTime.now;

  DriveConfig _config;
  DriveConfig get config => _config;

  /// Cambia el cliente de Google del permiso de vídeos (null → el de la app).
  /// El permiso anterior era del otro cliente y ya no se podría renovar: se
  /// olvida aquí. No se retira en Google: eso anularía también el de la copia.
  Future<void> useDesktopClient(DriveOAuthClient? client) async {
    await disconnect(DriveGrant.library);
    _ownClient(client);
  }

  /// Al arrancar: el cliente propio guardado, sin tocar el permiso.
  Future<void> loadDesktopClient() async =>
      _ownClient(await store.readOwnClient());

  late final DriveConfig _builtIn = _config;

  void _ownClient(DriveOAuthClient? client) {
    final base = _builtIn;
    _config = client == null || !client.isConfigured
        ? base
        : base.withDesktopClient(client);
  }

  final http.Client client;
  final DriveTokenStore store;
  final DateTime Function() now;

  static const _timeout = Duration(seconds: 20);

  /// Margen con el que se renueva antes de que caduque.
  static const _renewMargin = Duration(minutes: 2);

  final _cache = <DriveGrant, DriveTokens>{};
  final _refreshing = <DriveGrant, Future<DriveTokens>>{};

  DriveOAuthClient _clientOf(DriveGrant g) =>
      g == DriveGrant.backup ? config.tvClient : config.desktopClient;

  // ── Permisos guardados ───────────────────────────────────────────────────

  Future<DriveTokens?> tokens(DriveGrant grant) async {
    final cached = _cache[grant];
    if (cached != null) return cached;
    final stored = await store.read(grant);
    if (stored != null) _cache[grant] = stored;
    return stored;
  }

  Future<void> save(DriveGrant grant, DriveTokens tokens) async {
    _cache[grant] = tokens;
    await store.write(grant, tokens);
  }

  Future<void> _forget(DriveGrant grant) async {
    _cache.remove(grant);
    await store.delete(grant);
  }

  /// El permiso con el que se guardan las copias, o null. El de vídeos no vale
  /// aunque pudiera escribir: es de otro cliente de Google y puede que no viera
  /// las copias de los demás aparatos.
  Future<DriveGrant?> backupGrant() async =>
      (await tokens(DriveGrant.backup))?.canWriteBackups ?? false
          ? DriveGrant.backup
          : null;

  /// Tras restaurar una copia el almacén seguro puede traer otros permisos.
  void forgetCache() => _cache.clear();

  /// Token de acceso válido. [rejected] es el que Google acaba de rechazar con
  /// 401: si sigue siendo el guardado se renueva; si otra petición ya lo
  /// renovó, se devuelve el nuevo sin pedir otro.
  Future<String> accessToken(DriveGrant grant, {String? rejected}) async {
    final t = await tokens(grant);
    if (t == null) throw const DriveException(DriveError.notConnected);
    final fresh = t.accessToken.isNotEmpty &&
        t.accessToken != rejected &&
        now().isBefore(t.expiresAt.subtract(_renewMargin));
    if (fresh) return t.accessToken;
    // Una sola renovación a la vez, la compartan cuantos la necesiten.
    final running = _refreshing[grant] ??= _refresh(grant, t).whenComplete(() {
      // Con llaves: `remove` devuelve este mismo futuro, y devolverlo aquí lo
      // haría esperarse a sí mismo.
      _refreshing.remove(grant);
    });
    return (await running).accessToken;
  }

  Future<DriveTokens> _refresh(DriveGrant grant, DriveTokens t) async {
    final c = t.viaDevice ? config.tvClient : _clientOf(grant);
    if (!c.isConfigured) throw const DriveException(DriveError.notConfigured);
    final (status, body) = await _post(config.tokenUri, {
      'client_id': c.id,
      if (c.secret.isNotEmpty) 'client_secret': c.secret,
      'refresh_token': t.refreshToken,
      'grant_type': 'refresh_token',
    });
    if (status != 200) {
      if (body['error'] == 'invalid_grant') {
        // Permiso retirado o caducado. Se olvida el token pero la cuenta sigue
        // visible (`drive_account_label`) para ofrecer «Reconectar».
        if (_cache[grant]?.refreshToken == t.refreshToken) {
          await _forget(grant);
        }
        throw const DriveException(DriveError.reconnect, 'invalid_grant');
      }
      throw _oauthError(status, body);
    }
    final next = _parseTokens(body, previous: t);
    // Si mientras tanto se desvinculó la cuenta, no se resucita.
    if (_cache[grant]?.refreshToken == t.refreshToken) await save(grant, next);
    return next;
  }

  /// Olvida el permiso en este aparato. Los demás siguen conectados.
  Future<void> disconnect(DriveGrant grant) => _forget(grant);

  /// Retira el acceso en Google. Google lo quita de golpe para todos los
  /// clientes del proyecto, así que se desconectan TODOS los aparatos: solo si
  /// el usuario lo pide así. Si no se pudo avisar a Google lanza y no olvida
  /// nada, para poder repetirlo.
  Future<void> revokeEverywhere() async {
    for (final g in DriveGrant.values) {
      final t = await tokens(g);
      if (t == null) continue;
      final (status, body) =
          await _post(config.revokeUri, {'token': t.refreshToken});
      // `invalid_token`: ya estaba retirado (p. ej. con el permiso anterior).
      if (status != 200 && body['error'] != 'invalid_token') {
        throw _oauthError(status, body);
      }
    }
    for (final g in DriveGrant.values) {
      await _forget(g);
    }
  }

  // ── Código de dispositivo (copia de seguridad) ───────────────────────────

  Future<DriveDeviceCode> requestDeviceCode() async {
    if (!config.tvClient.isConfigured) {
      throw const DriveException(DriveError.notConfigured);
    }
    final (status, body) = await _post(config.deviceCodeUri, {
      'client_id': config.tvClient.id,
      'scope': DriveScopes.file,
    });
    final device = body['device_code'], user = body['user_code'];
    if (status != 200) throw _oauthError(status, body);
    if (device is! String || user is! String) {
      throw const DriveException(DriveError.invalidResponse, 'device_code');
    }
    final url = body['verification_url'] ?? body['verification_uri'];
    return DriveDeviceCode(
      deviceCode: device,
      userCode: user,
      verificationUrl: url is String ? url : 'https://www.google.com/device',
      expiresAt: now().add(Duration(seconds: _int(body['expires_in'], 1800))),
      interval: Duration(seconds: max(1, _int(body['interval'], 5))),
    );
  }

  /// Sondea hasta que el usuario acepta. Un corte de red no aborta: se sigue
  /// intentando mientras el código sea válido. Cada `slow_down` de Google
  /// alarga 5 s la espera entre sondeos, como pide el protocolo.
  ///
  /// Con [grant] `library` el permiso es el de los vídeos: mismo cliente de TV
  /// y mismo alcance `drive.file`, que alcanza a lo que la persona elige en el
  /// selector de Google de la página.
  Future<DriveTokens> waitForDevice(
    DriveDeviceCode code, {
    DriveCancelToken? cancel,
    DriveGrant grant = DriveGrant.backup,
    void Function(bool offline)? onNetwork,
  }) async {
    // Avisa solo cuando cambia: la pantalla dice «sin conexión» mientras dura.
    var offline = false;
    void network(bool down) {
      if (down == offline) return;
      offline = down;
      onNetwork?.call(down);
    }

    var interval = code.interval;
    while (true) {
      await Future.any([
        Future<void>.delayed(interval),
        if (cancel != null) cancel.whenCancelled,
      ]);
      if (cancel?.isCancelled ?? false) {
        throw const DriveException(DriveError.cancelled);
      }
      if (!now().isBefore(code.expiresAt)) {
        throw const DriveException(DriveError.codeExpired);
      }
      final int status;
      final Map<String, dynamic> body;
      try {
        (status, body) = await _post(config.tokenUri, {
          'client_id': config.tvClient.id,
          'client_secret': config.tvClient.secret,
          'device_code': code.deviceCode,
          'grant_type': 'urn:ietf:params:oauth:grant-type:device_code',
        });
      } on DriveException catch (e) {
        if (cancel?.isCancelled ?? false) {
          throw const DriveException(DriveError.cancelled);
        }
        if (e.error == DriveError.offline) {
          network(true);
          continue;
        }
        rethrow;
      }
      if (cancel?.isCancelled ?? false) {
        throw const DriveException(DriveError.cancelled);
      }
      network(false);
      if (status == 200) {
        final t = _parseTokens(body, fallbackScope: DriveScopes.file)
            .copyWith(viaDevice: true);
        // El consentimiento es por casillas: se puede aceptar sin dar Drive.
        if (!t.scopes.contains(DriveScopes.file)) {
          throw const DriveException(DriveError.missingScope);
        }
        await save(grant, t);
        return t;
      }
      switch (body['error']) {
        case 'authorization_pending':
          continue;
        case 'slow_down':
          interval += const Duration(seconds: 5);
          continue;
        case 'access_denied':
          throw const DriveException(DriveError.denied);
        case 'expired_token' || 'invalid_grant':
          throw const DriveException(DriveError.codeExpired);
      }
      if (status >= 500) continue;
      throw _oauthError(status, body);
    }
  }

  // ── Código + PKCE (vídeos propios) ───────────────────────────────────────

  /// [redirectUri] debe ser `http://127.0.0.1:<puerto>/`: Google acepta
  /// cualquier puerto de bucle local con el cliente de escritorio, y rechaza
  /// direcciones de la red local.
  ///
  /// Con [pick] Google pide el permiso mínimo y abre su selector para que la
  /// persona elija archivos (varios, entrando en sus carpetas); sin él, lectura
  /// de todo el Drive. No se dejan elegir carpetas: con ese permiso Drive da la
  /// carpeta pero no lo que hay dentro, y la biblioteca saldría vacía.
  DriveConsentRequest startConsent(String redirectUri, {bool pick = false}) {
    if (!config.desktopClient.isConfigured) {
      throw const DriveException(DriveError.notConfigured);
    }
    final verifier = _random(64), state = _random(24);
    final challenge = base64Url
        .encode(sha256.convert(ascii.encode(verifier)).bytes)
        .replaceAll('=', '');
    return DriveConsentRequest(
      redirectUri: redirectUri,
      state: state,
      codeVerifier: verifier,
      pick: pick,
      url: Uri.parse(config.consentUrl).replace(queryParameters: {
        'client_id': config.desktopClient.id,
        'redirect_uri': redirectUri,
        'response_type': 'code',
        'scope': pick ? DriveScopes.file : DriveScopes.readonly,
        if (pick) ...{
          'trigger_onepick': 'true',
          'allow_multiple': 'true',
        },
        'code_challenge': challenge,
        'code_challenge_method': 'S256',
        'state': state,
        // Sin estos dos Google no entrega token de renovación la segunda vez.
        'access_type': 'offline',
        'prompt': 'consent',
      }),
    );
  }

  Future<DriveTokens> finishConsent(
    DriveConsentRequest request,
    String code,
  ) async {
    final (status, body) = await _post(config.tokenUri, {
      'client_id': config.desktopClient.id,
      if (config.desktopClient.secret.isNotEmpty)
        'client_secret': config.desktopClient.secret,
      'code': code,
      'code_verifier': request.codeVerifier,
      'redirect_uri': request.redirectUri,
      'grant_type': 'authorization_code',
    });
    if (status != 200) {
      if (body['error'] == 'invalid_grant') {
        throw const DriveException(DriveError.codeExpired, 'invalid_grant');
      }
      throw _oauthError(status, body);
    }
    final t = _parseTokens(body);
    // El consentimiento es por casillas: se puede aceptar sin dar lectura.
    if (!(request.pick ? t.canReadLibrary : t.canReadAll)) throw const DriveException(DriveError.missingScope);
    await save(DriveGrant.library, t);
    return t;
  }

  // ── Interno ──────────────────────────────────────────────────────────────

  Future<(int, Map<String, dynamic>)> _post(
    Uri uri,
    Map<String, String> form,
  ) async {
    final http.Response r;
    try {
      r = await client.post(uri, body: form).timeout(_timeout);
    } on TimeoutException {
      throw const DriveException(DriveError.offline, 'timeout');
    } on SocketException {
      throw const DriveException(DriveError.offline);
    } on http.ClientException {
      throw const DriveException(DriveError.offline);
    } on HandshakeException {
      throw const DriveException(DriveError.offline, 'tls');
    }
    try {
      final body = jsonDecode(r.body);
      return (
        r.statusCode,
        body is Map<String, dynamic> ? body : const <String, dynamic>{},
      );
    } on FormatException {
      return (r.statusCode, const <String, dynamic>{});
    }
  }

  DriveException _oauthError(int status, Map<String, dynamic> body) {
    // El límite de códigos de dispositivo llega en `error_code`.
    final reason = '${body['error'] ?? body['error_code'] ?? status}';
    return DriveException(
      switch (reason) {
        'invalid_client' || 'unauthorized_client' => DriveError.notConfigured,
        'access_denied' => DriveError.denied,
        'invalid_scope' => DriveError.missingScope,
        'rate_limit_exceeded' || 'slow_down' => DriveError.rateLimited,
        _ => status >= 500 ? DriveError.server : DriveError.invalidResponse,
      },
      reason,
    );
  }

  DriveTokens _parseTokens(
    Map<String, dynamic> body, {
    DriveTokens? previous,
    String? fallbackScope,
  }) {
    final access = body['access_token'];
    final refresh = body['refresh_token'] ?? previous?.refreshToken;
    if (access is! String || refresh is! String) {
      throw const DriveException(DriveError.invalidResponse, 'token');
    }
    final scope = body['scope'] is String ? body['scope'] as String : null;
    return DriveTokens(
      accessToken: access,
      refreshToken: refresh,
      expiresAt: now().add(Duration(seconds: _int(body['expires_in'], 3600))),
      scopes: scope != null
          ? scope.split(' ').where((s) => s.isNotEmpty).toSet()
          : previous?.scopes ?? {if (fallbackScope != null) fallbackScope},
      account: previous?.account ?? '',
      viaDevice: previous?.viaDevice ?? false,
    );
  }

  static int _int(Object? v, int fallback) =>
      v is num ? v.toInt() : int.tryParse('$v') ?? fallback;

  static String _random(int length) {
    const chars =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
    final r = Random.secure();
    return List.generate(length, (_) => chars[r.nextInt(chars.length)]).join();
  }
}
