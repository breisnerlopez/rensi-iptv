import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState, Playlist;
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/utils/audio_handler.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import 'harness.dart';
import 'player_e2e_support.dart';

// Con el libmpv de verdad: un proveedor que rechaza todo (403, el límite de
// conexiones) no puede hacer que el reproductor recorra la serie.
void main() {
  setUpAll(() async {
    await loadFonts();
    MediaKit.ensureInitialized();
  });
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  testWidgets('rechazo del proveedor: se queda en el episodio y da error',
      (tester) async {
    installPlayerPluginFakes(tester);
    if (!GetIt.instance.isRegistered<MyAudioHandler>()) {
      GetIt.instance.registerSingleton<MyAudioHandler>(MyAudioHandler());
    }
    AppState.currentPlaylist = Playlist(
      id: 'm',
      name: 'M',
      type: PlaylistType.m3u,
      createdAt: DateTime(2026, 1, 1),
    );
    final asked = <String>[];
    final agents = <String?>{};
    final server = (await tester.runAsync(
        () => HttpServer.bind(InternetAddress.loopbackIPv4, 0)))!;
    server.listen((r) {
      asked.add(r.uri.path);
      agents.add(r.headers.value('user-agent'));
      r.response.statusCode = HttpStatus.forbidden;
      r.response.close();
    });
    addTearDown(() => server.close(force: true));
    final queue = [
      for (var i = 1; i <= 5; i++)
        ContentItem('http://127.0.0.1:${server.port}/ep$i.mkv', 'Episodio $i',
            '', ContentType.series, season: 1),
    ];

    await tester.pumpWidget(MaterialApp(
      locale: const Locale('es'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: PlayerWidget(contentItem: queue[1], queue: queue)),
    ));
    final state = tester.state(find.byType(PlayerWidget)) as dynamic;
    await pumpUntil(tester, () => asked.isNotEmpty);
    // El reloj simulado va al paso del real, que es el de libmpv: adelantado, el
    // reintento de 1 s se cruza con una parada que aún está en marcha.
    for (var i = 0; i < 300; i++) {
      // ignore: avoid_dynamic_calls
      if (state.hasError == true) break;
      // ignore: avoid_dynamic_calls
      expect(state.contentItem.name, 'Episodio 2');
      await tester.pump(const Duration(milliseconds: 250));
      await pumpReal(tester, cycles: 2, ms: 150);
    }
    expect(agents, {'libmpv'},
        reason: 'si hay otro, mpv ha lanzado el yt-dlp de esta máquina, que '
            'pide por su cuenta y retrasa el error (docs/CI.md)');
    // ignore: avoid_dynamic_calls
    expect(state.hasError, isTrue, reason: 'el rechazo tiene que verse');
    // ignore: avoid_dynamic_calls
    expect(state.contentItem.name, 'Episodio 2');
    expect(find.text('Intentar de nuevo'), findsOneWidget);

    debugPrint('peticiones: $asked');
    Iterable<String> own() => asked.where((p) => p == '/ep2.mkv');
    // flutter_test contesta 400 a la app cuando pregunta por el código.
    expect(own(), hasLength(5), reason: 'la apertura y cuatro reintentos');
    await tester.pump(const Duration(seconds: 40));
    await pumpReal(tester, cycles: 4);
    expect(own(), hasLength(5), reason: 'y ahí se para');
    // mpv puede pedir el siguiente antes de que se le pare, pero no pasa de él.
    expect(asked.toSet().difference({'/ep2.mkv', '/ep3.mkv'}), isEmpty);
    await disposePlayerCleanly(tester);
  }, timeout: const Timeout(Duration(seconds: 180)));
}
