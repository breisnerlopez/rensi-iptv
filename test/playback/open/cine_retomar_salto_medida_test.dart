import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/playback/open/quick_open.dart';
import 'package:rensi_iptv/playback/vod_cache.dart';

import 'quick_open_support.dart';

// MEDIDA (no es una prueba de regresión; omitida si no se da CINE_CLIP): qué
// parte de la espera al retomar no son peticiones, sino lo que hay que bajar y
// descodificar desde la imagen clave anterior hasta el punto exacto
// (`hr-seek=yes`, como lo pone media_kit en Android). CINE_CLIP = ruta de un MP4
// de ~8 Mbit/s, 120 s y una imagen clave cada 10 s, con el índice al final:
// `mpv av://lavfi:testsrc2=size=1280x536:rate=24,noise=alls=40:allf=t
// --length=120 --o=clip.mp4 --ovc=libx264
// --ovcopts=b=8000k,preset=ultrafast,g=240,keyint_min=240,sc_threshold=0 --no-audio`.
// Aquí descodificar no cuesta nada (en la TV sí): lo que se ve es la descarga.
void main() {
  final clipPath = Platform.environment['CINE_CLIP'];
  test('retomar: lo que cuesta llegar al punto exacto desde la imagen clave',
      () async {
    MediaKit.ensureInitialized();
    final provider =
        await FakeProvider.start({'1.mp4': File(clipPath!).readAsBytesSync()});
    final cache = await Directory.systemTemp.createTemp('arranque');
    QuickOpen.allowLoopback = true;
    QuickOpen.cacheDirectory = cache;
    await QuickOpen.ready();
    final player = Player(configuration: const PlayerConfiguration(vo: 'null'));
    final native = player.platform as NativePlayer;
    await native.setProperty('vid', 'auto');
    for (final e in VodCache.options().entries) {
      await native.setProperty(e.key, e.value);
    }
    final url = provider.url('1.mp4');

    Future<int> open(Duration? start, {required int paceMs}) async {
      provider
        ..asked.clear()
        ..latency = const Duration(milliseconds: 1200)
        ..pace = Duration(milliseconds: paceMs);
      final clock = Stopwatch()..start();
      await player.open(
          Media(QuickOpen.urlFor(url, resume: start != null), start: start));
      // La posición que da media_kit al abrir es la pedida, aún sin imagen: vale
      // cuando el motor deja de estar parado y de saltar.
      double? at;
      while (at == null && clock.elapsed < const Duration(seconds: 90)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        if (await native.getProperty('core-idle') == 'no' &&
            await native.getProperty('seeking') == 'no') {
          at = double.tryParse(await native.getProperty('time-pos'));
        }
      }
      final ms = clock.elapsedMilliseconds;
      // ignore: avoid_print
      print('MEDIDA retomar en ${start?.inSeconds ?? 0} s |'
          ' hr-seek=${await native.getProperty('hr-seek')} |'
          ' red=${(64 * 8 / paceMs).round()} Mbit/s | primera imagen=$ms ms'
          ' en ${at?.toStringAsFixed(1)} s | peticiones=${provider.asked.length}');
      await player.stop();
      provider
        ..latency = Duration.zero
        ..pace = Duration.zero;
      await Future<void>.delayed(const Duration(milliseconds: 800));
      return ms;
    }

    // Una primera vez, para que el índice y el principio estén guardados.
    await open(null, paceMs: 1);
    for (final pace in [20, 60, 150]) {
      for (final exact in ['yes', 'no']) {
        await native.setProperty('hr-seek', exact);
        for (final seconds in [41, 43, 49]) {
          await open(Duration(seconds: seconds), paceMs: pace);
        }
      }
    }

    await player.dispose();
    await QuickOpen.stop();
    await provider.stop();
    await cache.delete(recursive: true);
    QuickOpen.allowLoopback = false;
    QuickOpen.cacheDirectory = null;
  }, timeout: const Timeout(Duration(minutes: 15)), skip: clipPath == null);
}
