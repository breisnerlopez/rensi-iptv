import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:rensi_iptv/models/content_type.dart' as app;
import 'package:rensi_iptv/playback/open/quick_open.dart';
import 'package:rensi_iptv/utils/audio_handler.dart';

import 'decoder_session_support.dart';
import 'live_server_support.dart' show SinSonido;
import 'vod_server_support.dart';

// En la TV, por el intermediario: tras un corte el proveedor contesta 403. Unos
// segundos (aún cuenta la conexión recién cortada) se pasa solo; sostenido, es
// que no deja. Con el libmpv de verdad.
void main() {
  setUpDecoderSessionTest();

  for (final pasajero in [true, false]) {
    testWidgets(
        pasajero
            ? 'TV: un 403 pasajero tras el corte no acaba en pantalla de error'
            : 'TV: un 403 sostenido tras el corte sí, y no se insiste',
        (tester) async {
      HttpOverrides.global = null;
      if (!GetIt.instance.isRegistered<MyAudioHandler>()) {
        GetIt.instance.registerSingleton<MyAudioHandler>(SinSonido());
      }
      final p = PeliculaDePrueba(tester, pausaMs: 90);
      late HttpServer servidor;
      late Directory cache;
      await tester.runAsync(() async {
        servidor = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        servidor.listen((r) => unawaited(p.sirve(r, Uint8List(0))));
        cache = await Directory.systemTemp.createTemp('rechazo');
        QuickOpen.allowLoopback = true;
        QuickOpen.cacheDirectory = cache;
        await QuickOpen.ready();
      });
      addTearDown(() => servidor.close(force: true));
      final url = 'http://127.0.0.1:${servidor.port}/p.mp4';
      await playInWidget(tester, [clipItem('p', url, app.ContentType.vod)],
          deviceInfo: hisense);
      expect(
          QuickOpen.original(port.player.state.playlist.medias.first.uri), url,
          reason: 'va por el intermediario');
      await until(tester, () => position.inSeconds >= 4);
      expect(position.inSeconds, greaterThanOrEqualTo(4));

      var error = false;
      var tope = position;
      bool mira() {
        error |= screenHasError(tester);
        return false;
      }

      // Se corta lo que se veía y, desde ahí, 403 a todo.
      p.estado = HttpStatus.forbidden;
      p.corta = true;
      final antes = p.peticiones;
      tope = position;
      if (pasajero) {
        // Hasta que la primera reapertura se lleva su 403, y un poco más.
        await until(tester, () => mira() || p.peticiones > antes, seconds: 30);
        await until(tester, mira, seconds: 3);
        p
          ..corta = false
          ..estado = HttpStatus.ok;
        // Lo guardado puede seguir saliendo mientras tanto: cuenta desde el
        // corte, no desde lo último que se vio.
        final corte = tope;
        await until(tester, () {
          mira();
          return position >= corte + const Duration(seconds: 6);
        }, seconds: 90);
        tope = corte;
        debugPrint('VOD TV 403 pasajero: visto hasta $tope, acaba en '
            '$position, ${p.peticiones - antes} peticiones desde el corte\n'
            '${p.registro.join('\n')}');
        expect(error, isFalse, reason: 'un 403 suelto se pasa solo');
        expect(position, greaterThanOrEqualTo(tope + const Duration(seconds: 6)));
      } else {
        await until(tester, () {
          mira();
          return error;
        }, seconds: 90);
        expect(error, isTrue, reason: 'el proveedor no deja');
        // Con el error en pantalla el diagnóstico pregunta una vez qué contesta.
        await until(tester, () => false, seconds: 4);
        final n = p.peticiones;
        await until(tester, () => false, seconds: 40);
        debugPrint('VOD TV 403 sostenido: ${n - antes} peticiones desde el '
            'corte\n${p.registro.join('\n')}');
        expect(p.peticiones, n, reason: 'ni una petición más');
        expect(n - antes, inInclusiveRange(2, 9));
      }
      expect(p.registro.where((l) => l.contains('abiertas 2')), isEmpty,
          reason: 'nunca dos conexiones a la vez');

      await finish(tester);
      await until(tester, () => false, seconds: 2);
      await tester.pump(const Duration(seconds: 6));
      await tester.runAsync(() async {
        await QuickOpen.stop();
        await cache.delete(recursive: true);
      });
      QuickOpen.allowLoopback = false;
      QuickOpen.cacheDirectory = null;
    }, timeout: const Timeout(Duration(seconds: 300)));
  }
}
