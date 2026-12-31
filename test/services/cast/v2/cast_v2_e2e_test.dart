// Protocolo v2 de extremo a extremo: emisor y receptor REALES por 127.0.0.1 en
// el mismo proceso, con un reproductor simulado detrás del receptor.

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/cast/cast_events.dart';
import 'package:rensi_iptv/services/cast/cast_protocol.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart';
import 'package:rensi_iptv/services/cast/cast_receiver_server.dart';
import 'package:rensi_iptv/services/cast/cast_receiver_session.dart';
import 'package:rensi_iptv/services/cast/cast_sender_channel.dart';

import '../../../../tool/castqa/simulated_player.dart';

class _Tv {
  _Tv({bool canEditQueue = true, bool v2 = true}) {
    player = SimulatedPlayer(autoRun: false, canEditQueue: canEditQueue);
    server = CastReceiverServer(
      deviceName: 'Salón',
      pin: '123456',
      tvId: 'tv-1',
      helloBuilder: v2
          ? () => CastHello(
              name: 'Salón',
              deviceId: 'tv-1',
              caps: player.caps,
              trakt: CastTrakt.connected,
              session: session.info)
          : null,
    );
    session = CastReceiverSession(
      server: server,
      port: player,
      playlistIdFor: (_) => 'lista-tv',
      heartbeat: const Duration(milliseconds: 200),
      finishedGrace: const Duration(milliseconds: 300),
      errorGrace: const Duration(milliseconds: 300),
      startTimeout: const Duration(seconds: 2),
      retryDelay: const Duration(milliseconds: 500),
    );
  }
  late final SimulatedPlayer player;
  late final CastReceiverServer server;
  late final CastReceiverSession session;

  Future<void> start() => server.startServer();

  Future<void> close() async {
    await session.dispose();
    await server.stop();
    server.dispose();
    player.dispose();
  }
}

class _Phone {
  _Phone({this.did = 'movil-A', this.v2 = true});
  final String did;
  final bool v2;
  final channel = CastSenderChannel();
  final states = <CastReceiverState>[];
  final items = <String>[];
  final ends = <CastItemEnd>[];
  final tracks = <Map<String, dynamic>>[];
  final queues = <Map<String, dynamic>>[];
  int endedCount = 0;
  int completedCount = 0;
  bool superseded = false;
  bool ack = true;

  Future<void> connect(_Tv tv, {String? token}) async {
    channel
      ..localHello = v2 ? CastHello(name: 'Pixel', deviceId: did) : null
      ..onEnded = (() => endedCount++)
      ..onCompleted = (() => completedCount++)
      ..onSuperseded = (() => superseded = true);
    channel.onState.listen((m) => states.add(CastReceiverState.fromJson(m)));
    channel.onItem.listen((m) => items.add(m['id'] as String));
    channel.onTracks.listen(tracks.add);
    channel.onQueue.listen(queues.add);
    channel.onItemEnd.listen((e) {
      ends.add(e);
      if (ack) channel.ackItemEnd(e.key);
    });
    await channel.connect('127.0.0.1', tv.server.port);
    expect(
        await (token == null ? channel.pair('123456') : channel.resume(token)),
        isTrue);
  }

  Future<void> load(int count, {int index = 0, String ct = 'series', bool autoNext = true}) =>
      channel.sendQueueLoad(CastLoadSpec(
        contentType: ct,
        url: 'http://h:80',
        username: 'u',
        password: 'p',
        deviceId: did,
        seriesId: 'S',
        index: index,
        autoNext: autoNext,
        queue: _episodes(count),
      ));
}

List<CastQueueItem> _episodes(int n, {int from = 1}) => [
      for (var i = from; i < from + n; i++)
        CastQueueItem(
            id: 'e$i', title: 'Episodio $i', ext: 'mkv', season: 1, episode: i)
    ];

Future<void> _until(bool Function() ok, [String? why]) async {
  final limit = DateTime.now().add(const Duration(seconds: 4));
  while (!ok()) {
    if (DateTime.now().isAfter(limit)) fail(why ?? 'no se cumplió a tiempo');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 80));

