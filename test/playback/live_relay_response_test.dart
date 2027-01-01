import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/diagnostics/provider_response.dart';
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';

/// Qué hace el relevo con lo que no es un flujo continuo: solo una página o
/// un JSON dejan de mandarse al reproductor; lo demás sigue como siempre.
void main() {
  late HttpServer server;
  late (ContentType, String) Function() contesta;
  late List<String> pasa;
  var peticiones = 0;

  setUp(() async {
    HttpOverrides.global = null; // flutter_test contesta 400 a todo HttpClient
    LiveRelay.allowLoopback = true;
    LiveRelay.forced = true;
    pasa = [];
    peticiones = 0;
    LiveRelay.onEvent = (e, _) => pasa.add(e);
    ProviderResponses.instance
      ..clear()
      ..saveText = true;
    await LiveRelay.ready();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) async {
      peticiones++;
      final (tipo, cuerpo) = contesta();
      r.response.headers.contentType = tipo;
      r.response.write(cuerpo);
      await r.response.close();
    });
  });
  tearDown(() async {
    await LiveRelay.stop();
    LiveRelay.onEvent = null;
    await server.close(force: true);
    LiveRelay.allowLoopback = false;
    LiveRelay.forced = null;
  });

  Future<int> abre(String canal) async {
    final url = 'http://127.0.0.1:${server.port}/usuario77/clave_S3creta/$canal';
    final local = LiveRelay.urlFor(url);
    expect(local, isNot(url), reason: 'pasa por el relevo');
    final c = HttpClient();
    try {
      final llamada = await c.getUrl(Uri.parse(local));
      llamada.followRedirects = false;
      final r = await llamada.close();
      await r.drain<void>();
      return r.statusCode;
    } finally {
      c.close(force: true);
    }
  }

  final relleno = 'x' * 800;
  final casos = <String, ((ContentType, String), int, bool)>{
    'un DASH': (
      (
        ContentType('application', 'dash+xml'),
        '<?xml version="1.0"?><MPD xmlns="urn:mpeg:dash:schema:mpd:2011">'
            '<Period><!-- $relleno --></Period></MPD>'
      ),
      HttpStatus.found,
      false
    ),
    'una lista sin #EXTM3U': (
      (
        ContentType.text,
        '#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:4\n#EXTINF:4,\ns1.ts\n'
            '# $relleno\n'
      ),
      HttpStatus.found,
      false
    ),
    'un texto cualquiera': (
      (ContentType.text, 'no stream $relleno'),
      HttpStatus.found,
      false
    ),
    'una página': (
      (ContentType.html, '<html><body>Cuenta suspendida $relleno</body></html>'),
      HttpStatus.badGateway,
      true
    ),
    'un JSON': (
      (ContentType.json, jsonEncode({'error': 'max connections', 'x': relleno})),
      HttpStatus.badGateway,
      true
    ),
    'nada': ((ContentType('video', 'mp2t'), ''), HttpStatus.gatewayTimeout, true),
  };

  var n = 0;
  casos.forEach((nombre, caso) {
    final (respuesta, estado, apunta) = caso;
    final canal = '${++n}';
    test('$nombre → $estado${apunta ? ', y queda apuntado' : ' (al reproductor)'}',
        () async {
      contesta = () => respuesta;
      expect(await abre(canal), estado);
      expect(peticiones, 1, reason: 'una sola conexión con el proveedor');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(pasa.contains('respuesta'), apunta);
      expect(ProviderResponses.instance.recent, hasLength(apunta ? 1 : 0));
      if (apunta) {
        final r = ProviderResponses.instance.recent.single;
        expect('${r.line}', isNot(contains('usuario77')));
        expect('${r.line}', isNot(contains('127.0.0.1')));
        expect('${r.line}', isNot(contains('${server.port}')));
      }
    });
  });

  test('un cuerpo que gotea no alarga la lectura: plazo total', () async {
    final lento = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    lento.listen((r) async {
      r.response.statusCode = HttpStatus.serviceUnavailable;
      r.response.bufferOutput = false;
      try {
        for (var i = 0; i < 100; i++) {
          r.response.write('gota $i ');
          await r.response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 150));
        }
      } catch (_) {}
    });
    final c = HttpClient();
    try {
      final url = 'http://127.0.0.1:${lento.port}/a/b/1';
      final r = await (await c.getUrl(Uri.parse(url))).close();
      final reloj = Stopwatch()..start();
      final raw = await RawResponse.read(r,
          asked: url, within: const Duration(milliseconds: 600));
      expect(reloj.elapsedMilliseconds, lessThan(1200));
      expect(raw.status, 503);
      expect(utf8.decode(raw.body), startsWith('gota 0 '));
    } finally {
      c.close(force: true);
      await lento.close(force: true);
    }
  });
}
