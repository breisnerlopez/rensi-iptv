import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:rensi_iptv/playback/open/quick_open.dart';
import 'package:rensi_iptv/utils/audio_handler.dart';

import 'decoder_session_support.dart';
import 'live_server_support.dart' show SinSonido;
import 'vod_server_support.dart';

// Una TV con un proveedor que contesta 302 a una dirección con pase, como
// muchos paneles. El intermediario vuelve a usar el pase mientras sirve; aquí
// el pase deja de valer a mitad, con el libmpv de verdad.
void main() {
  setUpDecoderSessionTest();

  testWidgets('TV, película, el proveedor redirige y corta con el pase ya gastado: '
      'sigue sola en su punto, con una conexión y sin aviso', (tester) async {
    HttpOverrides.global = null;
    GetIt.instance.registerSingleton<MyAudioHandler>(SinSonido());
    final p = PeliculaDePrueba(tester, pausaMs: 90);
    late HttpServer servidor;
    late Directory cache;
    var pases = 0, redirecciones = 0, gastados = 0;
    var valeDesde = 1;
    await tester.runAsync(() async {
      servidor = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      servidor.listen((r) {
        final partes = r.uri.pathSegments;
        if (partes.first != 'pase') {
          redirecciones++;
          r.response
            ..statusCode = HttpStatus.found
            ..headers.set(HttpHeaders.locationHeader,
                '/pase/${++pases}/${partes.last}');
          unawaited(r.response.close());
          return;
        }
        if (int.parse(partes[1]) < valeDesde) {
          gastados++;
          r.response.statusCode = HttpStatus.forbidden;
          unawaited(r.response.close());
          return;
        }
        unawaited(p.sirve(r, Uint8List(0)));
      });
      cache = await Directory.systemTemp.createTemp('redirige');
      QuickOpen.allowLoopback = true;
      QuickOpen.cacheDirectory = cache;
      await QuickOpen.ready();
    });
    addTearDown(() => servidor.close(force: true));
    final base = 'http://127.0.0.1:${servidor.port}';
    await playInWidget(tester, [clipItem('p', '$base/p.mp4')],
        deviceInfo: hisense);
    expect(QuickOpen.original(port.player.state.playlist.medias.first.uri),
        '$base/p.mp4',
        reason: 'va por el intermediario');
    await until(tester, () => position.inSeconds >= 4);
    final abrir = redirecciones;
    expect(abrir, 1);
    expect(gastados, 0);

    // El proveedor corta y el pase que dio ya no vale.
    bool hay(String s) => find.textContaining(s).evaluate().isNotEmpty;
    var aviso = false, error = false;
    final tope = position;
    Duration? menor;
    valeDesde = pases + 1;
    p.corta = true;
    await until(tester, () => p.abiertas == 0);
    p
      ..corta = false
      ..simultaneas = 0;
    await until(tester, () {
      aviso |= hay('Se perdió');
      error |= screenHasError(tester);
      final ahora = position;
      if (ahora > Duration.zero && (menor == null || ahora < menor!)) {
        menor = ahora;
      }
      return ahora >= tope + const Duration(seconds: 8);
    }, seconds: 60);
    debugPrint('VOD TV redirige: visto hasta $tope, mínimo después $menor, '
        '$redirecciones redirecciones ($abrir al abrir), $gastados con pase '
        'gastado, ${p.peticiones} peticiones\n${p.registro.join('\n')}');
    expect(error, isFalse, reason: 'nunca la pantalla de error');
    expect(aviso, isFalse, reason: 'ni el aviso: se continúa por debajo');
    expect(position, greaterThanOrEqualTo(tope + const Duration(seconds: 8)));
    expect(menor!, greaterThanOrEqualTo(tope - const Duration(seconds: 2)),
        reason: 'no vuelve atrás');
    expect(gastados, 1, reason: 'un intento con el pase viejo, y se pide otro');
    expect(p.simultaneas, 1, reason: 'nunca dos conexiones a la vez');

    await finish(tester);
    await until(tester, () => false, seconds: 2);
    await tester.pump(const Duration(seconds: 6));
    await tester.runAsync(() async {
      await QuickOpen.stop();
      await cache.delete(recursive: true);
    });
    QuickOpen.allowLoopback = false;
    QuickOpen.cacheDirectory = null;
  }, timeout: const Timeout(Duration(seconds: 240)));
}
