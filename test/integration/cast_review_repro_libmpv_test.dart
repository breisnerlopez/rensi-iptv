// ignore_for_file: avoid_print, curly_braces_in_flow_control_structures
// Reproducciones de la revisión de feat/casting-v2 con libmpv, y su resultado
// correcto. EXTREMO A EXTREMO con el PlayerWidget y libmpv REALES detrás del receptor de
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
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/cast/cast_player_bridge.dart';
import 'package:rensi_iptv/services/cast/cast_protocol.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart';
import 'package:rensi_iptv/services/cast/cast_sender_channel.dart';
import 'package:rensi_iptv/services/mpv_properties.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/utils/audio_handler.dart';
import 'package:rensi_iptv/widgets/cast/cast_receiver_runtime.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import 'package:rensi_iptv/models/content_type.dart' as app;
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/services/player_state.dart';

import 'harness.dart';
import 'player_e2e_support.dart';

// Opcional, como los demás E2E del reproductor: ruta a un clip local corto.
const String _clip = String.fromEnvironment('RENSI_TESTCLIP');

/// Se entera del motor en cuanto nace, para dos cosas: sin tarjeta de sonido hace
/// falta la salida nula de mpv, que respeta el reloj; y registra el puente del
/// casting, como haría el reproductor con las líneas pedidas en el informe.
final players = <Player>[];
bool _bridge = true;

class _Audio extends MyAudioHandler {
  @override
  void setPlayer(Player? player) {
    super.setPlayer(player);
    if (player == null) return;
    (player.platform! as NativePlayer).setProperty('ao', 'null');
    players.add(player);
    // El reproductor ya lo registró al crearse.
    if (!_bridge) CastPlayerBridge.current.value = null;
  }
}

