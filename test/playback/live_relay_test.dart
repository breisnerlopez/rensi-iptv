import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';

/// Un canal que emite paquetes TS sin parar, y cuenta quién está conectado.
class _Emisora {
  late final HttpServer server;
  final vivas = <String>{};

  Future<void> abre() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) async {
      final canal = r.uri.path;
      r.response.headers.contentType = ContentType('video', 'mp2t');
      r.response.headers.chunkedTransferEncoding = false;
      r.response.persistentConnection = false;
      final s = await r.response.detachSocket();
      var fuera = false;
      s.listen((_) {}, onDone: () => fuera = true, onError: (_) => fuera = true);
      vivas.add(canal);
      final paquete = Uint8List(188)
        ..fillRange(0, 188, 0xff)
        ..setAll(0, const [0x47, 0x01, 0x00, 0x10]);
      try {
        while (!fuera) {
          for (var i = 0; i < 20; i++) {
            s.add(paquete);
          }
          await s.flush();
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      } catch (_) {
      } finally {
        vivas.remove(canal);
        s.destroy();
      }
    });
  }

  String canal(String n) => 'http://127.0.0.1:${server.port}/u/p/$n';
}

/// Lo que va recibiendo quien abre [url], como el reproductor.
class _Oyente {
  int bytes = 0;
  bool acabado = false;
  HttpClient? _c;

  Future<void> abre(String url) async {
    final c = _c = HttpClient();
    final r = await (await c.getUrl(Uri.parse(url))).close();
    r.listen((d) => bytes += d.length,
        onDone: () => acabado = true,
        onError: (_) => acabado = true,
        cancelOnError: true);
  }

  void cierra() => _c?.close(force: true);
}

Future<void> _hasta(bool Function() listo) async {
  final reloj = Stopwatch()..start();
  while (!listo() && reloj.elapsed.inSeconds < 10) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(listo(), isTrue);
}

void main() {
  late _Emisora e;
  setUp(() async {
    // flutter_test contesta 400 a todo HttpClient.
    HttpOverrides.global = null;
    LiveRelay.allowLoopback = true;
    LiveRelay.forced = true;
    await LiveRelay.ready();
    e = _Emisora();
    await e.abre();
  });
  tearDown(() async {
    await LiveRelay.stop();
    await e.server.close(force: true);
    LiveRelay.allowLoopback = false;
    LiveRelay.forced = null;
  });

  test('el reproductor A se cierra DESPUÉS de que B haya abierto su canal: el '
      'de B sigue', () async {
    final a = LiveRelay.newOwner(), b = LiveRelay.newOwner();
    final deA = _Oyente(), deB = _Oyente();
    await deA.abre(LiveRelay.urlFor(e.canal('1'), owner: a));
    await _hasta(() => deA.bytes > 0);
    // B abre el suyo: antes se corta todo lo anterior (nunca dos a la vez).
    LiveRelay.closeAll();
    await deB.abre(LiveRelay.urlFor(e.canal('2'), owner: b));
    await _hasta(() => deB.bytes > 0 && e.vivas.length == 1);
    expect(e.vivas, {'/u/p/2'});
    // Y ahora llega, tarde, el cierre de A.
    LiveRelay.closeOwner(a);
    final antes = deB.bytes;
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(deB.acabado, isFalse);
    expect(deB.bytes, greaterThan(antes));
    expect(e.vivas, {'/u/p/2'});
    // El de B sí lo corta su dueño.
    LiveRelay.closeOwner(b);
    await _hasta(() => e.vivas.isEmpty);
    deA.cierra();
    deB.cierra();
  });

  test('el mismo canal reabierto por otro reproductor: el cierre tardío del '
      'primero tampoco lo corta', () async {
    final a = LiveRelay.newOwner(), b = LiveRelay.newOwner();
    final deA = _Oyente(), deB = _Oyente();
    await deA.abre(LiveRelay.urlFor(e.canal('1'), owner: a));
    await _hasta(() => deA.bytes > 0);
    await deB.abre(LiveRelay.urlFor(e.canal('1'), owner: b));
    await _hasta(() => deB.bytes > 0);
    LiveRelay.closeOwner(a);
    final antes = deB.bytes;
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(deB.acabado, isFalse);
    expect(deB.bytes, greaterThan(antes));
    LiveRelay.closeOwner(b);
    await _hasta(() => e.vivas.isEmpty);
    deA.cierra();
    deB.cierra();
  });
}
