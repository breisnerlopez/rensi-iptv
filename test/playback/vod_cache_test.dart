import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/vod_cache.dart';

void main() {
  test('de fábrica: 20 s por delante, 64 + 16 MiB de tope, sin pararse', () {
    expect(VodCache.options(), {
      'cache': 'yes',
      'cache-on-disk': 'no',
      'demuxer-max-bytes': '64MiB',
      'demuxer-max-back-bytes': '16MiB',
      'cache-secs': '20',
      'demuxer-readahead-secs': '10',
      'cache-pause': 'no',
    });
    expect(VodCache.cacheSeconds, 20);
  });

  test('de fábrica no hay arranque retenido', () {
    final o = VodCache.options();
    expect(o.containsKey('cache-pause-initial'), isFalse);
    expect(o.containsKey('cache-pause-wait'), isFalse);
  });

  test('el interruptor de pruebas cambia los segundos, dentro de sus límites', () {
    expect(VodCache.options(qaSeconds: 30)['cache-secs'], '30');
    expect(VodCache.options(qaSeconds: 60)['cache-secs'], '60');
    expect(VodCache.options(qaSeconds: 0)['cache-secs'], '20');
    expect(VodCache.options(qaSeconds: -4)['cache-secs'], '20');
    expect(VodCache.options(qaSeconds: 1)['cache-secs'], '5');
    expect(VodCache.options(qaSeconds: 99999)['cache-secs'], '600');
    // Solo eso: el tope en bytes no se mueve.
    expect(VodCache.options(qaSeconds: 60)['demuxer-max-bytes'], '64MiB');
  });

  test('arranque retenido: junta 3 s antes de pintar y para si no hay datos', () {
    final o = VodCache.options(hold: true);
    expect(o['cache-pause'], 'yes');
    expect(o['cache-pause-initial'], 'yes');
    expect(o['cache-pause-wait'], '3');
    expect(o['cache-secs'], '20');
  });

  test('la línea de registro dice lo efectivo y de dónde sale', () {
    expect(
        VodCache.logLine(),
        'RENSI_CINE cache segundos=20 tope=64MiB atras=16MiB retenido=0'
        ' origen=fabrica');
    expect(VodCache.logLine(qaSeconds: 30, hold: true),
        'RENSI_CINE cache segundos=30 tope=64MiB atras=16MiB retenido=3 origen=qa');
    expect(VodCache.logLine(qaSeconds: 0), endsWith('origen=fabrica'));
    expect(VodCache.logLine(hold: true), endsWith('origen=qa'));
  });
}
