// El PIN de la app frente a las órdenes de reproducir que llegan de fuera, con el
// PlayerWidget y libmpv de verdad.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_service/audio_service.dart' show AudioProcessingState;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:media_kit/media_kit.dart' show MediaKit, Player;
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/utils/audio_handler.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import 'harness.dart';
import 'player_e2e_support.dart';

/// Deja ver el reproductor que le da la pantalla.
class _Handler extends MyAudioHandler {
  Player? current;
  @override
  void setPlayer(Player? player) {
    current = player ?? current;
    super.setPlayer(player);
  }
}

/// Cinco minutos de vídeo gris de 16×16, sin depender de un archivo de fuera.
String _clip() {
  final dir = Directory.systemTemp.createTempSync('rensi_clip');
  addTearDown(() => dir.deleteSync(recursive: true));
  final out = BytesBuilder()
    ..add(ascii.encode('YUV4MPEG2 W16 H16 F1:1 Ip A1:1 C420jpeg\n'));
  final frame = Uint8List(16 * 16 * 3 ~/ 2)..fillRange(0, 16 * 16 * 3 ~/ 2, 128);
  for (var i = 0; i < 300; i++) {
    out
      ..add(ascii.encode('FRAME\n'))
      ..add(frame);
  }
  final file = File('${dir.path}/gris.y4m')..writeAsBytesSync(out.takeBytes());
  return file.path;
}

void main() {
  setUpAll(() async {
    await loadFonts();
    MediaKit.ensureInitialized();
  });
  setUp(() => setUpHarness());
  tearDown(() async {
    AppLock.detach();
    AppLock.set(false);
    await tearDownHarness();
  });

  testWidgets('con la app bloqueada ninguna orden devuelve el sonido',
      (tester) async {
    installPlayerPluginFakes(tester);
    final handler = _Handler();
    GetIt.instance.registerSingleton<MyAudioHandler>(handler);
    AppState.currentPlaylist = Playlist(
      id: 'm',
      name: 'M',
      type: PlaylistType.m3u,
      createdAt: DateTime(2026),
    );
    final item = liveItem(_clip(), 'Canal');
    await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: PlayerWidget(contentItem: item, queue: [item]))));
    bool playing() => handler.current?.state.playing ?? false;
    bool published() => handler.playbackState.value.controls.isNotEmpty;
    Future<void> order(void Function() send) async {
      send();
      await pumpReal(tester, cycles: 4, ms: 100);
    }

    await pumpUntil(tester, playing);
    await order(handler.play);
    expect(playing(), isTrue);
    expect(published(), isTrue);

    // Como `SettingsAppFrame`: bloquea y pide la pausa.
    await order(() {
      AppLock.set(true);
      EventBus().emit('player_pause', null);
    });
    expect(playing(), isFalse);
    expect(published(), isFalse, reason: 'sin sesión multimedia');
    expect(handler.playbackState.value.processingState,
        AudioProcessingState.idle);

    for (final (name, send) in <(String, void Function())>[
      ('tecla multimedia', handler.play),
      ('siguiente', handler.skipToNext),
      ('un arranque interno', () => unawaited(handler.current!.play())),
    ]) {
      await order(send);
      expect(playing(), isFalse, reason: name);
      expect(published(), isFalse, reason: name);
    }

    await order(() => AppLock.set(false));
    expect(published(), isTrue, reason: 'vuelve con el PIN');
    await order(handler.play);
    expect(playing(), isTrue);
    await order(handler.pause);

    // Detrás y con el plazo vencido, aunque nadie lo haya mirado aún.
    AppLock.attach(() async => AppLock.set(true));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await order(handler.play);
    expect(AppLock.locked.value, isTrue);
    expect(playing(), isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await disposePlayerCleanly(tester);
  }, timeout: const Timeout(Duration(seconds: 90)));
}
