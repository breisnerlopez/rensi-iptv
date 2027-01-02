// Teléfono → TV sin que viajen dirección, usuario ni clave: solo si quien envía
// PRUEBA que tiene esa misma lista (con su clave), y la prueba vale solo para
// esta conexión. Sin prueba válida, el LOAD tiene que traer credenciales como
// siempre. Con una TV anterior (2.24.1) viajan directamente.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart';
import 'package:rensi_iptv/services/cast/cast_receiver_server.dart';
import 'package:rensi_iptv/services/cast/cast_sender_channel.dart';

typedef _List = ({String url, String username, String password});

const _mine = (
  url: 'http://proveedor.example',
  username: 'ana',
  password: 'clave-buena'
);
const _other = (
  url: 'http://otra-lista.example',
  username: 'padres',
  password: 'solo-la-tv-la-sabe'
);

void main() {
  late CastReceiverServer server;
  late List<CastLoadRequest> loads;
  final channels = <CastSenderChannel>[];

  Future<void> tv({List<_List> has = const [], bool modern = true}) async {
    loads = [];
    server = CastReceiverServer(
      deviceName: 'TV',
      pin: '123456',
      helloBuilder: () => CastHello(
          name: 'TV', caps: {CastCap.queue, if (modern) CastCap.loadProof}),
      sourceResolver: modern
          ? (matches) async {
              for (final l in has) {
                if (matches(l.url, l.username, l.password)) return l;
              }
              return null;
            }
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

  Future<void> settle([bool Function()? until]) async {
    for (var i = 0; i < 60 && !(until?.call() ?? false); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  Future<CastSenderChannel> phone() async {
    final c = CastSenderChannel()
      ..localHello = const CastHello(name: 'Pixel', deviceId: 'pixel');
    channels.add(c);
    await c.connect('127.0.0.1', server.port);
    expect(await c.pair('123456'), isTrue);
    await settle(() => c.peerLoadProof);
    return c;
  }

  CastLoadSpec spec(_List list, {String id = '7'}) => CastLoadSpec(
      contentType: 'vod',
      url: list.url,
      username: list.username,
      password: list.password,
      deviceId: 'pixel',
      queue: [CastQueueItem(id: id, title: 'Una película', ext: 'mkv')]);

  test('el saludo de la TV no dice qué listas tiene', () async {
    await tv(has: [_mine, _other]);
    final c = await phone();
    final caps = c.peerHello!.caps;
    expect(caps, contains(CastCap.loadProof));
    expect(caps.where((x) => x.startsWith('src')), isEmpty);
    expect(jsonEncode(c.peerHello!.toJson()), isNot(contains('proveedor')));
  });

  test('las dos tienen la lista: no viaja nada y la TV usa lo suyo', () async {
    await tv(has: [_mine]);
    final c = await phone();
    await c.sendQueueLoad(spec(_mine));
    await settle(() => loads.isNotEmpty);
    expect(loads.single.channelId, '7');
    expect(loads.single.url, _mine.url);
    expect(loads.single.password, _mine.password);
    expect(c.loadsResent, 0, reason: 'a la primera, sin credenciales');
  });

  test('la TV no tiene esa lista: pide credenciales y el teléfono repite el '
      'LOAD con ellas (el uso de siempre)', () async {
    await tv(has: [_other]);
    final c = await phone();
    await c.sendQueueLoad(spec(_mine));
    await settle(() => loads.isNotEmpty);
    expect(c.loadsResent, 1);
    expect(loads.single.password, _mine.password);
  });

  test('una TV anterior: las credenciales viajan directamente', () async {
    await tv(has: [_mine], modern: false);
    final c = await phone();
    expect(c.peerLoadProof, isFalse);
    await c.sendQueueLoad(spec(_mine));
    await settle(() => loads.isNotEmpty);
    expect(c.loadsResent, 0);
    expect(loads.single.password, _mine.password);
  });

  group('hostil: un emparejado con cliente modificado', () {
    /// Un LOAD hecho a mano: sin credenciales y con la prueba que se quiera.
    Future<String?> bare(CastSenderChannel c, String proof,
        {String id = '7'}) async {
      final errors = <String>[];
      final sub = c.onRawError.listen(errors.add);
      await c.sendRawBareLoad(id: id, proof: proof);
      await settle(() => errors.isNotEmpty || loads.isNotEmpty);
      await sub.cancel();
      return errors.isEmpty ? null : errors.first;
    }

    test('sin prueba, o con una inventada: no reproduce nada con las '
        'credenciales de la TV', () async {
      await tv(has: [_mine, _other]);
      final c = await phone();
      expect(await bare(c, ''), isNotNull);
      expect(await bare(c, 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'),
          CastErrorCode.needCreds);
      expect(loads, isEmpty);
    });

    test('conoce dirección y usuario de la otra lista de la TV pero no su '
        'clave: rechazado (también un id enumerado de esa lista)', () async {
      await tv(has: [_mine, _other]);
      final c = await phone();
      final key = await c.sessionKeyBytesForTest();
      final guess = loadSourceProof(key,
          url: _other.url, username: _other.username, password: 'adivinada');
      for (final id in ['1', '2', '999']) {
        expect(await bare(c, guess, id: id), CastErrorCode.needCreds);
      }
      expect(loads, isEmpty);
    });

    test('una prueba válida capturada en otra conexión no sirve en esta',
        () async {
      await tv(has: [_mine]);
      final a = await phone();
      final good = loadSourceProof(await a.sessionKeyBytesForTest(),
          url: _mine.url, username: _mine.username, password: _mine.password);
      final b = await phone();
      expect(await bare(b, good), CastErrorCode.needCreds);
      expect(loads, isEmpty);
      // En la suya, sí.
      expect(await bare(a, good), isNull);
      expect(loads, hasLength(1));
    });

    test('no sirve para probar claves: a la quinta prueba fallada esa conexión '
        'ya no casa ni con la buena', () async {
      await tv(has: [_mine]);
      final c = await phone();
      final key = await c.sessionKeyBytesForTest();
      for (var i = 0; i < CastReceiverServer.maxFailedProofs; i++) {
        expect(
            await bare(
                c,
                loadSourceProof(key,
                    url: _mine.url, username: _mine.username, password: 'p$i')),
            CastErrorCode.needCreds);
      }
      final good = loadSourceProof(key,
          url: _mine.url, username: _mine.username, password: _mine.password);
      expect(await bare(c, good), CastErrorCode.needCreds);
      expect(loads, isEmpty);
    });
  });

  test('la prueba cambia con la clave de la lista y con la conexión', () {
    String p(List<int> k, String pass) => loadSourceProof(k,
        url: 'http://H.example/', username: 'ana', password: pass);
    final k1 = List.filled(32, 1), k2 = List.filled(32, 2);
    expect(p(k1, 'a'), p(k1, 'a'));
    expect(p(k1, 'a'), isNot(p(k1, 'b')));
    expect(p(k1, 'a'), isNot(p(k2, 'a')));
    expect(
        p(k1, 'a'),
        loadSourceProof(k1,
            url: 'http://h.example', username: 'ana', password: 'a'),
        reason: 'misma lista escrita de otra forma');
    expect(p(k1, 'a'), hasLength(43));
  });
}
