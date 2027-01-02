import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/playback/open/quick_open.dart';
import 'package:rensi_iptv/playback/vod_cache.dart';

import 'quick_open_support.dart';

// MEDIDA (no es una prueba de regresión; omitida si no se da CINE_CLIP): cine por
// el intermediario con una red que empieza lenta (3,5 Mbit/s) y luego va a 26.
// Cuenta tirones, imágenes descartadas, segundos hasta ir estable y cuánto
// llega a guardar mpv. CINE_CLIP = ruta de un MP4 de ~8 Mbit/s y ≥60 s (p. ej.
// `mpv av://lavfi:testsrc2=size=1280x536:rate=24,noise=alls=40:allf=t
// --length=120 --o=clip.mp4 --ovc=libx264 --ovcopts=b=8000k --no-audio`);
// CINE_SEGUNDOS = `cache-secs` a medir (vacío: el de fábrica; 600 ≈ el de antes).
void main() {
  final clipPath = Platform.environment['CINE_CLIP'];
  final seconds = int.tryParse(Platform.environment['CINE_SEGUNDOS'] ?? '');
  final long = int.tryParse(Platform.environment['CINE_LARGO'] ?? '');
  test('cine: arranque con la primera pieza lenta', () async {
    MediaKit.ensureInitialized();
    final film = File(clipPath!).readAsBytesSync();
    final provider = await FakeProvider.start({'1.mp4': film});
    final cache = await Directory.systemTemp.createTemp('arranque');
    QuickOpen.allowLoopback = true;
    QuickOpen.cacheDirectory = cache;
    await QuickOpen.ready();
    final player = Player(configuration: const PlayerConfiguration(vo: 'null'));
    final native = player.platform as NativePlayer;
    await native.setProperty('vid', 'auto');
    final url = provider.url('1.mp4');

    Future<void> run(String name,
        {required int slowSeconds,
        required Map<String, String> extra,
        int watchSeconds = 40,
        bool quick = true}) async {
      final options = {...VodCache.options(qaSeconds: seconds), ...extra};
      for (final e in options.entries) {
        await native.setProperty(e.key, e.value);
      }
      provider
        ..asked.clear()
        ..latency = const Duration(milliseconds: 600)
        // 64 KB cada 150 ms = 3,5 Mbit/s; cada 20 ms = 26 Mbit/s.
        ..pace = const Duration(milliseconds: 150);
      final fast = Timer(Duration(seconds: slowSeconds),
          () => provider.pace = const Duration(milliseconds: 20));
      final clock = Stopwatch()..start();
      await player.open(Media(quick ? QuickOpen.urlFor(url, resume: false) : url));
      double? last;
      int? firstMs, lastStallEnd;
      var stalls = 0, stalledMs = 0, pausedForCache = 0, coreIdle = 0;
      var wasStalled = false, wasPaused = false, wasIdle = false;
      var lastWall = clock.elapsedMilliseconds;
      var minCache = 1e9, maxCache = 0.0, maxFw = 0, maxTotal = 0;
      final watch = watchSeconds;
      while (clock.elapsed < Duration(seconds: watch)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        final now = clock.elapsedMilliseconds;
        final pos = double.tryParse(await native.getProperty('time-pos'));
        final paused = await native.getProperty('paused-for-cache') == 'yes';
        final idle = await native.getProperty('core-idle') == 'yes';
        final cached =
            double.tryParse(await native.getProperty('demuxer-cache-duration'));
        if (paused && !wasPaused) pausedForCache++;
        wasPaused = paused;
        if (pos != null && pos > 0 && firstMs == null) firstMs = now;
        if (firstMs != null) {
          if (idle && !wasIdle) coreIdle++;
          wasIdle = idle;
          if (cached != null && cached < minCache) minCache = cached;
          if (cached != null && cached > maxCache) maxCache = cached;
          final state = await native.getProperty('demuxer-cache-state');
          int? field(String name) => int.tryParse(
              RegExp('"$name":(\\d+)').firstMatch(state)?.group(1) ?? '');
          final fw = field('fw-bytes'), total = field('total-bytes');
          if (total != null && total > maxTotal) maxTotal = total;
          if (fw != null && fw > maxFw) maxFw = fw;
          final wall = (now - lastWall) / 1000;
          final moved = pos != null && last != null ? pos - last : wall;
          final stalled = moved < wall * 0.5;
          if (stalled) {
            stalledMs += now - lastWall;
            if (!wasStalled) stalls++;
          } else if (wasStalled) {
            lastStallEnd = now;
          }
          wasStalled = stalled;
        }
        if (pos != null) last = pos;
        lastWall = now;
      }
      fast.cancel();
      final drops = await native.getProperty('frame-drop-count');
      final decDrops = await native.getProperty('decoder-frame-drop-count');
      // ignore: avoid_print
      print('MEDIDA $name | cache-secs=${options['cache-secs']} | primera imagen=${firstMs}ms'
          ' | paradas=$stalls (${stalledMs}ms parado) | paused-for-cache=$pausedForCache'
          ' | core-idle=$coreIdle | descartadas vo=$drops dec=$decDrops'
          ' | estable desde=${wasStalled ? 'NUNCA' : '${lastStallEnd ?? firstMs}ms'}'
          ' | pos final=${last?.toStringAsFixed(1)}s de ${watch}s'
          ' | caché mín=${minCache.toStringAsFixed(1)}s'
          ' | caché máx=${maxCache.toStringAsFixed(1)}s ${maxFw ~/ 1048576}MiB'
          ' | caché total máx (delante+detrás)=${maxTotal ~/ 1048576}MiB'
          ' | peticiones=${provider.asked.length}');
      await player.stop();
      await Future<void>.delayed(const Duration(milliseconds: 800));
    }

    const app = <String, String>{};
    final held = VodCache.options(qaSeconds: seconds, hold: true);
    if (Platform.environment['CINE_SOLO_LARGO'] != '1') {
      await run('lenta 2 s', slowSeconds: 2, extra: app);
      await run('lenta 15 s', slowSeconds: 15, extra: app);
      await run('lenta 15 s, retenido', slowSeconds: 15, extra: held);
      await run('lenta 15 s, sin intermediario',
          slowSeconds: 15, extra: app, quick: false);
      await run('red rápida', slowSeconds: 0, extra: app);
    }
    // Lo que la caché llega a ocupar con el tiempo (CINE_LARGO = segundos; el
    // clip ha de durar más). CINE_PRESTAMO=1: como antes, prestando a lo visto.
    // CINE_SOLO_LARGO=1: sin los cinco casos de arriba.
    if (long != null) {
      await run('red rápida, ${long}s',
          slowSeconds: 0,
          watchSeconds: long,
          extra: VodCache.options(
              qaSeconds: seconds,
              donate: Platform.environment['CINE_PRESTAMO'] == '1'));
    }

    await player.dispose();
    await QuickOpen.stop();
    await provider.stop();
    await cache.delete(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 20)), skip: clipPath == null);
}
