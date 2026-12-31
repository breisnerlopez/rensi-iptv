// El reproductor (pantalla antigua, bajo el puente de texto) en el lienzo real
// de la TV: sin desbordes ni texto ilegible. Con libmpv de verdad; opcional:
//   flutter test --dart-define=RENSI_TESTCLIP=/ruta/clip.mp4 test/design/tv_player_test.dart
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState, Playlist;
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/utils/audio_handler.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import '../integration/harness.dart';
import '../integration/player_e2e_support.dart';

const String _clip = String.fromEnvironment('RENSI_TESTCLIP');

void main() {
  setUpAll(() async {
    await loadFonts();
    MediaKit.ensureInitialized();
  });
  setUp(() => setUpHarness());
  tearDown(() async {
    RensiDisplay.instance.debugSet();
    await tearDownHarness();
  });

  testWidgets('barra, información y panel de opciones a 960×540 y ×1,3',
      (tester) async {
    if (_clip.isEmpty) {
      markTestSkipped('RENSI_TESTCLIP no definido');
      return;
    }
    installPlayerPluginFakes(tester);
    if (!GetIt.instance.isRegistered<MyAudioHandler>()) {
      GetIt.instance.registerSingleton<MyAudioHandler>(MyAudioHandler());
    }
    PlayerState.showVideoSettings = false;
    AppState.currentPlaylist = Playlist(
        id: 'm',
        name: 'M',
        type: PlaylistType.m3u,
        createdAt: DateTime(2026, 1, 1));
    await UserPreferences.setVideoDecoder('software');
    RensiDisplay.instance.debugSet(tvTextScale: 1.3);

    final a = liveItem(_clip, 'Un canal con un nombre bastante largo de verdad');
    final b = liveItem(_clip, 'Canal B');
    await pumpScreen(
      tester,
      Scaffold(body: PlayerWidget(contentItem: a, queue: [a, b])),
      size: const Size(960, 540),
      locale: const Locale('de'),
    );
    await pumpUntil(
        tester,
        () =>
            // ignore: avoid_dynamic_calls
            (tester.state(find.byType(PlayerWidget)) as dynamic).isLoading ==
            false);
    remoteFocus(tester)!.focusNode!.requestFocus();
    await tester.pump();

    final problems = <String>[];
    var texts = 0;
    Future<void> check(String step) async {
      await pumpReal(tester, cycles: 6, ms: 150);
      final error = tester.takeException();
      if (error != null) problems.add('$step: $error');
      for (final e in find.byType(RichText).evaluate()) {
        final p = e.renderObject! as RenderParagraph;
        final style = p.text.style;
        final text = p.text.toPlainText();
        if (!p.hasSize || p.size.isEmpty || style?.fontSize == null) continue;
        if (style!.fontFamily == 'MaterialIcons' || text.trim().isEmpty) {
          continue;
        }
        texts++;
        final size = p.textScaler.scale(style.fontSize!);
        if (size < 12) problems.add('$step: «$text» $size');
      }
    }

    await check('al abrir');
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await check('OK');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await check('ABAJO');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await check('ATRÁS');
    remoteFocus(tester)?.focusNode?.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await check('panel de audio y subtítulos');
    expect(PlayerState.showVideoSettings, isTrue);
    await disposePlayerCleanly(tester);

    expect(texts, greaterThan(5), reason: 'no se midió ningún texto');
    expect(problems, isEmpty, reason: problems.join('\n'));
  }, timeout: const Timeout(Duration(seconds: 120)));
}
