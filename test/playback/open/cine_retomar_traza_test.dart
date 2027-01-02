import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/playback/open/quick_open.dart';
import 'package:rensi_iptv/playback/vod_cache.dart';

import 'quick_open_support.dart';

// Retomar una película con libmpv de verdad y un proveedor que tarda 1,2 s en
// contestar cada petición, como el medido en la TV: cuántas peticiones hacen
// falta hasta la primera imagen, cuánto se tarda, que nunca hay dos conexiones
// a la vez y que se retoma en su sitio. Un solo test: media_kit no admite dos
// reproductores por isolate.
const _latency = Duration(milliseconds: 1200);
const _at = Duration(seconds: 43);

class _Run {
  _Run(this.ms, this.requests, this.redirects, this.most, this.position);
  final int ms, requests, redirects, most;
  final Duration position;
  int get all => requests + redirects;
}

void main() {
  test('retomar una película: peticiones y segundos hasta la primera imagen',
      () async {
    MediaKit.ensureInitialized();
    final film = clipWithFarIndex(12 * 1024 * 1024);
    final provider = await FakeProvider.start({'1.mp4': film});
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
    final lines = <String>[];

    Future<_Run> open(String name, {Duration? start = _at, bool quick = true}) async {
      provider
        ..asked.clear()
        ..trace.clear()
        ..redirects = 0
        ..most = 0
        ..latency = _latency;
      provider.clock.reset();
      final clock = Stopwatch()..start();
      await player.open(Media(
          quick ? QuickOpen.urlFor(url, resume: start != null) : url,
          start: start));
      final position = await player.stream.position
          .firstWhere((p) => p > (start ?? Duration.zero))
          .timeout(const Duration(seconds: 40), onTimeout: () {
        fail('$name: sin imagen; ${provider.trace}');
      });
      final ms = clock.elapsedMilliseconds;
      final requests = provider.asked.length, redirects = provider.redirects;
      final trace = [for (final (at, what) in provider.trace) '$at:$what'];
      // Lo que se pida después ya no retrasa la imagen, pero no puede solapar.
      await Future<void>.delayed(const Duration(seconds: 3));
      lines.add('TRAZA $name | primera imagen=$ms ms | peticiones=$requests'
          ' redirecciones=$redirects | a la vez=${provider.most}'
          ' | posición=${position.inMilliseconds} ms | ${trace.join(', ')}'
          ' | después=${provider.asked.length - requests}');
      final run = _Run(ms, requests, redirects, provider.most, position);
      await player.stop();
      provider.latency = Duration.zero;
      await Future<void>.delayed(const Duration(milliseconds: 800));
      return run;
    }

    /// Como queda tras verla una vez. [slow]: con la red de la TV, que del
    /// principio deja llegar menos de 256 KB antes de que mpv vaya a por el índice.
    Future<void> seen({required bool slow}) async {
      for (final f in cache.listSync()) {
        f.deleteSync();
      }
      provider
        ..latency = Duration.zero
        ..holdAfter = slow ? 96 * 1024 : null;
      await player.open(Media(QuickOpen.urlFor(url, resume: false)));
      await player.stream.position
          .firstWhere((p) => p > Duration.zero)
          .timeout(const Duration(seconds: 20));
      await Future<void>.delayed(const Duration(seconds: 1));
      await player.stop();
      provider.holdAfter = null;
      await Future<void>.delayed(const Duration(milliseconds: 800));
      final kinds = {for (final f in cache.listSync()) f.path.split('.').last};
      expect(kinds, contains('f'), reason: 'el índice se guardó');
      // Se retoma otro día: la app arranca de nuevo y del proveedor no queda nada.
      await QuickOpen.stop();
      await QuickOpen.ready();
    }

    final runs = <String, _Run>{};
    for (final redirect in [false, true]) {
      provider.redirect = redirect;
      final tag = redirect ? ', con 302' : '';
      runs['sin intermediario$tag'] =
          await open('sin intermediario$tag', quick: false);
      for (final f in cache.listSync()) {
        f.deleteSync();
      }
      runs['nada guardado$tag'] = await open('nada guardado$tag');
      await seen(slow: true);
      runs['ya vista, red de la TV$tag'] = await open('ya vista, red de la TV$tag');
      await seen(slow: false);
      runs['ya vista$tag'] = await open('ya vista$tag');
    }
    // ignore: avoid_print
    lines.forEach(print);

    for (final e in runs.entries) {
      if (e.key.startsWith('sin intermediario')) continue;
      expect(e.value.most, 1, reason: '${e.key}: una conexión a la vez');
      expect(e.value.position, greaterThanOrEqualTo(_at - const Duration(seconds: 2)),
          reason: e.key);
      expect(e.value.position, lessThanOrEqualTo(_at + const Duration(seconds: 2)),
          reason: e.key);
    }
    // Viajes al proveedor (peticiones y redirecciones) hasta la primera imagen.
    // Medido antes de los cambios, con 1,2 s por viaje:
    //                               sin 302          con 302
    //   nada guardado               3 (3,8 s)        6 (7,4 s)
    //   ya vista, red de la TV      2 (2,6 s)        4 (5,0 s)
    //   ya vista                    1 (1,3 s)        2 (2,5 s)
    void check(String name, int trips, {required int seconds10}) {
      final run = runs[name]!;
      expect(run.all, trips, reason: '$name: viajes al proveedor');
      expect(run.ms, lessThan(seconds10 * 100), reason: '$name: primera imagen');
    }

    check('nada guardado', 3, seconds10: 48);
    check('ya vista, red de la TV', 1, seconds10: 23);
    check('ya vista', 1, seconds10: 23);
    check('nada guardado, con 302', 4, seconds10: 60);
    check('ya vista, red de la TV, con 302', 2, seconds10: 35);
    check('ya vista, con 302', 2, seconds10: 35);
    expect(provider.stale, 0);
    expect(provider.open, 0, reason: 'al parar no queda ninguna abierta');

    await player.dispose();
    await QuickOpen.stop();
    await provider.stop();
    await cache.delete(recursive: true);
    QuickOpen.allowLoopback = false;
    QuickOpen.cacheDirectory = null;
  }, timeout: const Timeout(Duration(minutes: 5)));
}

