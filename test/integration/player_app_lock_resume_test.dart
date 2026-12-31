// INICIO → volver con el PIN de la app: el vídeo espera y sigue donde iba. Con el
// PlayerWidget y libmpv de verdad.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:media_kit/media_kit.dart' show MediaKit, NativePlayer, Player;
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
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

  testWidgets('al volver bloqueado espera al PIN y sigue donde estaba',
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
    final item = ContentItem(_clip(), 'Película', '', ContentType.vod);
    await UserPreferences.setVideoDecoder('software');
    await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: PlayerWidget(contentItem: item, queue: [item]))));
    Duration at() => handler.current?.state.position ?? Duration.zero;
    bool playing() => handler.current?.state.playing ?? false;
    Future<void> go(List<AppLifecycleState> states) async {
      for (final s in states) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await pumpReal(tester, cycles: 6, ms: 100);
    }

    const away = [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ];
    const back = [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ];
    // Con «Preparando…» ya fuera: al irse da la orden de reproducir, y esa podía
    // llegar justo al salir.
    await pumpUntil(
        tester,
        () =>
            playing() &&
            at() > const Duration(seconds: 1) &&
            find.byKey(const ValueKey('preparing')).evaluate().isEmpty);
    await pumpReal(tester, cycles: 3, ms: 100);

    // Como `SettingsAppFrame` con el plazo vencido.
    AppLock.attach(() async {
      AppLock.set(true);
      EventBus().emit('player_pause', true);
    });
    final player = handler.current!;
    final starts = <bool>[];
    final sub = player.stream.playing.listen(starts.add);
    addTearDown(sub.cancel);
    await go(away);
    final left = at();
    unawaited(AppLock.check());
    await go(back);
    // Se va otra vez sin dar el PIN y vuelve: no se apunta dos veces.
    await go(away);
    await go(back);
    expect(playing(), isFalse);
    expect(starts, isNot(contains(true)), reason: 'ni un instante bajo el PIN');
    expect(at(), left);

    AppLock.set(false);
    await pumpUntil(tester, () => playing() && at() > left);
    expect(handler.current, same(player), reason: 'sin abrirlo de nuevo');
    expect(at(), greaterThan(left));
    expect(at() - left, lessThan(const Duration(seconds: 10)));
    await disposePlayerCleanly(tester);
  }, timeout: const Timeout(Duration(seconds: 90)));
}