void main() {
  setUpAll(() async {
    await loadFonts();
    MediaKit.ensureInitialized();
  });
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  Future<void> run(WidgetTester t, {required int count, bool local=false, bool autoNext=true, bool bridge=true, double cut=1, required Future<void> Function(CastReceiverRuntime tv, CastSenderChannel phone, List<CastReceiverState> states, List<CastItemEnd> ends) body}) async {
    players.clear();
    _bridge = bridge;
    CastPlayerBridge.current.value = null;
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
    CastSenderChannel? phone;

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
          final until = (size * cut).round();
          if (cut < 1) {
            if (from < until) {
              r.response.add(File(_clip).readAsBytesSync().sublist(from, until));
              await r.response.flush();
            }
            (await r.response.detachSocket(writeHeaders: false)).destroy();
          } else {
            await r.response.addStream(File(_clip).openRead(from));
            await r.response.close();
          }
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


    // Pase lo que pase: un reproductor o un servidor vivos estropean la prueba
    // siguiente.
    try {
    if (local) {
      AppState.currentPlaylist = await t.runAsync(() async => (await PlaylistService.getPlaylists()).first);
      nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => Scaffold(body: PlayerWidget(
        contentItem: ContentItem('local1', 'Local', '', app.ContentType.vod, containerExtension: 'mp4')))));
      await pumpUntil(t, () => players.isNotEmpty && players.first.state.position.inMilliseconds > 1500, cycles: 120);
      print('LOCAL suena: ${players.first.state.playing} ${players.first.state.position}');
    }
    await t.runAsync(() async {
      final ch = phone = CastSenderChannel()..localHello = const CastHello(name: 'Pixel', deviceId: 'movil');
      ch.onState.listen((m) => states.add(CastReceiverState.fromJson(m)));
      ch.onItemEnd.listen((e) { ends.add(e); ch.ackItemEnd(e.key); });
      await ch.connect('127.0.0.1', tv.port);
      await ch.pair(tv.pin);
      await ch.sendQueueLoad(CastLoadSpec(contentType: 'series', url: 'http://127.0.0.1:${web.port}', username: 'u', password: 'p', deviceId: 'movil', seriesId: 'S', index: 0, autoNext: autoNext,
        queue: [for (var i = 1; i <= count; i++) CastQueueItem(id: 'e$i', title: 'E$i', ext: 'mp4')]));
    });
    await pumpUntil(t, () => states.isNotEmpty && states.last.posMs > 1500, cycles: 120);
    print('CAST suena ${states.lastOrNull?.toJson()}');
    await body(tv, phone!, states, ends);
    } finally {
      phone?.sendCommand(CmdType.stop);
      await pumpReal(t, cycles: 10);
      await t.runAsync(() async { await phone?.close(); await tv.stop(); await web.close(force: true); });
      await disposePlayerCleanly(t);
    }
  }

  for (final gap in [0, 60, 200]) {
    testWidgets('REAL doble siguiente gap=$gap', (t) => run(t, count: 5, body: (tv, phone, states, ends) async {
      phone.sendCommand(CmdType.next);
      if (gap > 0) await t.runAsync(() => Future<void>.delayed(Duration(milliseconds: gap)));
      phone.sendCommand(CmdType.next);
      await pumpReal(t, cycles: 40);
      print('RESULTADO gap=$gap sesion=${tv.session?.current?.id} real=${PlayerState.currentContent?.id} movil=${states.last.itemId}');
      expect(PlayerState.currentContent?.id, 'e3');
      expect(tv.session?.current?.id, 'e3');
      expect(states.last.itemId, 'e3');
    }), timeout: const Timeout(Duration(seconds: 170)));
  }
  testWidgets('REAL corte', (t) => run(t, count: 1, cut: 0.4, body: (tv, phone, states, ends) async {
    phone.sendCommand(CmdType.seek, {'ms': 66000});
    await pumpUntil(t, () => ends.isNotEmpty, cycles: 120);
    print('RESULTADO corte estado=${states.last.toJson()} real=${players.last.state.position} completed=${players.last.state.completed} fin=${ends.map((e) => e.toJson())}');
    expect(ends, isNotEmpty, reason: 'el corte se detecta');
    expect(ends.first.completed, isFalse);
  }), timeout: const Timeout(Duration(seconds: 170)));
  testWidgets('REAL local debajo', (t) => run(t, count: 2, local: true, body: (tv, phone, states, ends) async {
    await pumpReal(t, cycles: 20);
    final a = players.first.state.position;
    await pumpReal(t, cycles: 10);
    print('RESULTADO local: n=${players.length} primero suena=${players.first.state.playing} $a -> ${players.first.state.position}; widgets=${find.byType(PlayerWidget, skipOffstage: false).evaluate().length}');
    expect(find.byType(PlayerWidget, skipOffstage: false), findsOneWidget);
    expect(players.first.state.position, a, reason: 'el local ya no avanza');
    phone.sendCommand(CmdType.pause);
    await pumpReal(t, cycles: 10);
    print('RESULTADO local tras pausa: ${[for (final p in players) p.state.playing]}');
  }), timeout: const Timeout(Duration(seconds: 170)));

  /// Lleva lo que suena a su final y espera al siguiente.
  Future<void> toNext(WidgetTester t, CastReceiverRuntime tv, CastSenderChannel phone, String next) async {
    phone.sendCommand(CmdType.seek, {'ms': 177000});
    await pumpUntil(t, () => tv.session?.current?.id == next, cycles: 120);
    expect(tv.session?.current?.id, next);
  }

  /// En pausa de verdad: el motor lo dice y la posición no se mueve.
  Future<void> expectPaused(WidgetTester t, CastReceiverRuntime tv) async {
    await pumpUntil(t, () => !players.last.state.playing, cycles: 60);
    // El último fotograma puede llegar después de decir que está en pausa.
    await pumpReal(t, cycles: 4);
    final at = players.last.state.position;
    await pumpReal(t, cycles: 12);
    expect(players.last.state.playing, isFalse);
    expect((players.last.state.position - at).inMilliseconds.abs(), lessThan(200));
    expect(at, lessThan(const Duration(seconds: 5)));
    expect(tv.session!.state.playing, isFalse);
    expect(tv.session!.state.errorCode, isNull);
  }

  for (final bridge in [true, false]) {
    testWidgets('REAL siguiente automático apagado (puente: $bridge)', (t) => run(t, count: 2, autoNext: false, bridge: bridge, body: (tv, phone, states, ends) async {
      await toNext(t, tv, phone, 'e2');
      await expectPaused(t, tv);
      phone.sendCommand(CmdType.play);
      await pumpUntil(t, () => players.last.state.playing, cycles: 40);
      expect(players.last.state.playing, isTrue);
    }), timeout: const Timeout(Duration(seconds: 170)));
  }

  testWidgets('REAL retardos', (t) => run(t, count: 1, body: (tv, phone, states, ends) async {
    phone.sendCommand(CmdType.subDelay, {'ms': 1500});
    phone.sendCommand(CmdType.audioDelay, {'ms': -250});
    await pumpReal(t, cycles: 6);
    Future<double?> read(String name) async => double.tryParse((await t.runAsync(() => MpvProperties.read(players.last, name)))!);
    expect(await read('sub-delay'), 1.5);
    expect(await read('audio-delay'), -0.25);
  }), timeout: const Timeout(Duration(seconds: 170)));

  testWidgets('REAL ¿Sigues ahí?', (t) => run(t, count: 5, body: (tv, phone, states, ends) async {
    // Directo al reproductor: una orden del móvil contaría como alguien al mando.
    for (final next in ['e2', 'e3', 'e4']) {
      EventBus().emit('cast_seek', 177000);
      await pumpUntil(t, () => tv.session?.current?.id == next, cycles: 120);
      expect(tv.session?.current?.id, next);
      await pumpReal(t, cycles: 6);
    }
    expect(states.last.asking, isTrue);
    await expectPaused(t, tv);
    expect(find.text('¿Sigues ahí?'), findsOneWidget);
    phone.sendCommand(CmdType.stillThere, {'on': true});
    await pumpUntil(t, () => players.last.state.playing, cycles: 40);
    expect(players.last.state.playing, isTrue);
    expect(find.text('¿Sigues ahí?'), findsNothing);
  }), timeout: const Timeout(Duration(seconds: 170)));
}
