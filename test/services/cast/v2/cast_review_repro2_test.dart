// Segunda pasada de feat/casting-v2 (257ec19). Copiar a test/services/cast/v2/.
// Cada test afirma lo CORRECTO.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/cast/cast_playback_port.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart';
import 'package:rensi_iptv/services/cast/cast_receiver_server.dart';
import 'package:rensi_iptv/services/cast/cast_receiver_session.dart';
import 'package:rensi_iptv/services/cast/cast_sender_channel.dart';

import '../../../../tool/castqa/simulated_player.dart';

/// Permite emitir avisos sueltos del motor.
class _Raw extends SimulatedPlayer {
  _Raw() : super(autoRun: false, durationMs: 600000);
  final _out = StreamController<CastPortEvent>.broadcast();
  @override
  Stream<CastPortEvent> get events {
    super.events.listen(_out.add);
    return _out.stream;
  }

  void raw(CastPortEvent e) => _out.add(e);
}

Future<void> _wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  late _Raw player;
  late CastReceiverServer server;
  late CastReceiverSession session;

  setUp(() async {
    player = _Raw();
    server = CastReceiverServer(
        deviceName: 'TV',
        pin: '123456',
        helloBuilder: () =>
            CastHello(name: 'TV', caps: player.caps, session: session.info));
    session = CastReceiverSession(
        server: server,
        port: player,
        heartbeat: const Duration(milliseconds: 50),
        stallTimeout: const Duration(milliseconds: 300),
        retryDelay: const Duration(milliseconds: 50));
    await server.startServer();
  });
  tearDown(() async {
    await session.dispose();
    await server.stop();
    server.dispose();
    player.dispose();
  });

  Future<(CastSenderChannel, List<CastItemEnd>)> start(String ct) async {
    final c = CastSenderChannel()
      ..localHello = const CastHello(name: 'A', deviceId: 'A');
    final ends = <CastItemEnd>[];
    c.onItemEnd.listen(ends.add);
    await c.connect('127.0.0.1', server.port);
    expect(await c.pair('123456'), isTrue);
    await c.sendQueueLoad(CastLoadSpec(
        contentType: ct,
        url: 'http://h',
        deviceId: 'A',
        queue: [
          for (var i = 1; i <= 3; i++) CastQueueItem(id: 'e$i', title: '$i')
        ]));
    await _wait(150);
    return (c, ends);
  }

  test('directo: un canal que falla no hace que la TV cambie sola de canal',
      () async {
    player.broken.add('e1');
    final (c, _) = await start('live');
    await _wait(600);
    expect(session.current?.id, 'e1');
    await c.close();
  });

  test('sin puente: dos recargas lentas no saltan al siguiente episodio',
      () async {
    final (c, _) = await start('series');
    // Sin CastPlayerBridge nadie avisa del búfer: solo hay posición.
    for (var k = 0, pos = 60000; k < 2; k++) {
      for (var i = 0; i < 4; i++) {
        player.raw(CastPortPosition(pos += 500, 600000));
        await _wait(20);
      }
      await _wait(500); // recargando; `playing` sigue en true
    }
    await _wait(200);
    expect(session.current?.id, 'e1');
    await c.close();
  });

  test('corte al 92 % y reintento que acaba: un solo «visto»', () async {
    final (c, ends) = await start('series');
    player.raw(const CastPortPosition(552000, 600000));
    await _wait(500); // se detecta el corte y se reabre
    player.raw(const CastPortPosition(553000, 600000));
    await _wait(20);
    player.raw(const CastPortPosition(599000, 600000));
    await _wait(20);
    player.raw(const CastPortItemChanged('e2'));
    await _wait(100);
    final seen = [for (final e in ends) if (e.item.id == 'e1' && e.completed) e];
    expect(seen, hasLength(1), reason: '${[for (final e in ends) e.toJson()]}');
    await c.close();
  });

  test('móvil v1 que reconecta antes de que muera su conexión vieja: recibe '
      'el estado', () async {
    final old = CastSenderChannel();
    await old.connect('127.0.0.1', server.port);
    expect(await old.pair('123456'), isTrue);
    await old.sendLoad(
        channelId: '7',
        contentType: 'vod',
        url: 'http://h',
        username: 'u',
        password: 'p');
    await _wait(150);
    final again = CastSenderChannel();
    final states = <Object>[];
    again.onState.listen(states.add);
    await again.connect('127.0.0.1', server.port);
    expect(await again.resume(old.issuedToken!), isTrue);
    await _wait(400);
    expect(states, isNotEmpty);
    await old.close();
    await again.close();
  });
}
