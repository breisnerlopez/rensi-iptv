// El remapeo sobre el PlayerWidget REAL con libmpv real, sin declarar contexto:
// comprueba que se deduce del árbol (vídeo limpio, panel abierto).
//
// Opcional, como player_remote_e2e_test: --dart-define=RENSI_TESTCLIP=/ruta.mp4
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState, Playlist;
import 'package:rensi_iptv/input/input.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/utils/audio_handler.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import '../input/support.dart';
import 'harness.dart';
import 'player_e2e_support.dart';

const String _kClip = String.fromEnvironment('RENSI_TESTCLIP');

void main() {
  setUpAll(MediaKit.ensureInitialized);
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  testWidgets('remapeo sobre el reproductor real', (tester) async {
    if (_kClip.isEmpty) {
      markTestSkipped('RENSI_TESTCLIP no definido — se omite E2E real');
      return;
    }
    installPlayerPluginFakes(tester);
    if (!GetIt.instance.isRegistered<MyAudioHandler>()) {
      GetIt.instance.registerSingleton<MyAudioHandler>(MyAudioHandler());
    }
    await setUpRemote();
    RemoteKeyInterceptor.instance.install();
    addTearDown(RemoteKeyInterceptor.instance.uninstall);
    PlayerState.showVideoSettings = false;
    AppState.currentPlaylist = Playlist(
      id: 'm',
      name: 'M',
      type: PlaylistType.m3u,
      createdAt: DateTime(2026, 1, 1),
    );
    await UserPreferences.setVideoDecoder('software');
    final a = liveItem(_kClip, 'Canal A');
    final b = liveItem(_kClip, 'Canal B');
    await tester.pumpWidget(
        remoteApp(Scaffold(body: PlayerWidget(contentItem: a, queue: [a, b]))));
    await pumpUntil(tester, () {
      final s = tester.state(find.byType(PlayerWidget)) as dynamic;
      // ignore: avoid_dynamic_calls
      return s.isLoading == false;
    });
    remoteFocus(tester)!.focusNode!.requestFocus();
    await tester.pump();

    final info = RemoteContextInfo.current();
    expect(info.context, RemoteContext.livePlayer);
    expect(info.onControls, isFalse);

    final store = RemoteBindingsStore.instance;
    const live = RemoteContext.livePlayer;

    // ARRIBA ignorada: el canal no cambia…
    store.assign(live, RemoteKeys.up, KeyPress.short, RensiAction.none);
    await tester.tapKey(RemoteKeys.up);
    await tester.pump(const Duration(milliseconds: 400));
    await pumpReal(tester, cycles: 4, ms: 150);
    expect(PlayerState.currentContent?.name, 'Canal A');

    // …y el botón Netflix, sí.
    store.assign(live, RemoteKeys.netflix, KeyPress.short,
        RensiAction.channelUp);
    await tester.tapKey(RemoteKeys.netflix);
    await tester.pump(const Duration(milliseconds: 400));
    await pumpReal(tester, cycles: 6, ms: 150);
    expect(PlayerState.currentContent?.name, 'Canal B');

    // Estrella → Opciones: abre el panel.
    store.assign(live, RemoteKeys.star, KeyPress.short,
        RensiAction.showOptions);
    await tester.tapKey(RemoteKeys.star);
    await pumpReal(tester, cycles: 6, ms: 150);
    expect(PlayerState.showVideoSettings, isTrue);
    // Con el panel abierto, lo cambiado para el vídeo limpio no estorba.
    final open = RemoteContextInfo.current();
    expect(open.onControls || open.context == RemoteContext.navigation, isTrue);

    await tester.tapKey(RemoteKeys.back);
    await pumpReal(tester, cycles: 6, ms: 150);
    expect(PlayerState.showVideoSettings, isFalse);

    await disposePlayerCleanly(tester);
  }, timeout: const Timeout(Duration(seconds: 90)));
}
