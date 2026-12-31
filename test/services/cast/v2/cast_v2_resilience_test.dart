// Lo que la TV aguanta sola: fallos, cortes, series largas, nadie delante, y
// aparatos que se conectan sin buenas intenciones. Emisor y receptor reales por
// 127.0.0.1 con un reproductor simulado.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/cast/cast_events.dart';
import 'package:rensi_iptv/services/cast/cast_protocol.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart';
import 'package:rensi_iptv/services/cast/cast_receiver_server.dart';
import 'package:rensi_iptv/services/cast/cast_receiver_session.dart';
import 'package:rensi_iptv/services/cast/cast_sender_channel.dart';
import 'package:rensi_iptv/services/cast/cast_socket_guard.dart';

import '../../../../tool/castqa/simulated_player.dart';

Future<void> _wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

Future<void> _until(bool Function() ok, String why) async {
  final limit = DateTime.now().add(const Duration(seconds: 4));
  while (!ok()) {
    if (DateTime.now().isAfter(limit)) fail(why);
    await _wait(10);
  }
}

List<CastQueueItem> _eps(int n, {int from = 1}) => [
      for (var i = from; i < from + n; i++)
        CastQueueItem(id: 'e$i', title: '$i', ext: 'mkv')
    ];

void main() {
  late SimulatedPlayer player;
  late CastReceiverServer server;
  late CastReceiverSession session;

  Future<void> boot({
    String? pin = '123456',
    bool ask = false,
    int episodes = 3,
    String playlistId = 'lista',
    Duration retry = const Duration(milliseconds: 100),
    Duration maxPairing = const Duration(seconds: 90),
    Duration silent = const Duration(seconds: 18),
    Future<List<CastQueueItem>> Function(CastLoadRequest, CastQueueItem)? more,
  }) async {
    player = SimulatedPlayer(autoRun: false);
    server = CastReceiverServer(
        deviceName: 'TV',
        pin: pin,
        maxPairing: maxPairing,
        silentPairing: silent,
        helloBuilder: () =>
            CastHello(name: 'TV', caps: player.caps, session: session.info));
    session = CastReceiverSession(
      server: server,
      port: player,
      playlistIdFor: (_) => playlistId,
      moreAfter: more,
      askStillThere: () async => ask,
      stillThereEpisodes: episodes,
      retryDelay: retry,
      confirmTimeout: const Duration(milliseconds: 300),
      stallTimeout: const Duration(milliseconds: 400),
      heartbeat: const Duration(milliseconds: 100),
      finishedGrace: const Duration(milliseconds: 300),
      errorGrace: const Duration(milliseconds: 300),
    );
    await server.startServer();
  }

  tearDown(() async {
    CastTrakt.isConnected = null;
    await session.dispose();
    await server.stop();
    server.dispose();
    player.dispose();
    CastEvents.sessionActive = false;
  });

  Future<CastSenderChannel> phone(String did, {String? pin}) async {
    final c = CastSenderChannel()
      ..localHello = CastHello(name: did, deviceId: did);
    await c.connect('127.0.0.1', server.port);
    expect(await c.pair(pin ?? server.pin), isTrue);
    addTearDown(c.close);
    return c;
  }

  Future<void> load(CastSenderChannel c, String did, int n,
          {String ct = 'series', List<CastQueueItem>? queue, String url = 'http://h', bool autoNext = true}) =>
      c.sendQueueLoad(CastLoadSpec(
          contentType: ct,
          url: url,
          username: 'u',
          password: 'p',
          deviceId: did,
          seriesId: 'S',
          autoNext: autoNext,
          queue: queue ?? _eps(n)));

  Future<CastSenderChannel> playing(int n, {bool autoNext = true}) async {
    final c = await phone('A');
    await load(c, 'A', n, autoNext: autoNext);
    await _until(() => player.isOpen, 'no abrió');
    await _wait(30);
    return c;
  }

  group('saltos', () {
    test('dos «siguiente» con un reproductor lento y elemento de paso',
        () async {
      await boot();
      final c = await playing(5);
      player.jumpDelay = const Duration(milliseconds: 80);
      c.sendCommand(CmdType.next);
      c.sendCommand(CmdType.next);
      await _until(() => player.current?.id == 'e3', 'no saltó');
      await _wait(50);
      expect(session.current?.id, 'e3');
      player.advance(60000);
      await _until(() => session.current?.id == 'e4', 'encadena desde e3');
    });

    test('si el reproductor pierde el salto, se abre de nuevo', () async {
      await boot();
      final c = await playing(3);
      player.jumpDelay = const Duration(seconds: 30);
      c.sendCommand(CmdType.next);
      await _until(() => player.log.contains('open e2@auto'), 'no reabrió');
      expect(session.current?.id, 'e2');
    });
  });

  group('fallos', () {
    test('un episodio roto se reintenta una vez y se pasa al siguiente',
        () async {
      await boot();
      final c = await phone('A');
      player.broken.add('e1');
      await load(c, 'A', 3);
      await _until(() => session.current?.id == 'e2', 'no pasó al siguiente');
      expect(player.log.where((l) => l.startsWith('open e1')).length, 2);
      await _until(() => player.playing, 'e2 suena');
      await _wait(500);
      expect(player.isOpen, isTrue);
    });

    test('tres seguidos rotos: la TV vuelve a donde estaba', () async {
      await boot();
      final c = await phone('A');
      player.broken.addAll({'e1', 'e2', 'e3', 'e4', 'e5'});
      await load(c, 'A', 5);
      await _until(() => !session.isActive && player.log.isNotEmpty, 'cierra');
      expect(player.log.any((l) => l.contains('e4')), isFalse);
    });

    test('corte a mitad: posición real, sin contarlo como visto, y sigue ahí',
        () async {
      await boot();
      final c = await phone('A');
      final ends = <CastItemEnd>[];
      c.onItemEnd.listen(ends.add);
      await load(c, 'A', 2);
      await _until(() => player.playing, 'suena');
      await _wait(30);
      player.advance(20000);
      player.cutOff();
      await _until(() => ends.isNotEmpty, 'avisa');
      expect(ends.single.reason, CastEndReason.error);
      expect(ends.single.posMs, 20000);
      expect(ends.single.completed, isFalse);
      await _until(() => player.log.last == 'open e1@20000', 'reintenta');
    });

    test('directo: un canal caído se reintenta y se queda, con el error a la '
        'vista', () async {
      await boot();
      final c = await phone('A');
      player.broken.add('e1');
      await load(c, 'A', 3, ct: 'live');
      await _wait(1200);
      expect(session.isActive, isTrue);
      expect(session.state.errorCode, CastErrorCode.notFound);
      expect(player.log.where((l) => l.startsWith('open')),
          ['open e1@0', 'open e1@0']);
      player.broken.clear();
      c.sendCommand(CmdType.play);
      await _until(() => session.state.errorCode == null && player.playing,
          'reintentar a mano');
    });

    test('un corte que se repite sin avanzar nada sí pasa al siguiente',
        () async {
      await boot();
      player.knowsBuffering = true;
      await playing(2);
      player.advance(20000);
      // El reintento abre en el mismo punto y no vuelve a moverse.
      await _until(() => session.current?.id == 'e2', 'siguiente');
      expect(player.log.where((l) => l.startsWith('open e1')), hasLength(2));
    });

    test('imagen quieta sin aviso: se detecta y se reintenta', () async {
      await boot();
      final c = await phone('A');
      final states = <CastReceiverState>[];
      c.onState.listen((m) => states.add(CastReceiverState.fromJson(m)));
      await load(c, 'A', 1);
      await _until(() => player.playing, 'suena');
      await _wait(30);
      player.advance(20000); // y no vuelve a avanzar
      await _until(() => states.any((s) => s.errorCode == CastErrorCode.network),
          'no lo detectó');
      await _until(() => player.log.last == 'open e1@20000', 'reintenta');
    });

    test('en pausa no es un corte', () async {
      await boot();
      final c = await playing(1);
      player.advance(20000);
      c.sendCommand(CmdType.pause);
      await _wait(900);
      expect(player.log.where((l) => l.startsWith('open')).length, 1);
      expect(session.state.errorCode, isNull);
    });
  });

  group('sin el móvil', () {
    test('serie más larga que el envío: la TV sigue con su catálogo', () async {
      await boot(more: (load, last) async => last.id == 'e2' ? _eps(2, from: 3) : []);
      final c = await playing(2);
      await c.close();
      player.advance(60000);
      await _until(() => session.queue.length == 4, 'pide más');
      player.advance(60000);
      await _until(() => session.current?.id == 'e3', 'sigue');
      expect(player.openedUrls.last, 'http://h/series/u/p/e3.mkv');
    });

    // Más de un segundo entre finales: antes, un tic igual al del elemento
    // anterior se toma por suyo.
    test('¿Sigues ahí?: pausa, lo dice al móvil y vale su respuesta', () async {
      await boot(ask: true, episodes: 2);
      final asks = <bool>[];
      session.onAsking.listen(asks.add);
      final c = await phone('A');
      final states = <CastReceiverState>[];
      c.onState.listen((m) => states.add(CastReceiverState.fromJson(m)));
      await load(c, 'A', 5);
      await _until(() => player.playing, 'suena');
      await _wait(30);
      player.advance(60000);
      await _wait(1100);
      expect(session.isAsking, isFalse);
      player.advance(60000);
      await _until(() => states.isNotEmpty && states.last.asking, 'pregunta');
      player.advance(200);
      await _until(() => !player.playing, 'en pausa');
      await _wait(500);
      expect(session.state.errorCode, isNull, reason: 'esperar no es un fallo');
      c.sendCommand(CmdType.stillThere, {'on': true});
      await _until(() => player.playing, 'sigue');
      await _until(() => asks.length == 2, 'retira la pregunta');
      expect(asks, [true, false]);
      expect(session.current?.id, 'e3');
    });

    test('¿Sigues ahí? que no: se cierra. Con alguien al mando no pregunta',
        () async {
      await boot(ask: true, episodes: 2);
      final c = await playing(6);
      player.advance(60000);
      await _wait(1100);
      session.userPresent();
      player.advance(60000);
      await _wait(1100);
      expect(session.isAsking, isFalse);
      player.advance(60000);
      await _until(() => session.isAsking, 'pregunta');
      c.sendCommand(CmdType.stillThere, {'on': false});
      await _until(() => !player.isOpen && !session.isActive, 'cierra');
    });
  });

  group('quién recibe qué', () {
    test('el cierre de un elemento va solo a su dueño y la consulta a quien '
        'pregunta', () async {
      await boot();
      final a = await playing(2);
      final b = await phone('B');
      final endsA = <CastItemEnd>[], endsB = <CastItemEnd>[];
      final tracksA = <Object>[], tracksB = <Object>[];
      a.onItemEnd.listen(endsA.add);
      b.onItemEnd.listen(endsB.add);
      await _wait(200);
      a.onTracks.listen(tracksA.add);
      b.onTracks.listen(tracksB.add);
      b.sendCommand(CmdType.getTracks);
      b.sendCommand(CmdType.next);
      player.advance(10000);
      await _until(() => tracksB.isNotEmpty, 'respuesta a B');
      expect(tracksA, isEmpty);
      player.advance(20000);
      b.sendCommand(CmdType.stop);
      await _until(() => endsA.isNotEmpty, 'cierre a A');
      await _wait(50);
      expect(endsB, isEmpty);
    });

    test('Trakt: con Trakt pero sin la lista, la TV cede el registro al móvil',
        () async {
      CastTrakt.isConnected = () => true;
      await boot(playlistId: '');
      final events = <CastPlaybackEvent>[];
      final sub = CastEvents.stream.listen(events.add);
      final c = await phone('A');
      final states = <CastReceiverState>[];
      c.onState.listen((m) => states.add(CastReceiverState.fromJson(m)));
      final ends = <CastItemEnd>[];
      c.onItemEnd.listen(ends.add);
      await load(c, 'A', 1);
      await _until(() => player.playing, 'suena');
      await _wait(30);
      player.advance(60000);
      await _until(() => ends.isNotEmpty, 'fin');
      expect(ends.single.tvReports, isFalse);
      expect(states.where((s) => s.playId.isNotEmpty).last.tvReports, isFalse);
      expect(events, isNotEmpty);
      expect(events.any((e) => e.reportsToTrakt), isFalse);
      expect(events.every((e) => e.playlistId.isEmpty), isTrue);
      expect(events.last.playId, ends.single.key);
      await sub.cancel();
    });

    test('Trakt: con la lista registra la TV, durante toda la sesión',
        () async {
      CastTrakt.isConnected = () => true;
      await boot();
      final c = await phone('A');
      final ends = <CastItemEnd>[];
      c.onItemEnd.listen(ends.add);
      await load(c, 'A', 1);
      await _until(() => player.playing, 'suena');
      await _wait(30);
      CastTrakt.isConnected = () => false; // cambiar a mitad no cambia de dueño
      player.advance(60000);
      await _until(() => ends.isNotEmpty, 'fin');
      expect(ends.single.tvReports, isTrue);
      expect(CastEvents.sessionActive, isTrue);
      c.sendCommand(CmdType.stop);
      await _until(() => !session.isActive, 'cierra');
      expect(CastEvents.sessionActive, isFalse);
    });
  });

  group('direcciones', () {
    test('solo de red', () {
      for (final ok in [
        'http://a/b', 'HTTPS://a', 'rtsp://a', 'rtmp://a/x', 'udp://@239.0.0.1:1',
        'rtp://a', 'srt://a:1',
      ]) {
        expect(castUrlAllowed(ok), isTrue, reason: ok);
      }
      for (final bad in [
        'file:///data/x', 'content://x', '/data/data/x', 'smb://a/b', '',
        '://x', 'concat:/a|/b', 'edl://x', 'memory://x', 'lavf://file:/x',
      ]) {
        expect(castUrlAllowed(bad), isFalse, reason: bad);
      }
    });

    test('un «file» con ruta local se rechaza y no quita el control a nadie',
        () async {
      await boot();
      final a = await playing(1);
      var superseded = false;
      a.onSuperseded = () => superseded = true;
      final b = await phone('B');
      await b.sendLoad(
          channelId: 'x', contentType: 'file', url: 'file:///data/x',
          username: '', password: '');
      await load(b, 'B', 1, ct: 'file', url: '/data/x');
      await _wait(200);
      expect(superseded, isFalse);
      expect(player.openedUrls, hasLength(1));
      expect(session.load?.deviceId, 'A');
    });
  });

  group('conexiones', () {
    test('sin emparejar: un mensaje de más de 4 KB corta', () async {
      await boot();
      final ws = await WebSocket.connect('ws://127.0.0.1:${server.port}');
      final closed = Completer<void>();
      ws.listen((_) {}, onDone: closed.complete);
      ws.add('x' * 5000);
      await closed.future.timeout(const Duration(seconds: 3));
    });

    test('sin emparejar: muchos mensajes pequeños también', () async {
      await boot();
      final ws = await WebSocket.connect('ws://127.0.0.1:${server.port}');
      final closed = Completer<void>();
      ws.listen((_) {}, onDone: closed.complete);
      for (var i = 0; i < 40; i++) {
        ws.add('x' * 1000);
      }
      await closed.future.timeout(const Duration(seconds: 3));
    });

    test('emparejado: una copia de varios MB pasa; una bomba gzip no', () async {
      await boot();
      final got = <CastConfigTransfer>[];
      server.onConfig.listen(got.add);
      final c = await phone('A');
      final noise = Uint8List.fromList(
          [for (var i = 0; i < 3 << 20; i++) (i * 2654435761 >> 7) & 0xff]);
      await c.sendConfig(noise);
      await _until(() => got.isNotEmpty, 'copia grande');
      expect(got.single.bytes.length, noise.length);
      expect(() => castGunzip(gzip.encode(Uint8List(50 << 20)), max: 4 << 20),
          throwsFormatException);
    });

    test('como mucho tres conexiones a la vez sin emparejar por aparato',
        () async {
      await boot();
      final open = <WebSocket>[];
      for (var i = 0; i < 3; i++) {
        open.add(await WebSocket.connect('ws://127.0.0.1:${server.port}')
          ..listen((_) {}));
      }
      await expectLater(WebSocket.connect('ws://127.0.0.1:${server.port}'),
          throwsA(isA<WebSocketException>()));
      await open.first.close();
      await _wait(100);
      final again = await WebSocket.connect('ws://127.0.0.1:${server.port}');
      await again.close();
      for (final w in open) {
        await w.close();
      }
    });

    test('quien está escribiendo el código no lo pierde; quien calla, sí',
        () async {
      await boot(silent: const Duration(milliseconds: 300));
      final counts = <int>[];
      server.onPendingPairing.listen(counts.add);
      final ws = await WebSocket.connect('ws://127.0.0.1:${server.port}');
      ws.listen((_) {});
      final alive = Timer.periodic(const Duration(milliseconds: 100),
          (_) => ws.add(jsonEncode({'t': MsgType.pairWait})));
      await _wait(700);
      expect(counts, [1]);
      alive.cancel();
      await _until(() => counts.last == 0, 'retira el código');
      await ws.close();
    });

    test('dar señales no alarga la espera para siempre', () async {
      await boot(maxPairing: const Duration(milliseconds: 400));
      final ws = await WebSocket.connect('ws://127.0.0.1:${server.port}');
      final closed = Completer<void>();
      ws.listen((_) {}, onDone: closed.complete);
      final alive = Timer.periodic(const Duration(milliseconds: 50),
          (_) => ws.add(jsonEncode({'t': MsgType.pairWait})));
      await closed.future.timeout(const Duration(seconds: 3));
      alive.cancel();
    });

    test('el código cambia al emparejar y al olvidar', () async {
      await boot(pin: null);
      final first = server.pin;
      final c = await phone('A');
      final second = server.pin;
      expect(second, isNot(first));
      server.revokeToken(c.issuedToken!);
      expect(server.pin, isNot(second));
      final old = CastSenderChannel();
      await old.connect('127.0.0.1', server.port);
      expect(await old.pair(first), isFalse);
      expect(await old.resume(c.issuedToken!), isFalse);
      await old.close();
    });
  });

  test('medidor de tramas: fragmentos, cabeceras partidas y tamaños anunciados',
      () {
    CastFrameMeter meter(int max) =>
        CastFrameMeter(CastSocketLimits(maxMessage: max));
    Uint8List b(List<int> l) => Uint8List.fromList(l);
    // Trama enmascarada de 200 bytes, entregada byte a byte.
    final frame = [0x81, 0xfe, 0, 200, 1, 2, 3, 4, ...List.filled(200, 7)];
    var m = meter(200);
    expect([...frame, ...frame].every((x) => m.accept(b([x]))), isTrue);
    expect(meter(199).accept(b(frame.take(8).toList())), isFalse,
        reason: 'basta la cabecera');
    // Dos fragmentos que juntos se pasan.
    m = meter(150);
    expect(m.accept(b([0x01, 0x80 | 100, 0, 0, 0, 0, ...List.filled(100, 1)])),
        isTrue);
    expect(m.accept(b([0x80, 0x80 | 100, 0, 0, 0, 0])), isFalse);
    // 64 bits con el signo puesto.
    expect(
        meter(1 << 30).accept(
            b([0x82, 0xff, 0xff, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0])),
        isFalse);
  });
}
