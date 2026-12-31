import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/trakt/trakt_auth.dart';
import 'package:rensi_iptv/services/trakt/trakt_client.dart';
import 'package:rensi_iptv/services/trakt/trakt_endpoints.dart';
import 'package:rensi_iptv/services/trakt/trakt_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../fakes/trakt_harness.dart';

void main() {
  late FakeClock clock;
  late FakeTrakt server;
  late FakeTraktHttp http;
  late MemoryTraktTokenStore tokens;
  late TraktAuth auth;
  late TraktClient client;
  var mayWrite = true;

  setUp(() {
    mayWrite = true;
    clock = FakeClock();
    server = FakeTrakt(now: clock.call);
    http = FakeTraktHttp(server);
    tokens = MemoryTraktTokenStore();
    auth = TraktAuth(
      config: const TraktConfig(clientId: 'app'),
      httpClient: http.client,
      store: tokens,
      now: clock.call,
    );
    client = TraktClient(
      auth: auth,
      httpClient: http.client,
      mayWrite: () => mayWrite,
      delay: (d) async => clock.advance(d),
      elapsed: clock.elapsed,
      now: clock.call,
    );
  });

  Future<void> connect() async {
    final code = await auth.requestDeviceCode();
    server.deviceState = 'approved';
    expect(await auth.pollDevice(code), TraktPoll.approved);
  }

  Matcher fails(TraktErrorKind kind) =>
      throwsA(isA<TraktException>().having((e) => e.kind, 'kind', kind));

  group('código de dispositivo', () {
    test('pendiente → aprobado guarda los tokens', () async {
      final code = await auth.requestDeviceCode();
      expect(code.userCode, 'ABCD1234');
      expect(code.directUrl, 'https://auth.trakt.tv/activate/ABCD1234');
      expect(await auth.pollDevice(code), TraktPoll.pending);
      expect(tokens.tokens, isNull);
      server.deviceState = 'approved';
      expect(await auth.pollDevice(code), TraktPoll.slowDown);
      clock.advance(code.interval);
      expect(await auth.pollDevice(code), TraktPoll.approved);
      expect(tokens.tokens!.clientId, 'app');
    });

    test('rechazado, caducado y demasiado rápido', () async {
      final code = await auth.requestDeviceCode();
      server.deviceState = 'denied';
      expect(await auth.pollDevice(code), TraktPoll.denied);
      server.deviceState = 'expired';
      clock.advance(code.interval);
      expect(await auth.pollDevice(code), TraktPoll.expired);
      server
        ..failTimes = 1
        ..failStatus = 429;
      expect(await auth.pollDevice(code), TraktPoll.slowDown);
    });

    test('canje negado a la app → error de cliente (segundo flujo)', () async {
      final code = await auth.requestDeviceCode();
      server
        ..deviceState = 'approved'
        ..rejectDeviceExchange = true;
      await expectLater(auth.pollDevice(code), fails(TraktErrorKind.client));
    });

    test('sin red', () async {
      http.offline = true;
      await expectLater(
          auth.requestDeviceCode(), fails(TraktErrorKind.network));
    });
  });

  group('PKCE', () {
    test('desafío S256 del ejemplo de RFC 7636', () {
      expect(
        TraktAuth.challengeFor('dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk'),
        'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
      );
    });

    test('canje con el código que muestra Trakt', () async {
      final s = auth.startPkce();
      final q = Uri.parse(s.authorizeUrl).queryParameters;
      expect(q['code_challenge'], TraktAuth.challengeFor(s.verifier));
      expect(q['redirect_uri'], 'urn:ietf:wg:oauth:2.0:oob');
      await expectLater(
        auth.exchangeCode('PIN12345', s),
        fails(TraktErrorKind.sessionExpired),
        reason: 'nadie ha autorizado aún',
      );
      expect(await auth.pkceAccepted(s), isTrue);
      // Otro verificador u otro código no valen.
      await expectLater(
        auth.exchangeCode('PIN12345', auth.startPkce()),
        fails(TraktErrorKind.sessionExpired),
      );
      await expectLater(
        auth.exchangeCode('mal', s),
        fails(TraktErrorKind.sessionExpired),
      );
      await auth.exchangeCode(' PIN12345 ', s);
      expect(tokens.tokens, isNotNull);
    });
  });

  test('PKCE: una app Production no admite la redirección', () async {
    server.production = true;
    expect(await auth.pkceAccepted(auth.startPkce()), isFalse);
    http.offline = true;
    expect(await auth.pkceAccepted(auth.startPkce()), isTrue);
  });

  test('cambiar de Client ID no rompe la sesión que ya había', () async {
    server.tokenTtl = 60;
    await connect();
    auth.config = const TraktConfig(clientId: 'production');
    clock.advance(const Duration(seconds: 61));
    expect(await client.username(), 'cuenta-demo');
    expect(tokens.tokens!.clientId, 'app');
  });

  group('renovación', () {
    test('rota el token de renovación y no lo repite', () async {
      server.tokenTtl = 60;
      await connect();
      final before = tokens.tokens!;
      clock.advance(const Duration(seconds: 50));
      expect(await client.username(), 'cuenta-demo');
      expect(server.refreshes, 1);
      expect(tokens.tokens!.refresh, isNot(before.refresh));
      clock.advance(const Duration(seconds: 50));
      await client.username();
      expect(server.refreshes, 2);
    });

    test('varias peticiones a la vez renuevan una sola vez', () async {
      server.tokenTtl = 60;
      await connect();
      clock.advance(const Duration(seconds: 61));
      await Future.wait([for (var i = 0; i < 5; i++) client.username()]);
      expect(server.refreshes, 1);
    });

    test('un 401 inesperado renueva y repite', () async {
      await connect();
      server.accessExpires = clock.value;
      expect(await client.username(), 'cuenta-demo');
      expect(server.refreshes, 1);
    });

    test('sesión muerta se distingue de estar sin red', () async {
      server.tokenTtl = 60;
      await connect();
      clock.advance(const Duration(seconds: 61));
      http.offline = true;
      await expectLater(client.username(), fails(TraktErrorKind.network));
      expect(tokens.tokens, isNotNull);
      http.offline = false;
      server.refresh = 'otro';
      await expectLater(
          client.username(), fails(TraktErrorKind.sessionExpired));
    });

    test('renovación anticipada sin red: el token vigente sigue valiendo',
        () async {
      await connect();
      clock.advance(const Duration(days: 6, hours: 12));
      server
        ..failTimes = 1
        ..failStatus = 503;
      expect(await client.username(), 'cuenta-demo');
      expect(server.refreshes, 0);
    });
  });

  test('429 trae el tiempo de espera', () async {
    await connect();
    server
      ..failTimes = 1
      ..failStatus = 429
      ..failRetryAfter = '17';
    await expectLater(
      client.lastActivities(),
      throwsA(isA<TraktException>()
          .having((e) => e.kind, 'kind', TraktErrorKind.rateLimited)
          .having((e) => e.retryAfter, 'espera', const Duration(seconds: 17))),
    );
  });

  test('una escritura por segundo', () async {
    await connect();
    final t0 = clock.value;
    const ref = TraktRef.movie(603, title: 'The Matrix', year: 1999);
    await Future.wait([
      client.scrobble('start', ref, 1),
      client.scrobble('pause', ref, 10),
      client.scrobble('pause', ref, 20),
    ]);
    expect(clock.value.difference(t0), const Duration(seconds: 2));
  });

  test('lee todas las páginas', () async {
    await connect();
    server.pageSize = 10;
    for (var i = 1; i <= 35; i++) {
      server.addPlay(i);
      server.addPlay(500 + i, season: 1, number: 2);
    }
    expect((await client.watchedMovies()).length, 35);
    final shows = await client.watchedShows();
    expect(shows.length, 35);
    expect(shows.first.episodes.keys.single, (1, 2));
  });

  test('scrobble de episodio y visto por encima del 80 %', () async {
    await connect();
    const ref = TraktRef.episode(1399, 1, 3);
    expect(await client.scrobble('pause', ref, 50), isNull);
    expect(server.playback['e:1399:1:3']!.$1, 50);
    expect(await client.scrobble('stop', ref, 96), server.plays.single.id);
    expect(server.playback, isEmpty);
    // El id del episodio se pregunta una vez.
    expect(server.log.where((l) => l.startsWith('GET /search')).length, 1);
    await expectLater(
        client.scrobble('stop', ref, 96), fails(TraktErrorKind.conflict));
    server.unknown.add(777);
    await expectLater(
      client.scrobble('pause', const TraktRef.episode(777, 1, 1), 50),
      fails(TraktErrorKind.notFound),
    );
  });

  test('lote de historial agrupa episodios y devuelve los no encontrados',
      () async {
    await connect();
    server.unknown.addAll([999, 888]);
    server.unknownEpisodes.add('e:1399:1:9');
    final at = clock.value;
    final r = await client.addHistory([
      (const TraktRef.movie(603), at),
      (const TraktRef.movie(999), at),
      (const TraktRef.episode(1399, 1, 1), at),
      (const TraktRef.episode(1399, 1, 2), at),
      (const TraktRef.episode(888, 2, 1), at),
      (const TraktRef.episode(1399, 1, 9), at),
    ]);
    expect(r.added, 3);
    expect(r.notFound, {'m:999', 'e:888:2:1', 'e:1399:1:9'});
    expect(server.plays.map((p) => p.key),
        ['m:603', 'e:1399:1:1', 'e:1399:1:2']);
  });

  group('configuración', () {
    tearDown(() {
      TraktConfig.debugClientId = null;
      TraktConfig.debugQa = null;
    });

    test('sin identificador no está configurado; el propio manda', () async {
      SharedPreferences.setMockInitialValues({});
      expect((await TraktConfig.load()).isConfigured, isFalse);
      TraktConfig.debugClientId = 'proyecto';
      expect((await TraktConfig.load()).clientId, 'proyecto');
      SharedPreferences.setMockInitialValues(
          {'trakt_client_id_custom': ' mio '});
      expect((await TraktConfig.load()).clientId, 'mio');
    });

    test('qa_base_trakt solo cuenta en compilaciones QA', () async {
      SharedPreferences.setMockInitialValues(
          {'qa_base_trakt': 'http://127.0.0.1:8798/'});
      expect((await TraktConfig.load()).apiBase, 'https://api.trakt.tv');
      TraktConfig.debugQa = true;
      final c = await TraktConfig.load();
      expect(c.clientId, 'qa');
      expect(c.apiBase, 'http://127.0.0.1:8798');
      expect(c.authBase, 'http://127.0.0.1:8798');
    });
  });
}
