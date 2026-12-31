// Los controles de TV sobre el Player REAL (libmpv): que las órdenes lleguen al
// motor y que lo que enseñan salga de él. Opcional, como los demás e2e:
//   flutter test --dart-define=RENSI_TESTCLIP=/ruta/clip.mp4 <este archivo>
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState, Playlist;
import 'package:rensi_iptv/design/design.dart' show RensiButton;
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/utils/audio_handler.dart';
import 'package:rensi_iptv/widgets/player/controls/media_kit_controls_delegate.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_player_controls.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import 'harness.dart';
import 'player_e2e_support.dart';

const String _kClip = String.fromEnvironment('RENSI_TESTCLIP');

void main() {
  setUpAll(() async {
    await loadFonts();
    MediaKit.ensureInitialized();
  });
  setUp(() => setUpHarness(tv: true));
  tearDown(tearDownHarness);

  testWidgets('pausa, salto, retardo e información sobre libmpv', (tester) async {
    if (_kClip.isEmpty) {
      markTestSkipped('RENSI_TESTCLIP no definido — se omite E2E real');
      return;
    }
    tester.view
      ..physicalSize = const Size(1920, 1080)
      ..devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    installPlayerPluginFakes(tester);
    if (!GetIt.instance.isRegistered<MyAudioHandler>()) {
      GetIt.instance.registerSingleton<MyAudioHandler>(MyAudioHandler());
    }
    AppState.currentPlaylist = Playlist(
        id: 'm', name: 'M', type: PlaylistType.m3u, createdAt: DateTime(2026));
    await UserPreferences.setVideoDecoder('software');

    await tester.pumpWidget(MaterialApp(
      locale: const Locale('es'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
          body: PlayerWidget(
              contentItem: ContentItem(_kClip, 'Clip', '', ContentType.vod))),
    ));
    await pumpUntil(tester, () => tester.any(find.byType(TvPlayerControls)));
    final c = tester
        .widget<TvPlayerControls>(find.byType(TvPlayerControls))
        .controller;
    final d = c.delegate as MediaKitControlsDelegate;
    await pumpUntil(tester, () => d.progress.value.duration > Duration.zero);
    // Sin tarjeta de sonido: la salida nula de mpv respeta el reloj (la de ALSA
    // deja correr el vídeo a toda velocidad hasta el final).
    final native = d.player.platform! as NativePlayer;
    await tester.runAsync(() => native.setProperty('ao', 'null'));
    // El velo de arranque manda hasta que hay colchón: «Reproducir ahora».
    final now = find.widgetWithText(RensiButton, 'Reproducir ahora');
    if (tester.any(now)) tester.widget<RensiButton>(now).onPressed!();
    await pumpUntil(tester, () => d.player.state.playing);
    remoteFocus(tester)!.focusNode!.requestFocus();
    await tester.pump();

    // OK pausa el motor y la pantalla lo sabe.
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await pumpUntil(tester, () => !d.player.state.playing);
    expect(d.snapshot.value.paused, isTrue);
    expect(find.byKey(const ValueKey('player_layer_transport')), findsOneWidget);

    // Un salto de 20 s con OK llega a su sitio y sigue en pausa.
    final from = d.player.state.position;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await pumpUntil(
        tester,
        () =>
            (d.player.state.position - from - const Duration(seconds: 20)).abs() <
            const Duration(seconds: 3));
    expect((d.player.state.position - from).inSeconds, closeTo(20, 3));
    expect(d.player.state.playing, isFalse);

    // Las propiedades de mpv que usa la capa existen y se aplican.
    Future<String> prop(String name) async =>
        (await tester.runAsync(() => native.getProperty(name)))!;
    d.setAudioDelay(const Duration(milliseconds: 150));
    d.setSubtitleDelay(const Duration(milliseconds: -250));
    await pumpReal(tester, cycles: 4, ms: 100);
    expect(double.parse(await prop('audio-delay')), closeTo(0.15, 0.001));
    expect(double.parse(await prop('sub-delay')), closeTo(-0.25, 0.001));
    // Película: nunca encadena con el siguiente elemento de la lista.
    expect(await prop('keep-open'), 'always');

    final info = (await tester.runAsync(d.streamInfo))!;
    // La textura de prueba deja a mpv sin pista de vídeo (`vid=no`): aquí solo se
    // comprueba lo demás; los datos de vídeo se ven en la TV.
    expect(info.audioCodec, isNotEmpty);
    expect(info.audioChannels, greaterThan(0));
    expect(info.sampleRate, greaterThan(0));
    expect(info.container, isNotEmpty);
    expect(info.bufferSeconds, greaterThan(0));
    // Con «Auto», la ficha sabe qué pista eligió el motor.
    expect(d.snapshot.value.resolvedAudioId, '1');

    // Un subtítulo propio (archivo, dirección o búsqueda) se queda puesto: el
    // aviso de pistas nuevas que provoca no lo devuelve a «Desactivados».
    d.loadSubtitleData('1\n00:00:00,000 --> 00:01:00,000\nHola\n');
    await pumpReal(tester, cycles: 15, ms: 100);
    expect(await prop('sid'), isNot('no'));
    expect(d.snapshot.value.subtitleTrackId, isNot('no'));
    d.selectSubtitle('no');
    await pumpReal(tester, cycles: 6, ms: 100);
    expect(await prop('sid'), 'no');

    await disposePlayerCleanly(tester);
  }, timeout: const Timeout(Duration(seconds: 90)));
}
