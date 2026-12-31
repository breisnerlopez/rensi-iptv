// Codificación del protocolo v2: ida y vuelta, tolerancia a basura y tamaños.
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/cast/cast_protocol.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart';

Map<String, dynamic> _wire(Map<String, dynamic> m) =>
    jsonDecode(jsonEncode(m)) as Map<String, dynamic>;

void main() {
  test('hello: ida y vuelta con capacidades y sesión', () {
    final h = CastHello.fromJson(_wire(const CastHello(
      caps: {CastCap.queue, CastCap.rate},
      name: 'Salón',
      deviceId: 'tv-1',
      trakt: true,
      source: 'abc',
      session: CastSessionInfo(
          id: 's1', ownerDeviceId: 'movil', contentType: 'series', itemId: '7'),
    ).toJson()));
    expect(h.isV2, isTrue);
    expect(h.caps, {CastCap.queue, CastCap.rate});
    expect(h.name, 'Salón');
    expect(h.trakt, isTrue);
    expect(h.session!.ownerDeviceId, 'movil');
    expect(h.session!.itemId, '7');
  });

  test('hello ausente de versión o con tipos raros → v1 y no lanza', () {
    final h = CastHello.fromJson(
        {'caps': 'x', 'name': 3, 'did': [], 'trakt': 'sí', 'ses': 9});
    expect(h.isV2, isFalse);
    expect(h.caps, isEmpty);
    expect(h.name, '');
    expect(h.trakt, isFalse);
    expect(h.session, isNull);
  });

  test('elemento de cola: ida y vuelta, y sin URL cuando no debe viajar', () {
    const it = CastQueueItem(
      id: 'http://s/1.mkv',
      historyId: 'h1',
      title: 'Piloto',
      seriesTitle: 'Serie',
      ext: 'mkv',
      season: 1,
      episode: 3,
      durationMs: 1000,
      image: 'https://img/x.jpg',
      url: 'http://u:p@s/1.mkv',
    );
    final b = CastQueueItem.fromJson(_wire(it.toJson()));
    expect(b.toJson(), it.toJson());
    expect(b.historyKey, 'h1');
    expect(it.toJson(withUrl: false).containsKey('url'), isFalse);
  });

  test('la cola descarta basura, repetidos y lo que pase del tope', () {
    final q = parseCastQueue([
      {'id': 'a'},
      'basura',
      {'id': 'a'},
      {'title': 'sin id'},
      {'id': 'b', 's': 'x', 'thumb': 'file:///etc/passwd'},
      for (var i = 0; i < 500; i++) {'id': 'n$i'},
    ]);
    expect(q.length, kCastMaxQueue);
    expect(q.take(2).map((e) => e.id), ['a', 'b']);
    expect(q[1].season, isNull);
    expect(q[1].image, '', reason: 'la carátula solo puede ser http(s)');
    expect(parseCastQueue('no es una lista'), isEmpty);
  });

  test('cola de 200 con URLs M3U: cifrada, íntegra y < 64 KB', () async {
    final key = SecretKey(List<int>.generate(32, (i) => i));
    final items = [
      for (var i = 0; i < 200; i++)
        CastQueueItem(
          id: 'http://proveedor.example:8080/series/usuario/clave/${40000 + i}.mkv',
          historyId: 'id-$i',
          title: 'Capítulo $i: un título de longitud corriente',
          seriesTitle: 'Una serie cualquiera',
          ext: 'mkv',
          season: 1 + i ~/ 20,
          episode: 1 + i % 20,
          url: 'http://proveedor.example:8080/series/usuario/clave/${40000 + i}.mkv',
          image: 'https://image.tmdb.org/t/p/w300/abcdefghijklmnop$i.jpg',
        )
    ];
    final enc = await encryptCastQueue(key, items);
    final frame = encodeMsg(MsgType.load, {'q': enc});
    expect(frame.length, lessThan(64 * 1024));
    expect(frame, isNot(contains('clave')));
    final back = await decryptCastQueue(key, _wire({'q': enc})['q']);
    expect(back.length, 200);
    expect(back.last.toJson(), items.last.toJson());
  });

  test('estado: conserva los campos v1 y añade los nuevos', () {
    const s = CastReceiverState(
      itemId: 'e2',
      index: 1,
      count: 3,
      playing: true,
      buffering: true,
      posMs: 5000,
      durMs: 60000,
      bufferedMs: 9000,
      rate: 1.25,
      volume: 40,
      subDelayMs: -500,
      audioDelayMs: 100,
      autoNext: false,
      errorCode: CastErrorCode.forbidden,
      caps: {CastCap.rate},
    );
    final j = _wire(s.toJson());
    // Lo que lee un móvil v1.
    expect(j['playing'], true);
    expect(j['pos'], 5000);
    expect(j['dur'], 60000);
    expect(j['id'], 'e2');
    expect(j['vol'], 40);
    final b = CastReceiverState.fromJson(j);
    expect(b.toJson(), s.toJson());
    expect(b.errorCode, CastErrorCode.forbidden);
  });

  test('clasificación de errores del motor', () {
    expect(CastErrorCode.classify('HTTP error 403 Forbidden'),
        CastErrorCode.forbidden);
    expect(CastErrorCode.classify('http: HTTP error 404 Not Found'),
        CastErrorCode.notFound);
    expect(CastErrorCode.classify('Unrecognized file format.'),
        CastErrorCode.unsupported);
    expect(CastErrorCode.classify('Connection refused'), CastErrorCode.network);
    expect(CastErrorCode.classify('???'), CastErrorCode.unknown);
  });

  test('huella de fuente: igual entre aparatos, distinta entre cuentas', () {
    final a = castSourceKey(url: 'http://Host:80/', username: 'u');
    expect(a, castSourceKey(url: 'http://host:80', username: 'u'));
    expect(a, isNot(castSourceKey(url: 'http://host:80', username: 'v')));
    expect(castSourceKey(url: ''), '');
    expect(a, isNot(contains('host')));
  });
}
