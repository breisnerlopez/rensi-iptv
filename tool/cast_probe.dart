// Sonda del casting por LAN, sin app ni TV: usa el emisor y el receptor REALES.
//
//   dart run tool/cast_probe.dart selftest
//       Los dos extremos por 127.0.0.1: cola de 3 que avanza sola, pistas, corte
//       y reconexión, y móvil v1 ↔ TV v2. Código de salida 0 si todo va bien.
//   dart run tool/cast_probe.dart receive [--port N]
//       Hace de TV con un reproductor simulado e imprime el código y lo que recibe.
//   dart run tool/cast_probe.dart discover [--seconds N]
//       Busca por mDNS las TV de la red e imprime nombre, dirección y puerto.
//   dart run tool/cast_probe.dart send --to HOST[:PUERTO] --pin NNNNNN \
//       --url URL [--url URL…] [--start MS] [--insecure]
//       Envía a una TV una cola de URL directas e imprime su estado. Órdenes por
//       teclado: p pausa, n siguiente, b anterior, t pistas, q cola, s detener.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:rensi_iptv/services/cast/cast_lan_address.dart';
import 'package:rensi_iptv/services/cast/cast_protocol.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart';
import 'package:rensi_iptv/services/cast/cast_receiver_server.dart';
import 'package:rensi_iptv/services/cast/cast_receiver_session.dart';
import 'package:rensi_iptv/services/cast/cast_sender_channel.dart';

import 'castqa/mdns_discover.dart';
import 'castqa/simulated_player.dart';

Future<void> main(List<String> args) async {
  final options = <String, List<String>>{};
  String? name;
  for (final a in args.skip(1)) {
    if (a.startsWith('--')) {
      options.putIfAbsent(name = a.substring(2), () => []);
    } else if (name != null) {
      options[name]!.add(a);
    }
  }
  String? opt(String name) => options[name]?.lastOrNull;
  switch (args.firstOrNull) {
    case 'selftest':
      exit(await _selftest() ? 0 : 1);
    case 'receive':
      await _receive(int.tryParse(opt('port') ?? '') ?? kCastDefaultPort);
    case 'discover':
      final tvs = await discoverTvs(kCastServiceType,
          wait: Duration(seconds: int.tryParse(opt('seconds') ?? '') ?? 4));
      tvs.forEach(stdout.writeln);
      if (tvs.isEmpty) stdout.writeln('Ninguna TV en la red');
      exit(tvs.isEmpty ? 1 : 0);
    case 'send' when opt('to') != null && options['url'] != null:
      await _send(
        to: opt('to')!,
        pin: opt('pin') ?? '',
        urls: options['url']!,
        startMs: int.tryParse(opt('start') ?? '') ?? 0,
        secure: !options.containsKey('insecure'),
      );
    default:
      stdout.writeln('Uso: selftest | receive | discover | send --to HOST --pin N --url U');
      exit(64);
  }
}

class _Tv {
  _Tv({int durationMs = 1500, String? pin = '123456'})
      : player = SimulatedPlayer(durationMs: durationMs) {
    server = CastReceiverServer(
      deviceName: 'Sonda',
      pin: pin,
      tvId: 'sonda',
      helloBuilder: () => CastHello(
          name: 'Sonda',
          deviceId: 'sonda',
          caps: player.caps,
          session: session.info),
    );
    session = CastReceiverSession(
        server: server,
        port: player,
        heartbeat: const Duration(milliseconds: 250),
        finishedGrace: const Duration(milliseconds: 500));
  }
  final SimulatedPlayer player;
  late final CastReceiverServer server;
  late final CastReceiverSession session;

  Future<void> close() async {
    await session.dispose();
    await server.stop();
    server.dispose();
    player.dispose();
  }
}

CastLoadSpec _spec(List<CastQueueItem> queue,
        {String type = 'series', int startMs = 0}) =>
    CastLoadSpec(
      contentType: type,
      url: type == 'series' ? 'http://127.0.0.1:9' : '',
      username: 'u',
      password: 'p',
      deviceId: 'sonda-movil',
      seriesId: type == 'series' ? 'S' : '',
      queue: queue,
      index: 0,
      startPositionMs: startMs,
    );

