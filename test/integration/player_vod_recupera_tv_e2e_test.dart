import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:rensi_iptv/models/content_type.dart' as app;
import 'package:rensi_iptv/playback/open/quick_open.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/utils/audio_handler.dart';

import 'decoder_session_support.dart';
import 'live_server_support.dart' show SinSonido;
import 'vod_server_support.dart';

// Lo mismo en una TV: ahí todo se abre por el intermediario, que es quien habla
// con el proveedor. Con el libmpv de verdad.
void main() {
  setUpDecoderSessionTest();

  testWidgets('TV, episodio, 40 s sin red: vuelve solo al mismo episodio y a '
      'su punto, con una sola conexión', (tester) async {
    HttpOverrides.global = null;
    // Sin tarjeta de sonido mpv se queja, y eso ya es una pantalla de error.
    GetIt.instance.registerSingleton<MyAudioHandler>(SinSonido());
    final p = PeliculaDePrueba(tester, pausaMs: 90);
    late HttpServer servidor;
    late Directory cache;
    await tester.runAsync(() async {
      servidor = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      servidor.listen((r) => unawaited(p.sirve(r, Uint8List(0))));
      cache = await Directory.systemTemp.createTemp('recupera');
      QuickOpen.allowLoopback = true;
      QuickOpen.cacheDirectory = cache;
      await QuickOpen.ready();
    });
    addTearDown(() => servidor.close(force: true));
    final base = 'http://127.0.0.1:${servidor.port}';
    await playInWidget(
        tester,
        [
          for (var n = 1; n <= 2; n++)
            clipItem('e$n', '$base/e$n.mp4', app.ContentType.series),
        ],
        deviceInfo: hisense);
    expect(QuickOpen.running, isTrue);
    expect(
        QuickOpen.original(port.player.state.playlist.medias.first.uri),
        '$base/e1.mp4',
        reason: 'va por el intermediario');
    await until(tester, () => position.inSeconds >= 4);
    expect(position.inSeconds, greaterThanOrEqualTo(4));

    bool hay(String s) => find.textContaining(s).evaluate().isNotEmpty;
    var aviso = false, error = false, indice = 0;
    var tope = position;
    bool mira() {
      aviso |= hay('Se perdió');
      error |= screenHasError(tester);
      if (PlayerState.currentIndex > indice) indice = PlayerState.currentIndex;
      return false;
    }

    p.caida = 'rechaza';
    await until(tester, () {
      if (position > tope) tope = position;
      return mira();
    }, seconds: 40);
    final pedidas = p.peticiones;
    p.caida = null;
    p.simultaneas = p.abiertas;
    Duration? vuelve;
    await until(tester, () {
      mira();
      final ahora = position;
      if (ahora > Duration.zero && (vuelve == null || ahora < vuelve!)) {
        vuelve = ahora;
      }
      return ahora >= tope + const Duration(seconds: 8);
    }, seconds: 90);
    debugPrint('VOD TV sin red: visto hasta $tope, vuelve en $vuelve, '
        '$pedidas peticiones durante la caída, ${p.peticiones} en total, '
        'acaba en $position\n${p.registro.join('\n')}');
    expect(error, isFalse, reason: 'nunca la pantalla de error');
    expect(aviso, isTrue);
    expect(indice, 0, reason: 'no pasa al episodio siguiente');
    expect(PlayerState.currentContent?.id, 'e1');
    expect(position, greaterThanOrEqualTo(tope + const Duration(seconds: 8)));
    expect(vuelve!, greaterThanOrEqualTo(tope - const Duration(seconds: 3)));
    expect(p.registro.where((l) => l.contains('abiertas 2')), isEmpty,
        reason: 'nunca dos conexiones a la vez');
    expect(hay('Se perdió'), isFalse);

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
