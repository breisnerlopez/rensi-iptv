// Teléfono → TV: si la TV ya tiene la lista, el LOAD va sin dirección, usuario
// ni clave y la TV usa los suyos. Con una TV anterior (2.24.1), o que no tiene
// esa lista, viajan como siempre: sin ellos no podría reproducir.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart';
import 'package:rensi_iptv/services/cast/cast_receiver_server.dart';
import 'package:rensi_iptv/services/cast/cast_sender_channel.dart';

final _source = castSourceKey(url: 'http://proveedor.example', username: 'ana');

void main() {
  late CastReceiverServer server;
  late List<CastLoadRequest> loads;
  final channels = <CastSenderChannel>[];

  /// Una TV; [has] = las listas que tiene (y anuncia); [announces] = si es de
  /// las que lo dicen en el saludo (una 2.24.1 no).
  Future<void> tv({Set<String> has = const {}, bool announces = true}) async {
    loads = [];
    server = CastReceiverServer(
      deviceName: 'TV',
      pin: '123456',
      helloBuilder: () => CastHello(name: 'TV', caps: {
        CastCap.queue,
        if (announces)
          for (final s in has) CastCap.hasSource(s),
      }),
      sourceResolver: (source) async => has.contains(source)
          ? (
              url: 'http://proveedor.example',
              username: 'ana',
              password: 'clave-de-la-tv'
            )
          : null,
    );
    server.onLoad.listen(loads.add);
    await server.startServer();
  }

  tearDown(() async {
    for (final c in channels) {
      await c.close();
    }
    channels.clear();
    await server.stop();
    server.dispose();
  });

  Future<CastSenderChannel> phone() async {
    final c = CastSenderChannel()
      ..localHello = const CastHello(name: 'Pixel', deviceId: 'pixel');
    channels.add(c);
    await c.connect('127.0.0.1', server.port);
    expect(await c.pair('123456'), isTrue);
    // El saludo de la TV llega tras emparejar.
    for (var i = 0; i < 100 && !c.peerHasSource(_source) && i < 20; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    return c;
  }

  Future<void> send(CastSenderChannel c, {String? source}) async {
    await c.sendQueueLoad(CastLoadSpec(
        contentType: 'vod',
        url: 'http://proveedor.example',
        username: 'ana',
        password: 'clave-del-telefono',
        deviceId: 'pixel',
        source: source ?? _source,
        queue: [CastQueueItem(id: '7', title: 'Una película', ext: 'mkv')]));
    for (var i = 0; i < 100 && loads.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  test('la TV tiene la lista: nada de credenciales por el cable, usa las suyas',
      () async {
    await tv(has: {_source});
    final c = await phone();
    expect(c.peerHasSource(_source), isTrue);
    await send(c);
    expect(loads.single.channelId, '7');
    expect(loads.single.url, 'http://proveedor.example');
    expect(loads.single.username, 'ana');
    expect(loads.single.password, 'clave-de-la-tv',
        reason: 'la del teléfono no viajó');
  });

  test('una TV anterior (no anuncia listas): viajan como siempre', () async {
    await tv(has: {_source}, announces: false);
    final c = await phone();
    expect(c.peerHasSource(_source), isFalse);
    await send(c);
    expect(loads.single.password, 'clave-del-telefono');
  });

  test('la TV no tiene ESA lista: viajan (sin ellas no podría reproducir)',
      () async {
    await tv(has: {castSourceKey(url: 'http://otro.example', username: 'x')});
    final c = await phone();
    await send(c);
    expect(loads.single.password, 'clave-del-telefono');
  });

  test('un teléfono anterior manda sus credenciales a una TV nueva: valen las '
      'que manda', () async {
    await tv(has: {_source});
    final c = await phone();
    // Un 2.24.1 no mira el saludo: su LOAD no lleva huella y sí credenciales.
    await send(c, source: '');
    expect(loads.single.password, 'clave-del-telefono');
  });

  test('LOAD sin credenciales a una TV que ya no tiene la lista: no reproduce '
      'nada ni se inventa credenciales', () async {
    var has = {_source};
    loads = [];
    server = CastReceiverServer(
      deviceName: 'TV',
      pin: '123456',
      helloBuilder: () =>
          CastHello(name: 'TV', caps: {CastCap.queue, CastCap.hasSource(_source)}),
      sourceResolver: (s) async => has.contains(s)
          ? (url: 'http://proveedor.example', username: 'ana', password: 'p')
          : null,
    );
    server.onLoad.listen(loads.add);
    await server.startServer();
    final c = await phone();
    has = {}; // se borró la lista tras el saludo
    await send(c);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(loads, isEmpty);
  });
}