Future<bool> _selftest() async {
  var good = true;
  Future<void> check(String name, bool Function() ok,
      {int seconds = 5}) async {
    final watch = Stopwatch()..start();
    while (!ok() && watch.elapsed.inSeconds < seconds) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final passed = ok();
    good = good && passed;
    stdout.writeln(
        '${passed ? 'OK  ' : 'FALLO'} $name (${watch.elapsedMilliseconds} ms)');
  }

  final tv = _Tv();
  await tv.server.startServer();
  const hello = CastHello(name: 'Sonda móvil', deviceId: 'sonda-movil');
  final queue = [
    for (var i = 1; i <= 3; i++)
      CastQueueItem(id: 'e$i', title: 'Episodio $i', ext: 'mkv')
  ];

  final phone = CastSenderChannel()..localHello = hello;
  final items = <String>[], ends = <String>[], tracks = <Object>[];
  phone.onItem.listen((m) => items.add(m['id'] as String));
  phone.onTracks.listen(tracks.add);
  phone.onItemEnd.listen((e) {
    ends.add(e.item.id);
    phone.ackItemEnd(e.key);
  });
  await phone.connect('127.0.0.1', tv.server.port);
  final paired = await phone.pair('123456');
  await check('empareja y negocia v2', () => paired && phone.isV2);
  await phone.sendQueueLoad(_spec(queue));
  await check('abre el primero', () => tv.session.current?.id == 'e1');
  phone.sendCommand(CmdType.selectSubtitle, {'id': '3'});
  await check('lista y cambia pistas',
      () => tracks.isNotEmpty && tv.player.subtitleId == '3');
  await check('avanza sola al segundo', () => items.contains('e2'));
  await phone.close();
  await check('avanza sin móvil al tercero',
      () => tv.session.current?.id == 'e3');

  final again = CastSenderChannel()..localHello = hello;
  final states = <CastReceiverState>[];
  again.onState.listen((m) => states.add(CastReceiverState.fromJson(m)));
  again.onItemEnd.listen((e) {
    ends.add(e.item.id);
    again.ackItemEnd(e.key);
  });
  await again.connect('127.0.0.1', tv.server.port);
  await again.pair('123456');
  await check('reconecta y recupera lo que suena',
      () => states.any((s) => s.itemId == 'e3'));
  await check('recibe los cierres pendientes, una vez cada uno',
      () => ends.length == 3 && ends.toSet().length == 3);
  await check('al agotar la cola cierra', () => !tv.player.isOpen);
  await again.close();

  final old = CastSenderChannel();
  await old.connect('127.0.0.1', tv.server.port);
  await old.pair('123456');
  await old.sendLoad(
      channelId: '77',
      contentType: 'vod',
      url: 'http://127.0.0.1:9',
      username: 'u',
      password: 'p',
      ext: 'mp4');
  await check('un móvil v1 envía un título', () => tv.player.isOpen);
  await old.close();
  await tv.close();
  stdout.writeln(good ? 'Todo correcto' : 'Hay fallos');
  return good;
}

Future<void> _receive(int port) async {
  final tv = _Tv(durationMs: 60000, pin: null); // código al azar
  await tv.server
      .startServer(preferredPort: port, addresses: await castLanAddresses());
  stdout.writeln('Puerto ${tv.server.port} · código ${tv.server.pin}');
  tv.session.notices
      .listen((n) => stdout.writeln('${n.kind.name} ${n.detail}'));
  Timer.periodic(const Duration(seconds: 5), (_) {
    final it = tv.session.current;
    if (it != null) stdout.writeln('${it.title} ${tv.player.pos ~/ 1000}s');
  });
}

Future<void> _send({
  required String to,
  required String pin,
  required List<String> urls,
  required int startMs,
  required bool secure,
}) async {
  final target = Uri.parse('tcp://$to');
  final phone = CastSenderChannel()
    ..localHello = const CastHello(name: 'Sonda', deviceId: 'sonda-movil');
  phone.onState.listen((m) => stdout.writeln('estado ${jsonEncode(m)}'));
  phone.onItem.listen((m) => stdout.writeln('elemento ${m['title']}'));
  phone.onTracks.listen((m) => stdout.writeln('pistas ${jsonEncode(m)}'));
  phone.onQueue.listen((m) => stdout.writeln('cola ${jsonEncode(m)}'));
  phone.onItemEnd.listen((e) {
    stdout.writeln('fin de ${e.item.title} en ${e.posMs} ms');
    phone.ackItemEnd(e.key);
  });
  phone.onDisconnected = () => exit(0);
  await phone.connect(
      target.host, target.hasPort ? target.port : kCastDefaultPort,
      secure: secure);
  if (!await phone.pair(pin)) {
    stderr.writeln('Código incorrecto');
    exit(1);
  }
  stdout.writeln(phone.isV2 ? 'TV con protocolo 2' : 'TV con protocolo 1');
  if (phone.isV2) {
    await phone.sendQueueLoad(_spec([
      for (final (i, url) in urls.indexed)
        CastQueueItem(id: 'u$i', title: 'Prueba ${i + 1}', url: url)
    ], type: 'file', startMs: startMs));
  } else {
    await phone.sendLoad(
        channelId: 'u0',
        contentType: 'file',
        url: urls.first,
        username: '',
        password: '',
        startPositionMs: startMs);
  }
  stdin
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen((line) async {
    final command = switch (line.trim()) {
      'p' => CmdType.playPause,
      'n' => CmdType.next,
      'b' => CmdType.prev,
      't' => CmdType.getTracks,
      'q' => CmdType.getQueue,
      's' => CmdType.stop,
      _ => null,
    };
    if (command != null) phone.sendCommand(command);
  });
}
