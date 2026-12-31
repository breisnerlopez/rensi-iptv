// Copiar a test/services/cast/v2/. Afirma lo CORRECTO; falla en e48f88d con 'live'.
import 'package:rensi_iptv/services/cast/cast_events.dart';
// Segunda pasada de feat/casting-v2 (257ec19). Copiar a test/services/cast/v2/.
// Cada test afirma lo CORRECTO.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/cast/cast_playback_port.dart';
import 'package:rensi_iptv/services/cast/cast_protocol.dart';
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
        errorGrace: const Duration(milliseconds: 200),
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

  for (final ct in ['series', 'live']) {
    test('TV cerrada sin permiso ($ct): la sesión acaba sola', () async {
      final (c, _) = await start(ct);
      // Como en la TV: no llegó a abrir nada, así que cerrar no avisa.
      player.isOpen = false;
      player.raw(const CastPortError(CastErrorCode.tvClosed));
      await _wait(700);
      expect(session.isActive, isFalse);
      expect(CastEvents.sessionActive, isFalse);
      await c.close();
    });
  }

  test('lo que envió un móvil 2.23.0 no lo hereda otro cuando se va', () async {
    Future<(CastSenderChannel, List<String>)> join(
        Future<bool> Function(CastSenderChannel) enter) async {
      final c = CastSenderChannel(), got = <String>[];
      c.onState.listen((m) => got.add('$m'));
      c.onEnded = () => got.add('ended');
      await c.connect('127.0.0.1', server.port);
      expect(await enter(c), isTrue);
      return (c, got);
    }

    final (a, gotA) = await join((c) => c.pair('123456'));
    await a.sendLoad(
        channelId: 'e1',
        contentType: 'series',
        url: 'http://h',
        username: 'u',
        password: 'p',
        deviceId: 'A');
    await _wait(200);
    expect(gotA.join(), contains('e1'));

    final (b, gotB) = await join((c) => c.pair(server.pin));
    await _wait(200);
    await a.close();
    await _wait(200);
    final (c, gotC) = await join((c) => c.pair(server.pin));
    await _wait(200);
    expect([...gotB, ...gotC], isEmpty);
    // Ni preguntando: para ellos no hay nada en marcha.
    b.sendCommand(CmdType.getState);
    c.sendCommand(CmdType.getState);
    await _wait(200);
    expect([...gotB, ...gotC], ['ended', 'ended']);
    expect(session.isActive, isTrue);

    // El mismo aparato, que vuelve con su token, sí recupera su sesión.
    final (again, gotAgain) = await join((c) => c.resume(a.issuedToken!));
    await _wait(200);
    expect(gotAgain.join(), contains('e1'));
    for (final ch in [again, b, c]) {
      await ch.close();
    }
  });
}
