// El PIN de la app frente a las órdenes de reproducir que llegan de fuera, con el
// PlayerWidget y libmpv de verdad.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_service/audio_service.dart' show AudioProcessingState;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:media_kit/media_kit.dart' show MediaKit, NativePlayer, Player;
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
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
    // El banco no tiene tarjeta de sonido.
    if (player?.platform case final NativePlayer native) {
      unawaited(native.setProperty('ao', 'null'));
    }
    super.setPlayer(player);
  }
}

/// Cinco minutos de silencio, sin depender de un archivo de fuera.
String _clip() {
  const rate = 8000, seconds = 300, size = rate * seconds;
  final dir = Directory.systemTemp.createTempSync('rensi_clip');
  addTearDown(() => dir.deleteSync(recursive: true));
  final wav = ByteData(44 + size);
  void text(int at, String v) {
    for (var i = 0; i < v.length; i++) {
      wav.setUint8(at + i, v.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  wav.setUint32(4, 36 + size, Endian.little);
  text(8, 'WAVEfmt ');
  wav.setUint32(16, 16, Endian.little);
  wav.setUint16(20, 1, Endian.little); // PCM
  wav.setUint16(22, 1, Endian.little);
  wav.setUint32(24, rate, Endian.little);
  wav.setUint32(28, rate, Endian.little);
  wav.setUint16(32, 1, Endian.little);
  wav.setUint16(34, 8, Endian.little);
  text(36, 'data');
  wav.setUint32(40, size, Endian.little);
  final bytes = wav.buffer.asUint8List()..fillRange(44, 44 + size, 128);
  return (File('${dir.path}/silencio.wav')..writeAsBytesSync(bytes)).path;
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
    await UserPreferences.setVideoDecoder('software');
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

    // El directo se abre dos veces al empezar: hasta que avanza, no suena.
    await pumpUntil(
        tester,
        () =>
            playing() &&
            handler.current!.state.position > const Duration(milliseconds: 500));
    await order(handler.play);
    expect(playing(), isTrue);
    expect(published(), isTrue);

    // Como `SettingsAppFrame`: bloquea y pide la pausa.
    await order(() {
      AppLock.set(true);
      EventBus().emit('player_pause', true);
    });
    expect(playing(), isFalse);
    expect(published(), isFalse, reason: 'sin sesión multimedia');
    expect(handler.playbackState.value.processingState,
        AudioProcessingState.idle);

    for (final (name, send) in <(String, void Function())>[
      ('tecla multimedia', handler.play),
      ('siguiente', handler.skipToNext),
      ('un arranque interno', () => unawaited(handler.current!.play())),
      // Lo que hace el servicio de Android al quedarse sin sesión.
      ('parar', () => unawaited(handler.stop())),
    ]) {
      await order(send);
      expect(playing(), isFalse, reason: name);
      expect(published(), isFalse, reason: name);
    }

    expect(handler.current!.state.playlist.medias, isNotEmpty,
        reason: 'el vídeo sigue cargado');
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
