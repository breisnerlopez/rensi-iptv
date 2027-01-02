import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/vod_cache.dart';

void main() {
  test('de fábrica: 30 s por delante, 64 + 16 MiB de tope, sin préstamo ni pararse', () {
    expect(VodCache.options(), {
      'cache': 'yes',
      'cache-on-disk': 'no',
      'demuxer-max-bytes': '64MiB',
      'demuxer-max-back-bytes': '16MiB',
      'demuxer-donate-buffer': 'no',
      'cache-secs': '30',
      'demuxer-readahead-secs': '10',
      'cache-pause': 'no',
    });
    expect(VodCache.cacheSeconds, 30);
  });

  test('de fábrica no hay arranque retenido', () {
    final o = VodCache.options();
    expect(o.containsKey('cache-pause-initial'), isFalse);
    expect(o.containsKey('cache-pause-wait'), isFalse);
  });

  test('el interruptor de pruebas cambia los segundos, dentro de sus límites', () {
    expect(VodCache.options(qaSeconds: 20)['cache-secs'], '20');
    expect(VodCache.options(qaSeconds: 60)['cache-secs'], '60');
    expect(VodCache.options(qaSeconds: 0)['cache-secs'], '30');
    expect(VodCache.options(qaSeconds: -4)['cache-secs'], '30');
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
    expect(o['cache-secs'], '30');
  });

  test('el préstamo a lo ya visto solo vuelve con el interruptor de pruebas', () {
    expect(VodCache.options()['demuxer-donate-buffer'], 'no');
    expect(VodCache.options(donate: true)['demuxer-donate-buffer'], 'yes');
    expect(VodCache.options(hold: true)['demuxer-donate-buffer'], 'no');
  });

  test('la línea de registro dice lo efectivo y de dónde sale', () {
    expect(
        VodCache.logLine(),
        'RENSI_CINE cache segundos=30 tope=64MiB atras=16MiB prestamo=0'
        ' retenido=0 origen=fabrica');
    expect(
        VodCache.logLine(qaSeconds: 20, hold: true, donate: true),
        'RENSI_CINE cache segundos=20 tope=64MiB atras=16MiB prestamo=1'
        ' retenido=3 origen=qa');
    expect(VodCache.logLine(qaSeconds: 0), endsWith('origen=fabrica'));
    expect(VodCache.logLine(hold: true), endsWith('origen=qa'));
    expect(VodCache.logLine(donate: true), endsWith('origen=qa'));
  });
}
