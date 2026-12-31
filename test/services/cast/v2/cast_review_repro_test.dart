// Reproducciones de la revisión de feat/casting-v2 (fa674f7). Copiar a
// test/services/cast/v2/ para ejecutarlas. Cada test afirma lo CORRECTO: hoy fallan.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/cast/cast_playback_port.dart';
import 'package:rensi_iptv/services/cast/cast_protocol.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart';
import 'package:rensi_iptv/services/cast/cast_receiver_server.dart';
import 'package:rensi_iptv/services/cast/cast_receiver_session.dart';
import 'package:rensi_iptv/services/cast/cast_sender_channel.dart';

import '../../../../tool/castqa/simulated_player.dart';

/// Como media_kit: `jump` no es inmediato y avisa del índice con retraso.
class _Slow extends SimulatedPlayer {
  _Slow() : super(autoRun: false);
  final _late = StreamController<CastPortEvent>.broadcast();
  int real = 0;
  bool slow = false;
  @override
  Stream<CastPortEvent> get events {
    super.events.listen(_late.add);
    return _late.stream;
  }

  @override
  void jump(int index) {
    if (!slow) return super.jump(index);
    Timer(const Duration(milliseconds: 100), () {
      real = index;
      _late.add(CastPortItemChanged(queue[index].id));
    });
  }

  void raw(CastPortEvent e) => _late.add(e);
}

Future<void> _wait([int ms = 150]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  late _Slow player;
  late CastReceiverServer server;
  late CastReceiverSession session;
  late Duration startDelay;

  setUp(() async {
    startDelay = Duration.zero;
    player = _Slow();
    server = CastReceiverServer(
        deviceName: 'TV',
        pin: '123456',
        helloBuilder: () => CastHello(
            name: 'TV', caps: player.caps, session: session.info));
    session = CastReceiverSession(
      server: server,
      port: player,
      finishedGrace: const Duration(milliseconds: 300),
      resolveStart: (l) async {
        await Future<void>.delayed(startDelay);
        return l.startPositionMs;
      },
    );
    await server.startServer();
  });
  tearDown(() async {
    await session.dispose();
    await server.stop();
    server.dispose();
    player.dispose();
  });

  Future<CastSenderChannel> phone(String did) async {
    final c = CastSenderChannel()..localHello = CastHello(name: did, deviceId: did);
    await c.connect('127.0.0.1', server.port);
    expect(await c.pair('123456'), isTrue);
    return c;
  }

  Future<void> load(CastSenderChannel c, String did, int n,
          {String url = ''}) =>
      c.sendQueueLoad(CastLoadSpec(
          contentType: 'series',
          url: 'http://h',
          deviceId: did,
          queue: [
            for (var i = 1; i <= n; i++) CastQueueItem(id: 'e$i', title: '$i', url: url)
          ]));

  test('dos «siguiente» seguidos: la sesión queda en lo que suena', () async {
    final c = await phone('A');
    await load(c, 'A', 5);
    await _wait();
    player.slow = true;
    c.sendCommand(CmdType.next);
    c.sendCommand(CmdType.next);
    await _wait(400);
    expect(player.queue[player.real].id, 'e3');
    expect(session.current?.id, 'e3');
    await c.close();
  });

  test('«detener» mientras el LOAD arranca: no se reproduce', () async {
    startDelay = const Duration(milliseconds: 300);
    final c = await phone('A');
    await load(c, 'A', 2);
    await _wait(50);
    c.sendCommand(CmdType.stop);
    await _wait(500);
    expect(player.isOpen, isFalse);
    await c.close();
  });

  test('corte del servidor al 20 %: no se cuenta como visto', () async {
    final c = await phone('A');
    final ends = <CastItemEnd>[];
    c.onItemEnd.listen(ends.add);
    await load(c, 'A', 1);
    await _wait();
    player.raw(const CastPortPosition(12000, 60000));
    player.raw(const CastPortCompleted());
    await _wait();
    expect(ends.single.completed, isFalse, reason: 'pos=${ends.single.posMs}');
    await c.close();
  });

  test('cola agotada y una consulta: la TV se cierra igual', () async {
    final c = await phone('A');
    await load(c, 'A', 1);
    await _wait();
    player.advance(60000);
    await _wait(50);
    c.sendCommand(CmdType.getTracks); // lo que manda el móvil al volver del fondo
    await _wait(900);
    expect(player.isOpen, isFalse);
    await c.close();
  });

  test('otro móvil emparejado que consulta no deja al dueño sin estado',
      () async {
    final a = await phone('A');
    final states = <Object>[];
    a.onState.listen(states.add);
    await load(a, 'A', 1);
    await _wait();
    final b = await phone('B');
    b.sendCommand(CmdType.getState);
    await _wait();
    states.clear();
    player.raw(const CastPortRate(1.5));
    await _wait();
    expect(states, isNotEmpty);
    await a.close();
    await b.close();
  });

  test('una URL file:// en la cola no llega al reproductor', () async {
    final c = await phone('A');
    await load(c, 'A', 1, url: 'file:///data/data/app/databases/x');
    await _wait();
    expect(player.openedUrls.where((u) => u.startsWith('file:')), isEmpty);
    await c.close();
  });

  test('sin emparejar: un mensaje enorme no se acepta en memoria', () async {
    final ws = await WebSocket.connect('ws://127.0.0.1:${server.port}');
    var closed = false;
    ws.listen((_) {}, onDone: () => closed = true);
    final before = ProcessInfo.currentRss;
    ws.add('x' * (150 << 20)); // comprimido viaja en ~150 KB
    await _wait(4000);
    // ignore: avoid_print
    print('RSS +${(ProcessInfo.maxRss - before) >> 20} MB, cerrado=$closed');
    expect(closed, isTrue);
  });

  test('sin emparejar y callado: la TV acaba cerrando y quita el código',
      () async {
    final counts = <int>[];
    server.onPendingPairing.listen(counts.add);
    final ws = await WebSocket.connect('ws://127.0.0.1:${server.port}');
    ws.listen((_) {});
    await _wait(20000);
    expect(counts.last, 0);
    await ws.close();
  }, timeout: const Timeout(Duration(seconds: 40)));

  test('sin emparejar: ninguna orden surte efecto', () async {
    final seen = <Object>[];
    server.onCommand.listen(seen.add);
    server.onLoad.listen(seen.add);
    server.onConfig.listen(seen.add);
    server.onHistorySync.listen(seen.add);
    final ws = await WebSocket.connect('ws://127.0.0.1:${server.port}');
    ws.listen((_) {});
    for (final m in [
      '{"t":"command","c":"stop"}', '{"t":"key","k":"ok"}',
      '{"t":"ack","k":"x"}', '{"t":"load","id":"1"}', '{"t":"hello","pv":2}',
      '{"t":"config","data":{}}', '{"t":"hist_sync","items":[]}',
      '[]', 'basura', '{"t":5}', '{"t":"pair_proof"}',
    ]) {
      ws.add(m);
    }
    ws.add([0, 1, 2]);
    await _wait(500);
    expect(seen, isEmpty);
    expect(session.isActive, isFalse);
    await ws.close();
  });
}
