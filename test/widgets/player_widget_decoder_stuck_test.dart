// TV MediaTek con el decodificador bloqueado por un título anterior: hay que ver
// la pantalla de error, y su botón tiene que reiniciar la app.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState, Playlist;
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/direct_video_output.dart';
import 'package:rensi_iptv/utils/app_themes.dart';
import 'package:rensi_iptv/utils/audio_handler.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import '../integration/harness.dart';

void main() {
  setUpAll(() async {
    await loadFonts();
    MediaKit.ensureInitialized();
  });
  setUp(() => setUpHarness(tv: true));
  tearDown(() {
    DirectVideoOutput.debugStuck = false;
    tearDownHarness();
  });

  testWidgets('muestra el error y "Intentar de Nuevo" reinicia la app',
      (tester) async {
    const channel = MethodChannel('info.breisner.rensi.iptv/pip');
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'isTelevision' => true,
        'socIds' => <String>['mt5896', 'his9618', 'merak'],
        _ => null,
      };
    });
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]));
    await ResponsiveHelper.initTelevisionFlag();
    if (!GetIt.instance.isRegistered<MyAudioHandler>()) {
      GetIt.instance.registerSingleton<MyAudioHandler>(MyAudioHandler());
    }
    AppState.currentPlaylist = Playlist(
        id: 'm',
        name: 'M',
        type: PlaylistType.m3u,
        createdAt: DateTime(2026, 1, 1));
    DirectVideoOutput.debugStuck = true;

    const url = 'http://127.0.0.1:1/x.ts';
    final item = ContentItem(url, 'Canal', '', ContentType.liveStream,
        liveStream: LiveStream(
            streamId: url,
            name: 'Canal',
            streamIcon: '',
            categoryId: 'c',
            epgChannelId: 'e',
            playlistId: 'm'));
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('es'),
      theme: AppThemes.darkTheme,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: PlayerWidget(contentItem: item)),
    ));
    final button = find.text('Intentar de Nuevo');
    for (var i = 0; i < 40 && button.evaluate().isEmpty; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(button, findsOneWidget);

    // Foco en el botón: basta con OK en el mando.
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(calls, contains('restartApp'));

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump(const Duration(seconds: 1));
  });
}
