// EXTREMO A EXTREMO con el PlayerWidget y libmpv REALES detrás del receptor de
// casting: un emisor real por 127.0.0.1 envía una cola de tres, la TV la abre,
// obedece, encadena sola y guarda el historial en su lista. El vídeo es un clip
// local servido por HTTP:
//   flutter test --dart-define=RENSI_TESTCLIP=/ruta/clip.mp4 <este archivo>
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState, Playlist;
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/cast/cast_history_link.dart';
import 'package:rensi_iptv/services/cast/cast_player_bridge.dart';
import 'package:rensi_iptv/services/cast/cast_protocol.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart';
import 'package:rensi_iptv/services/cast/cast_sender_channel.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/utils/audio_handler.dart';
import 'package:rensi_iptv/widgets/cast/cast_receiver_runtime.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import 'harness.dart';
import 'player_e2e_support.dart';

// Opcional, como los demás E2E del reproductor: ruta a un clip local corto.
const String _clip = String.fromEnvironment('RENSI_TESTCLIP');

/// Se entera del motor en cuanto nace, para dos cosas: sin tarjeta de sonido hace
/// falta la salida nula de mpv, que respeta el reloj; y registra el puente del
/// casting, como haría el reproductor con las líneas pedidas en el informe.
class _Audio extends MyAudioHandler {
  @override
  void setPlayer(Player? player) {
    super.setPlayer(player);
    if (player == null) return;
    (player.platform! as NativePlayer).setProperty('ao', 'null');
    CastPlayerBridge.attach(player);
  }
}

void main() {
  setUpAll(() async {
    await loadFonts();
    MediaKit.ensureInitialized();
  });
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  testWidgets('cola de tres con el reproductor real', (t) async {
    if (_clip.isEmpty) {
      markTestSkipped('RENSI_TESTCLIP no definido');
      return;
    }
    HttpOverrides.global = null;
    installPlayerPluginFakes(t);
    GetIt.instance.registerSingleton<MyAudioHandler>(_Audio());
    final nav = GlobalKey<NavigatorState>();
    final tv = CastReceiverRuntime(
        navigator: () => nav.currentState,
        advertise: false,
        useTls: false,
        preferredPort: 0);
    final size = File(_clip).lengthSync();
    final asked = <String>[];
    final states = <CastReceiverState>[];
    final ends = <CastItemEnd>[];
    late HttpServer web;
    late CastSenderChannel phone;

    await t.runAsync(() async {
      web = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      web.listen((r) async {
        asked.add(r.uri.path);
        final range = RegExp(r'bytes=(\d+)-').firstMatch(
            r.headers.value(HttpHeaders.rangeHeader) ?? '');
        final from = range == null ? 0 : int.parse(range[1]!);
        r.response
          ..statusCode = range == null ? 200 : 206
          ..headers.contentType = ContentType('video', 'mp4')
          ..headers.set(HttpHeaders.acceptRangesHeader, 'bytes')
          ..contentLength = size - from;
        if (range != null) {
          r.response.headers.set(HttpHeaders.contentRangeHeader,
              'bytes $from-${size - 1}/$size');
        }
        try {
          await r.response.addStream(File(_clip).openRead(from));
          await r.response.close();
        } catch (_) {/* el motor corta la descarga al saltar */}
      });
      await PlaylistService.savePlaylist(Playlist(
          id: 'lista-tv',
          name: 'Mía',
          type: PlaylistType.xtream,
          createdAt: DateTime(2026),
          url: 'http://127.0.0.1:${web.port}',
          username: 'u',
          password: 'p'));
      await tv.start();
    });

    await pumpScreen(t,
        Navigator(
          key: nav,
          onGenerateRoute: (_) => MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('INICIO'))),
        ));

    await t.runAsync(() async {
      phone = CastSenderChannel()
        ..localHello = CastHello(name: 'Pixel', deviceId: 'movil');
      phone.onState.listen((m) => states.add(CastReceiverState.fromJson(m)));
      phone.onItemEnd.listen((e) {
        ends.add(e);
        phone.ackItemEnd(e.key);
      });
      await phone.connect('127.0.0.1', tv.port);
      expect(await phone.pair(tv.pin), isTrue);
      await phone.sendQueueLoad(CastLoadSpec(
        contentType: 'series',
        url: 'http://127.0.0.1:${web.port}',
        username: 'u',
        password: 'p',
        deviceId: 'movil',
        seriesId: 'S',
        index: 0,
        queue: [
          for (var i = 1; i <= 3; i++)
            CastQueueItem(id: 'e$i', title: 'Episodio $i', ext: 'mp4')
        ],
      ));
    });

    bool at(String id, [int ms = 1]) =>
        states.isNotEmpty &&
        states.last.itemId == id &&
        states.last.posMs >= ms;

    await pumpUntil(t, () => at('e1', 1500), cycles: 120);
    expect(at('e1', 1500), isTrue, reason: 'suena el primero: $asked ${states.lastOrNull?.toJson()}');
    final dur = states.last.durMs;
    expect(dur, greaterThan(20000));
    expect(find.byType(PlayerWidget), findsOneWidget);
    expect(AppState.currentPlaylist?.id, 'lista-tv');

    // Pausa y búsqueda, desde el teléfono.
    phone.sendCommand(CmdType.pause);
    await pumpUntil(t, () => !states.last.playing);
    expect(states.last.playing, isFalse);
    phone.sendCommand(CmdType.play);
    await pumpUntil(t, () => states.last.playing);
    phone.sendCommand(CmdType.seek, {'ms': dur - 6000});
    await pumpUntil(t, () => at('e1', dur - 6000));
    expect(at('e1', dur - 6000), isTrue);

    // Termina y encadena SOLA.
    await pumpUntil(t, () => at('e2', 500), cycles: 80);
    expect(at('e2', 500), isTrue, reason: 'avanza: ${states.last.toJson()}');
    await pumpUntil(t, () => ends.isNotEmpty);
    expect(ends.single.item.id, 'e1');
    expect(ends.single.completed, isTrue);

    // Salto en la cola.
    phone.sendCommand(CmdType.jump, {'id': 'e3'});
    await pumpUntil(t, () => at('e3', 6500), cycles: 80);
    expect(at('e3', 6500), isTrue, reason: 'salta: ${states.last.toJson()}');
    expect(states.last.caps, contains(CastCap.subDelay));
    expect(find.byType(PlayerWidget), findsOneWidget);
    expect(asked.toSet(),
        containsAll([for (var i = 1; i <= 3; i++) '/series/u/p/e$i.mp4']));

    phone.sendCommand(CmdType.stop);
    await pumpUntil(t, () => find.byType(PlayerWidget).evaluate().isEmpty);
    expect(find.byType(PlayerWidget), findsNothing);
    expect(find.text('INICIO'), findsOneWidget);
    await pumpReal(t, cycles: 6);

    // El historial cae en la lista real, y solo en ella.
    await t.runAsync(() async {
      final svc = WatchHistoryService();
      final rows = {
        for (final h in await svc.getContinueWatching('lista-tv')) h.streamId
      };
      expect(rows, contains('e3'));
      expect(await svc.getContinueWatching(castHistoryPlaylistId('movil')),
          isEmpty);
      await phone.close();
      await tv.stop();
      await web.close(force: true);
    });
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 170)));
}
