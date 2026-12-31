// Recorre con una cuenta trampa cada sitio por el que un texto sale de la app:
// registros, errores en pantalla, informe de diagnóstico, sesión multimedia,
// avisos, tarjetas de Inicio, casting, descargas, «Abrir con» y copias.
import 'dart:convert';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:rensi_iptv/diagnostics/diagnostic_log.dart';
import 'package:rensi_iptv/diagnostics/diagnostic_report.dart';
import 'package:rensi_iptv/diagnostics/diagnostics_boot.dart';
import 'package:rensi_iptv/diagnostics/list_stats.dart';
import 'package:rensi_iptv/diagnostics/playback_recorder.dart';
import 'package:rensi_iptv/diagnostics/sensitive_mask.dart';
import 'package:rensi_iptv/diagnostics/system_bridge.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/api_configuration_model.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/navigation/mobile/share_title.dart';
import 'package:rensi_iptv/repositories/iptv_repository.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/services/cast/cast_protocol.dart';
import 'package:rensi_iptv/services/cast/cast_receiver_server.dart';
import 'package:rensi_iptv/services/cast/local_file_server.dart';
import 'package:rensi_iptv/services/downloads/direct_download_engine.dart';
import 'package:rensi_iptv/services/downloads/download_request.dart';
import 'package:rensi_iptv/services/external_player_service.dart';
import 'package:rensi_iptv/services/m3u_parser.dart';
import 'package:rensi_iptv/services/open_with_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/tv_home_service.dart';
import 'package:rensi_iptv/utils/audio_handler.dart';
import 'package:rensi_iptv/utils/player_error_handler.dart';
import 'package:rensi_iptv/widgets/playlist_states.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/download_harness.dart';
import '../services/backup/backup_env.dart';
import 'trap.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() => AppState.currentPlaylist = null);

  test('la trampa funciona: el texto sin tachar se detecta', () {
    for (final error in trapErrors) {
      expect(
        () => expectNoLeak(error, 'crudo'),
        throwsA(isA<TestFailure>()),
        reason: error,
      );
    }
  });

  group('registro', () {
    late Directory dir;
    late DiagnosticLog log;
    final printed = <String>[];
    late final flutterBefore = FlutterError.onError;
    late final platformBefore = PlatformDispatcher.instance.onError;
    late DebugPrintCallback printBefore;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('rensi_trampa');
      log = DiagnosticLog()..attach(dir);
      printed.clear();
      flutterBefore;
      platformBefore;
      printBefore = debugPrint;
      // Lo que llegaría a logcat, después del filtro de la app.
      debugPrint = (m, {wrapWidth}) => printed.add('$m');
      FlutterError.onError = (d) => debugPrint(d.exceptionAsString());
      PlatformDispatcher.instance.onError = (e, _) {
        debugPrint('Uncaught: $e');
        return true;
      };
      DiagnosticsBoot.captureErrors(log);
    });

    tearDown(() {
      debugPrint = printBefore;
      FlutterError.onError = flutterBefore;
      PlatformDispatcher.instance.onError = platformBefore;
      DiagnosticsBoot.debugReset();
      dir.deleteSync(recursive: true);
    });

    // Sin lista activa: en el aislado que lee la lista M3U tampoco la hay.
    test('logcat, memoria y disco, sin saber qué lista está activa', () {
      for (final error in trapErrors) {
        debugPrint('alguien se olvidó de tachar: $error');
        FlutterError.onError!(FlutterErrorDetails(exception: error));
        PlatformDispatcher.instance.onError!(error, StackTrace.current);
        log.warning('player', error);
      }
      expect(printed, hasLength(trapErrors.length * 3));
      for (final line in printed) {
        expectNoLeak(line, 'logcat');
      }
      expect(log.entries.length, greaterThan(trapErrors.length));
      for (final e in log.entries) {
        expectNoLeak(e.toText(), 'registro');
      }
      log.detach();
      final files = dir.listSync().whereType<File>().toList();
      expect(files, isNotEmpty);
      for (final f in files) {
        expectNoLeak(f.path, 'nombre de archivo');
        expectNoLeak(f.readAsStringSync(), 'registro en disco');
      }
    });

    test('un panel que corta: lo que escribe quien habla con él', () async {
      final env = BackupEnv();
      await env.setUp();
      addTearDown(env.tearDown);
      HttpOverrides.global = null;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var asked = 0;
      server.listen((r) async {
        asked++;
        expect(r.uri.query, contains(trapUser), reason: 'la cuenta viaja');
        // Media respuesta y se cuelga: `HttpException … uri = …`.
        (await r.response.detachSocket(writeHeaders: false))
          ..write('HTTP/1.1 200 OK\r\ncontent-length: 900\r\n\r\n[')
          ..destroy();
      });
      final base = 'http://127.0.0.1:${server.port}';
      final repository = IptvRepository(
        ApiConfig(baseUrl: base, username: trapUser, password: trapPass),
        'lista-1',
      );
      await repository.getLiveChannelsFromApi().then<void>(
        (_) {},
        onError: (Object e) => debugPrint('subió: $e'),
      );
      await repository
          .getVodInfo('1')
          .then<void>((_) {}, onError: (Object e) => debugPrint('subió: $e'));
      try {
        await M3uParser.parseUrl(
          'lista-1',
          '$base/get.php?username=$trapUser&password=${Uri.encodeQueryComponent(trapPass)}',
        );
        fail('debía fallar');
      } on M3uParseException catch (e) {
        expectNoLeak(e, 'M3uParseException');
        debugPrint('$e');
      }
      expect(asked, greaterThanOrEqualTo(3));
      expect(printed, isNotEmpty);
      for (final line in printed) {
        expectNoLeak(line, 'logcat');
      }
    });
  });

  test('una dirección que no vale se rechaza sin repetirla', () async {
    await expectLater(
      M3uParser.parseUrl('lista-1', trapUrl.replaceFirst('http:', 'gopher:')),
      throwsA(
        isA<M3uParseException>().having(
          (e) =>
              () => expectNoLeak(e, 'M3uParseException'),
          'texto',
          returnsNormally,
        ),
      ),
    );
  });

  group('en pantalla', () {
    test('errores del reproductor', () {
      for (final error in trapErrors) {
        final handler = PlayerErrorHandler();
        String? shown;
        // Con los reintentos agotados se enseña.
        handler.handleError(
          error.replaceFirst('Failed to open', 'No abre'),
          () {},
          (m) => shown = m,
        );
        expect(shown, isNotNull);
        expectNoLeak(shown, 'aviso del reproductor');
        handler.reset();
      }
    });

    testWidgets('error al cargar una lista', (tester) async {
      for (final error in trapErrors) {
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: PlaylistErrorState(error: error, onRetry: () {}),
            ),
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        final texts = tester.widgetList<Text>(find.byType(Text));
        expect(texts, isNotEmpty);
        for (final t in texts) {
          expectNoLeak(
            t.data ?? t.textSpan?.toPlainText(),
            'pantalla de error',
          );
        }
      }
    });
  });

  test('informe de diagnóstico e incidencia de GitHub', () async {
    await initializeDateFormatting('es');
    final loc = lookupAppLocalizations(const Locale('es'));
    final mask = SensitiveMask(salt: 'sal')
      ..learn(
        url: trapServer,
        username: trapUser,
        password: trapPass,
        name: trapPlaylist.name,
      );
    final report = DiagnosticReport(
      DiagnosticData(
        playback: PlaybackSummary(startedAt: DateTime(2026))
          ..props['file-format'] = trapUrl,
        lists: [
          for (final name in [trapPlaylist.name, trapM3u])
            ListStats(
              id: '1',
              name: name,
              type: PlaylistType.xtream,
              movies: 0,
              series: 0,
              channels: 0,
              status: 'Expired $trapUser',
            ),
        ],
        exits: [
          for (final e in trapErrors)
            ExitRecord(
              reason: 4,
              time: DateTime(2026),
              description: e,
              trace: e,
            ),
        ],
        nativeLog: trapErrors.join('\n'),
      ),
      loc,
      now: DateTime(2026, 1, 2),
    );
    final text = report.toText(
      mask,
      log: [
        for (final e in trapErrors)
          LogEntry(DateTime(2026), LogLevel.error, 'player', e),
      ],
    );
    expect(text, contains('player'));
    expectNoLeak(text, 'informe');
    expect(text, isNot(contains(trapHost)));
    expect(text, isNot(contains(trapPlaylist.name)));
    // El último error guardado va en la dirección del QR.
    final before = DiagnosticLog.instance.mask;
    DiagnosticLog.instance.mask = mask;
    addTearDown(() => DiagnosticLog.instance.mask = before);
    DiagnosticLog.instance.error('player', trapErrors.first);
    final issue = report.githubIssue(mask);
    expectNoLeak(Uri.decodeFull('$issue'), 'incidencia');
    expect('$issue', isNot(contains(trapHost)));
  });

  test('sesión multimedia: la lee cualquier app instalada', () async {
    final handler = MyAudioHandler();
    addTearDown(handler.dispose);
    String all(MediaItem i) =>
        '${i.id} ${i.title} ${i.album} ${i.artist} '
        '${i.artUri} ${i.extras} ${i.displayTitle} ${i.displaySubtitle}';
    for (final playlist in [trapPlaylist, null]) {
      AppState.currentPlaylist = playlist;
      await handler.setQueue([
        for (final url in [
          trapUrl,
          trapBareUrl,
          '$trapServer/$trapUser/$trapPass/pelicula.mkv',
        ])
          MediaItem(
            id: url, // en una lista M3U el identificador es la dirección
            title: 'Canal 1',
            artUri: Uri.parse('http://$trapUser:x@$trapHost/logo.png'),
            extras: {'url': url, 'startPosition': 0},
          ),
        MediaItem(id: '7', title: trapUrl),
      ]);
      expect(handler.queue.value, hasLength(4));
      expect(handler.queue.value.map((i) => i.id).toSet(), hasLength(4));
      for (final i in [...handler.queue.value, handler.mediaItem.value!]) {
        expectNoLeak(all(i), 'sesión multimedia');
      }
      handler.setCurrentMediaItem(
        title: 'Canal 1',
        artUri: 'http://$trapUser:x@$trapHost/a.png',
      );
      expectNoLeak(all(handler.mediaItem.value!), 'sesión multimedia');
    }
    AppState.currentPlaylist = trapPlaylist;
    await handler.setQueue([
      MediaItem(
        id: '9',
        title: 'Película',
        artUri: Uri.parse('$trapServer/images/$trapUser/a.jpg'),
      ),
      MediaItem(
        id: '10',
        title: 'Película',
        album: 'Lista',
        duration: const Duration(minutes: 90),
        artUri: Uri.parse('$trapServer/images/a.jpg'),
      ),
    ]);
    expect(handler.queue.value.first.artUri, isNull);
    // Lo inofensivo se queda: la notificación sigue teniendo carátula y título.
    final kept = handler.queue.value.last;
    expect(
      (kept.id, kept.title, kept.album, '${kept.artUri}', kept.duration),
      (
        '10', 'Película', 'Lista', '$trapServer/images/a.jpg',
        const Duration(minutes: 90), //
      ),
    );
  });

  test('Inicio de Android TV: tarjetas y su informe copiable', () async {
    final m3u = Playlist(
      id: 'lista-2',
      name: 'M3U',
      type: PlaylistType.m3u,
      url: trapM3u,
      createdAt: DateTime(2026),
    );
    final logo = 'https://$trapHost/images/$trapUser/$trapPass/logo.png';
    WatchHistory watched(Playlist p) => WatchHistory(
      playlistId: p.id,
      contentType: ContentType.vod,
      streamId: 'm1',
      lastWatched: DateTime(2026),
      title: 'Película',
      imagePath: logo,
      watchDuration: const Duration(minutes: 5),
      totalDuration: const Duration(minutes: 90),
    );
    final cards = [
      TvHomePayloads.m3u(
        M3uItem(
          id: 'i1',
          playlistId: m3u.id,
          url: trapUrl,
          name: 'Canal',
          tvgLogo: logo,
          contentType: ContentType.liveStream,
        ),
        m3u,
      ),
      TvHomePayloads.watchNextCard(watched(trapPlaylist), trapPlaylist),
      TvHomePayloads.watchNextCard(watched(m3u), m3u),
    ];
    for (final card in TvHomePayloads.withArt(cards, const {})) {
      expectNoLeak(jsonEncode(card), 'tarjeta de Inicio');
    }

    TvHomeService.instance.supportedForTest = true;
    addTearDown(() => TvHomeService.instance.supportedForTest = false);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(TvHomeService.channel, (call) async {
          return {
            'supported': true,
            'watchNext': [
              {'id': trapUrl, 'intentUri': trapM3u},
            ],
            trapUrl: 1,
            'lastError': trapErrors.first,
          };
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(TvHomeService.channel, null),
    );
    final report = await TvHomeService.instance.diagnostics();
    expect(report['watchNext'], isNotNull, reason: 'lo nativo está');
    expectNoLeak(report, 'informe de Inicio');
  });

  test('«Abrir con Rensi»: la pregunta dice a quién, no con qué cuenta', () {
    for (final url in [
      trapUrl,
      trapBareUrl,
      trapM3u,
      'http://$trapUser:${Uri.encodeComponent(trapPass)}@$trapHost:8080/a.mkv',
    ]) {
      final request = OpenWithRequest.tryParse({'uri': url})!;
      expect(request.host, '$trapHost:8080');
      expectNoLeak(
        '${request.host} ${request.title} ${request.safeTitle}',
        'pregunta de «Abrir con Rensi»',
      );
    }
  });

  test('compartir una película no lleva su dirección', () {
    final text = shareText(title: 'Película', year: 2020, series: false);
    expect(text, contains('themoviedb.org'));
    expectNoLeak(text, 'compartir');
  });

  group('descargas', () {
    late DownloadHarness h;
    setUp(() => (h = DownloadHarness()).install());
    tearDown(() => h.close());

    test('aviso, nombre de archivo y motivo del fallo', () async {
      await h.account('p', 5);
      await h.service.enqueueAll([
        h.movie('1', url: '$trapServer/movie/$trapUser/$trapPass/1.mkv'),
      ]);
      await h.settle();
      final job = h.engine.started.single;
      expect(job.url, contains(trapUser), reason: 'sin ella no descarga');
      expectNoLeak('${job.title} ${job.fileName} ${job.path}', 'descarga');
      final row = await h.row('1');
      expectNoLeak(
        '${row.title} ${row.error} ${row.filePath} ${row.taskId}',
        'fila de la descarga',
      );
    });

    test('una lista que trae la dirección como título o identificador',
        () async {
      await h.account('p', 5);
      for (final title in [trapUrl, '']) {
        await h.service.enqueueAll([
          DownloadRequest(
            contentId: '$title$trapUrl',
            contentType: 'vod',
            title: title,
            url: trapUrl,
            playlistId: 'p',
          ),
        ]);
        await h.settle();
        final job = h.engine.started.last;
        expectNoLeak('${job.title} ${job.path}', 'descarga');
      }
    });

    test('el error de red llega tachado', () {
      for (final error in trapErrors) {
        expectNoLeak(
          DirectDownloadEngine.failureOf(1, HttpException(error)).detail,
          'error de descarga',
        );
      }
    });
  });

  test('«Abrir con»: la dirección va solo al reproductor elegido', () {
    final intent = ExternalPlayerService.intentFor(trapUrl, title: 'Canal 1');
    expect(intent.data, contains(trapUser), reason: 'sin ella no reproduce');
    expect(intent.arguments, {'title': 'Canal 1'});
    expectNoLeak(
      '${intent.arguments} ${intent.action} ${intent.type}',
      'extras del intent',
    );
  });

  group('casting', () {
    test('la dirección de un archivo enviado no dice cuál es', () async {
      final dir = Directory.systemTemp.createTempSync('rensi_trampa');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/$trapUser $trapPass.mkv')
        ..writeAsStringSync('x');
      final server = LocalFileServer();
      addTearDown(server.stop);
      try {
        expectNoLeak(await server.serve(file.path), 'URL del casting');
      } on StateError {
        markTestSkipped('máquina sin red local');
      }
    });

    test('un envío que falla no devuelve lo que llevaba', () async {
      HttpOverrides.global = null;
      final tv = CastReceiverServer(deviceName: 'Salón', pin: '123456');
      addTearDown(() async {
        await tv.stop();
        tv.dispose();
      });
      final port = await tv.startServer();
      final socket = await WebSocket.connect('ws://127.0.0.1:$port');
      addTearDown(socket.close);
      final answers = <String>[];
      final subscription = socket.listen((m) => answers.add('$m'));
      addTearDown(subscription.cancel);
      // No es JSON: el error de Dart cita el texto entero.
      socket.add('{"t":"load","url":"$trapUrl",');
      for (var i = 0; i < 100 && answers.length < 2; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(answers, hasLength(2), reason: 'reto y error');
      expect(jsonDecode(answers.last), containsPair('t', MsgType.error));
      expectNoLeak(answers, 'respuesta de la TV');
    });
  });

  group('copia', () {
    final env = BackupEnv();
    setUp(() async {
      await env.setUp();
      SharedPreferences.setMockInitialValues({
        'epg_sources': jsonEncode([
          {'id': 'propia', 'url': trapM3u.replaceFirst('get.php', 'xmltv.php')},
        ]),
      });
      FlutterSecureStorage.setMockInitialValues({
        'parental.pin': '${base64Encode([1, 2])}:${base64Encode(List.filled(32, 3))}',
        'trakt.tokens': 'token-de-trakt-trampa',
        'drive.tokens.drive': 'token-de-drive-trampa',
      });
      await PlaylistService.savePlaylist(trapPlaylist);
    });
    tearDown(env.tearDown);

    test(
      'sin secretos: ni cuenta, ni sesiones, ni PIN, ni en el nombre',
      () async {
        for (final settingsOnly in [false, true]) {
          final bytes = await BackupService.exportBackupBytes(
            includeSecrets: false,
            settingsOnly: settingsOnly,
          );
          final file = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
          expectNoLeak({...file}..remove('payload'), 'cabecera de la copia');
          final plain = utf8.decode(
            gzip.decode(base64.decode(file['payload'] as String)),
          );
          expect(plain, contains('settings'));
          expectNoLeak(plain, 'copia sin secretos');
          for (final secret in [
            'parental.pin',
            'de-trakt-trampa',
            'de-drive-trampa',
          ]) {
            expect(plain, isNot(contains(secret)));
          }
        }
        expectNoLeak(
          await BackupService.suggestedFileName(),
          'nombre de la copia',
        );
      },
    );

    test('la base de datos guarda la lista sin su cuenta', () async {
      final rows = await env.db.select(env.db.playlists).get();
      expect(rows, hasLength(1));
      expectNoLeak(rows, 'tabla de listas');
      final prefs = await SharedPreferences.getInstance();
      for (final k in prefs.getKeys().where((k) => k != 'epg_sources')) {
        expectNoLeak(prefs.get(k), 'preferencia $k');
      }
    });
  });
}