void main() {
  late _Tv tv;
  setUp(() async {
    tv = _Tv();
    await tv.start();
  });
  tearDown(() async {
    CastTrakt.isConnected = null;
    await tv.close();
  });

  Future<_Phone> phoneWith(int count, {int index = 0, bool autoNext = true}) async {
    final p = _Phone();
    await p.connect(tv);
    await p.load(count, index: index, autoNext: autoNext);
    await _until(() => tv.player.isOpen);
    await _until(() => p.states.any((s) => s.playing && !s.buffering));
    return p;
  }

  test('negociación: los dos se reconocen v2 y la TV da nombre y capacidades',
      () async {
    final p = _Phone();
    await p.connect(tv);
    expect(p.channel.isV2, isTrue);
    expect(p.channel.peerHello!.name, 'Salón');
    expect(p.channel.peerHello!.caps, contains(CastCap.queue));
    expect(tv.server.activePeer!.name, 'Pixel');
  });

  test('cola de 3: la TV avanza SOLA hasta el final con el móvil desconectado',
      () async {
    final p = await phoneWith(3);
    expect(tv.player.openedUrls.single, 'http://h:80/series/u/p/e1.mkv');
    await p.channel.close(); // modo avión
    await _settle();
    tv.player.advance(60000);
    await _settle();
    expect(tv.session.current!.id, 'e2');
    tv.player.advance(60000);
    await _settle();
    expect(tv.session.current!.id, 'e3');
    expect(tv.player.openedUrls.last, 'http://h:80/series/u/p/e3.mkv');
    tv.player.advance(60000);
    // Al agotar la cola la TV cierra el reproductor y vuelve a donde estaba.
    await _until(() => !tv.player.isOpen);
    await _until(() => !tv.session.isActive);
  });

  test('avance: el móvil recibe `item` y el cierre del anterior como visto',
      () async {
    final p = await phoneWith(3);
    tv.player.advance(60000);
    await _until(() => p.items.contains('e2'));
    await _until(() => p.ends.isNotEmpty);
    expect(p.ends.single.item.id, 'e1');
    expect(p.ends.single.reason, CastEndReason.eof);
    expect(p.ends.single.completed, isTrue);
    await _until(() => p.states.last.itemId == 'e2');
    expect(p.states.last.index, 1);
    expect(p.states.last.count, 3);
  });

  test('next, prev, jump; next en el último no hace nada y prev en el primero '
      'reinicia', () async {
    final p = await phoneWith(3);
    p.channel.sendCommand(CmdType.next);
    await _until(() => tv.session.current!.id == 'e2');
    p.channel.sendCommand(CmdType.prev);
    await _until(() => tv.session.current!.id == 'e1');
    tv.player.advance(20000);
    p.channel.sendCommand(CmdType.prev);
    await _until(() => tv.player.log.contains('seek 0'));
    expect(tv.session.current!.id, 'e1');
    p.channel.sendCommand(CmdType.jump, {'id': 'e3'});
    await _until(() => tv.session.current!.id == 'e3');
    final log = tv.player.log.length;
    p.channel.sendCommand(CmdType.next);
    await _settle();
    expect(tv.session.current!.id, 'e3');
    expect(tv.player.log.length, log);
  });

  test('cambio con el mando de la TV: el móvil se entera', () async {
    final p = await phoneWith(3);
    tv.player.jump(2);
    await _until(() => p.items.contains('e3'));
    expect(tv.session.index, 2);
    expect(tv.player.log.where((l) => l.startsWith('open')).length, 1,
        reason: 'la sesión sigue al reproductor, no lo reabre');
  });

  test('añadir, insertar y quitar de la cola', () async {
    final p = await phoneWith(2);
    await p.channel
        .sendQueueItems(CmdType.queueAppend, _episodes(3)); // e1,e2 repetidos
    await _until(() => tv.session.queue.length == 3);
    await p.channel.sendQueueItems(CmdType.queueInsert, _episodes(1, from: 9),
        at: 1);
    await _until(() => tv.session.queue.length == 4);
    expect(tv.session.queue.map((e) => e.id), ['e1', 'e9', 'e2', 'e3']);
    p.channel.sendCommand(CmdType.queueRemove, {'id': 'e2'});
    await _until(() => tv.session.queue.length == 3);
    p.channel.sendCommand(CmdType.queueRemove, {'id': 'e1'}); // el que suena
    await _settle();
    expect(tv.session.queue.map((e) => e.id), ['e1', 'e9', 'e3']);
    await _until(() => p.queues.isNotEmpty);
    expect((p.queues.last['items'] as List).length, 3);
    expect(p.queues.last.toString(), isNot(contains('http://h')));
  });

  test('reproductor que no edita su cola: el orden de la TV manda igual',
      () async {
    await tv.close();
    tv = _Tv(canEditQueue: false);
    await tv.start();
    final p = await phoneWith(2);
    await p.channel.sendQueueItems(CmdType.queueInsert, _episodes(1, from: 9),
        at: 1);
    await _until(() => tv.session.queue.length == 3);
    tv.player.advance(60000); // el reproductor cree que toca e2
    await _until(() => tv.session.current!.id == 'e9');
    expect(tv.player.current!.id, 'e9');
    await p.channel.sendQueueItems(CmdType.queueAppend, _episodes(1, from: 3));
    await _until(() => tv.session.queue.length == 4);
    tv.player.advance(60000);
    await _until(() => tv.player.current!.id == 'e2');
    tv.player.advance(60000); // último de SU cola, pero la nuestra tiene e3
    await _until(() => tv.player.current!.id == 'e3');
  });

  test('añadir episodios cuando la cola ya se agotó la reanuda', () async {
    final p = await phoneWith(1);
    tv.player.advance(60000);
    await _until(() => p.completedCount == 1);
    await p.channel.sendQueueItems(CmdType.queueAppend, _episodes(1, from: 2));
    await _until(() => tv.player.current?.id == 'e2');
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(tv.player.isOpen, isTrue, reason: 'ya no toca cerrar');
    expect(p.ends.where((e) => e.item.id == 'e1').length, 1,
        reason: 'el final de e1 se cuenta una vez');
  });

  test('«siguiente automático» apagado: el siguiente queda listo y en pausa',
      () async {
    await phoneWith(2, autoNext: false);
    tv.player.advance(60000);
    await _until(() => tv.session.current!.id == 'e2');
    // El motor no repite «reproduciendo» al encadenar: se pausa al avanzar.
    expect(tv.player.playing, isTrue);
    tv.player.advance(200);
    await _until(() => !tv.player.playing);
    await _settle();
    expect(tv.session.state.playing, isFalse);
    expect(tv.player.pos, 200);
  });

  test('pistas: se listan con detalle y el cambio se confirma en < 1 s',
      () async {
    final p = await phoneWith(1);
    await _until(() => p.tracks.isNotEmpty);
    final audio = [
      for (final t in p.tracks.last['audio'] as List)
        CastTrackInfo.fromJson(t as Map<String, dynamic>)
    ];
    expect(audio.map((t) => t.lang), ['spa', 'eng']);
    expect(audio[1].channels, 6);
    expect(audio[0].selected, isTrue);
    final t0 = DateTime.now();
    p.channel.sendCommand(CmdType.selectAudio, {'id': '2'});
    await _until(
        () => (p.tracks.last['audio'] as List)[1]['sel'] == true);
    expect(DateTime.now().difference(t0), lessThan(const Duration(seconds: 1)));
    p.channel.sendCommand(CmdType.selectSubtitle, {'id': '3'});
    await _until(() => tv.player.subtitleId == '3');
    p.channel.sendCommand(CmdType.selectSubtitle, {'id': ''});
    await _until(() => tv.player.subtitleId == '');
    p.channel.sendCommand(
        CmdType.subExt, {'url': 'http://10.0.0.2:4000/s/1.srt', 'title': 'x'});
    await _until(() => tv.player.externalSubtitle != null);
    p.channel.sendCommand(CmdType.subExt, {'url': 'file:///etc/hosts'});
    await _settle();
    expect(tv.player.externalSubtitle, 'http://10.0.0.2:4000/s/1.srt');
  });

  test('velocidad, retardos, volumen, pausa explícita y búsqueda', () async {
    final p = await phoneWith(1);
    p.channel
      ..sendCommand(CmdType.rate, {'x': 1.5})
      ..sendCommand(CmdType.subDelay, {'ms': -250})
      ..sendCommand(CmdType.audioDelay, {'ms': 100})
      ..sendCommand(CmdType.setVolume, {'v': 35})
      ..sendCommand(CmdType.pause)
      ..sendCommand(CmdType.pause) // idempotente: no reanuda
      ..sendCommand(CmdType.seek, {'ms': 30000});
    await _until(() {
      final s = p.states.last;
      return s.rate == 1.5 &&
          s.subDelayMs == -250 &&
          s.audioDelayMs == 100 &&
          s.volume == 35 &&
          !s.playing &&
          s.posMs == 30000;
    });
    expect(tv.player.playing, isFalse);
    expect(tv.player.subDelay, -250);
  });

  test('corte de red: al volver, el mismo móvil recupera estado, elemento y lo '
      'que se perdió', () async {
    final p = await phoneWith(3);
    final token = p.channel.issuedToken!;
    await p.channel.close();
    await _settle();
    tv.player.advance(60000); // e1 termina sin nadie mirando
    await _settle();
    tv.player.advance(15000);

    final again = _Phone();
    final t0 = DateTime.now();
    await again.connect(tv, token: token);
    expect(again.channel.peerHello!.session!.ownerDeviceId, 'movil-A');
    await _until(() => again.states.isNotEmpty && again.items.isNotEmpty);
    expect(DateTime.now().difference(t0), lessThan(const Duration(seconds: 3)));
    expect(again.states.last.itemId, 'e2');
    expect(again.states.last.posMs, 15000);
    expect(tv.player.log.where((l) => l.startsWith('open')).length, 1,
        reason: 'reconectar no reinicia la reproducción');
    await _until(() => again.ends.isNotEmpty);
    expect(again.ends.single.item.id, 'e1');
    expect(again.ends.single.agoMs, greaterThanOrEqualTo(0));

    // Confirmado: una tercera conexión ya no lo repite.
    await _settle();
    await again.channel.close();
    final third = _Phone();
    await third.connect(tv, token: token);
    await _until(() => third.states.isNotEmpty);
    await _settle();
    expect(third.ends, isEmpty);
  });

  test('otro móvil que solo se empareja no roba el estado; si envía, gana y el '
      'primero lo sabe', () async {
    final a = await phoneWith(2);
    final b = _Phone(did: 'movil-B');
    await b.connect(tv);
    await _settle();
    a.states.clear();
    b.states.clear();
    tv.player.togglePlay();
    await _until(() => a.states.isNotEmpty);
    expect(b.states, isEmpty);
    expect(b.ends, isEmpty);
    await b.load(1);
    await _until(() => a.superseded);
    expect(a.channel.supersededBy, 'Pixel');
    await _until(() => b.states.isNotEmpty);
  });

  test('stop cierra de verdad, avisa y registra la posición', () async {
    final p = await phoneWith(2);
    tv.player.advance(30000);
    p.channel.sendCommand(CmdType.stop);
    await _until(() => p.endedCount == 1);
    expect(tv.player.isOpen, isFalse);
    expect(tv.session.isActive, isFalse);
    expect(p.ends.single.reason, CastEndReason.stopped);
    expect(p.ends.single.posMs, 30000);
    p.channel.sendCommand(CmdType.getState);
    await _until(() => p.endedCount == 2,
        'a un móvil despistado se le dice que ya no hay sesión');
  });

  test('error: viaja con código y la TV no se queda en la pantalla de error',
      () async {
    final p = await phoneWith(1);
    tv.player.broken.add('e1'); // el reintento tampoco sirve
    tv.player.fail('HTTP error 403 Forbidden');
    await _until(() => p.states.last.errorCode == CastErrorCode.forbidden);
    await _until(() => !tv.player.isOpen);
    await _until(() => p.endedCount == 1);
  });

  test('error y reintento desde el móvil: vuelve a abrir donde estaba', () async {
    final p = await phoneWith(1);
    tv.player.advance(20000);
    tv.player.fail('Connection reset');
    await _until(() => p.states.last.errorCode == CastErrorCode.network);
    p.channel.sendCommand(CmdType.play);
    await _until(() => tv.player.log.last == 'open e1@20000');
    await _until(() => p.states.last.errorCode == null);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(tv.player.isOpen, isTrue);
  });

  test('un solo aparato registra en Trakt: la TV si lo tiene conectado',
      () async {
    final events = <CastPlaybackEvent>[];
    final sub = CastEvents.stream.listen(events.add);
    addTearDown(sub.cancel);
    CastTrakt.isConnected = () => true;
    await phoneWith(2);
    expect(CastEvents.sessionActive, isTrue);
    tv.player.advance(60000);
    await _settle();
    final done = events.where((e) => e.type == CastEventType.completed);
    expect(done.single.item.id, 'e1');
    expect(done.single.role, CastRole.tv);
    expect(events.every((e) => e.reportsToTrakt), isTrue);
    events.clear();
    // Se decide por sesión: el siguiente envío ya lo registra el teléfono.
    CastTrakt.isConnected = () => false;
    tv.player.advance(60000);
    await _settle();
    expect(events.every((e) => e.reportsToTrakt), isTrue);
    events.clear();
    await phoneWith(1);
    tv.player.advance(60000);
    await _settle();
    expect(events.where((e) => e.type == CastEventType.completed), isNotEmpty);
    expect(events.any((e) => e.reportsToTrakt), isFalse);
  });

  group('compatibilidad', () {
    test('móvil v1 → TV v2: un título, como siempre, sin mensajes v2', () async {
      final p = _Phone(v2: false);
      await p.connect(tv);
      expect(p.channel.isV2, isFalse);
      await p.channel.sendLoad(
          channelId: '42',
          contentType: 'series',
          url: 'http://h:80',
          username: 'u',
          password: 'p',
          title: 'Ep',
          ext: 'mp4',
          startPositionMs: 5000);
      await _until(() => tv.player.isOpen);
      expect(tv.player.openedUrls.single, 'http://h:80/series/u/p/42.mp4');
      expect(tv.player.log.first, 'open 42@5000');
      await _until(() => p.states.any((s) => s.itemId == '42'));
      p.channel.sendCommand(CmdType.playPause);
      await _until(() => !tv.player.playing);
      p.channel.sendCommand(CmdType.playPause);
      await _until(() => tv.player.playing);
      tv.player.advance(60000);
      await _until(() => p.completedCount == 1);
      expect(p.items, isEmpty);
      expect(p.ends, isEmpty);
      // El móvil v1 encadena reenviando el LOAD: la TV no se cierra antes.
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(tv.player.isOpen, isTrue);
      await p.channel.sendLoad(
          channelId: '43',
          contentType: 'series',
          url: 'http://h:80',
          username: 'u',
          password: 'p');
      await _until(() => tv.player.current!.id == '43');
    });

    test('móvil v2 → TV v1: se detecta sin espera y el LOAD v1 funciona',
        () async {
      await tv.close();
      tv = _Tv(v2: false);
      await tv.start();
      final p = _Phone();
      final t0 = DateTime.now();
      await p.connect(tv);
      expect(DateTime.now().difference(t0),
          lessThan(const Duration(milliseconds: 1500)));
      expect(p.channel.isV2, isFalse);
      await p.channel.sendLoad(
          channelId: '42',
          contentType: 'vod',
          url: 'http://h:80',
          username: 'u',
          password: 'p');
      await _until(() => p.states.isNotEmpty);
      expect(p.items, isEmpty);
    });
  });

  test('puerto preferido ocupado: usa otro', () async {
    final other = CastReceiverServer(deviceName: 'X');
    final port = await other.startServer(preferredPort: tv.server.port);
    expect(port, isNot(tv.server.port));
    await other.stop();
  });
}
