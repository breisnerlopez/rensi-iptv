import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/live_reconnect.dart';

void main() {
  setUp(LiveReconnect.forgetSession);

  test('solo un flujo continuo (.ts) repone la conexión; una lista, nunca', () {
    const si = LiveReconnect.standard;
    expect(LiveReconnect.optionsFor('http://h:80/live/u/p/1.ts'), si);
    expect(LiveReconnect.optionsFor('http://h/live/u/p/1.TS?token=a'), si);
    expect(LiveReconnect.optionsFor('http://h/live/u/p/1.m3u8'), '');
    expect(LiveReconnect.optionsFor('http://h/a.m3u8?x=.ts'), '');
    expect(LiveReconnect.optionsFor('http://h/live/u/p/1'), '');
    expect(LiveReconnect.optionsFor('http://h/play?id=1'), '');
    expect(LiveReconnect.optionsFor('::no es una dirección'), '');
  });

  test('lo que no trajo datos se recuerda: el canal, o su servidor entero si '
      'ni llegó a verse', () {
    LiveReconnect.givenUp('http://a/1.ts', neverPlayed: false);
    expect(LiveReconnect.optionsFor('http://a/1.ts'), '');
    expect(LiveReconnect.optionsFor('http://a/2.ts'), LiveReconnect.standard);
    LiveReconnect.givenUp('http://b:81/1.ts', neverPlayed: true);
    expect(LiveReconnect.optionsFor('http://b:81/2.ts'), '');
    expect(LiveReconnect.optionsFor('http://b:82/2.ts'), LiveReconnect.standard);
  });

  group('tope', () {
    test('repone y no entra nada en 10 s: avisa una sola vez', () {
      fakeAsync((a) {
        var avisos = 0;
        final g = LiveReconnectGuard(
            marker: () => '', onStuck: () => avisos++);
        g.reconnected();
        a.elapse(const Duration(seconds: 9));
        g.reconnected();
        expect(avisos, 0);
        a.elapse(const Duration(seconds: 2));
        expect(avisos, 1);
        a.elapse(const Duration(seconds: 60));
        expect(avisos, 1);
      });
    });

    test('repone y siguen entrando datos: no avisa, y deja de mirar', () {
      fakeAsync((a) {
        var avisos = 0, n = 0, lecturas = 0;
        final g = LiveReconnectGuard(
            marker: () {
              lecturas++;
              return '${n++}';
            },
            onStuck: () => avisos++);
        for (var i = 0; i < 5; i++) {
          g.reconnected();
          a.elapse(const Duration(seconds: 8));
        }
        expect(avisos, 0);
        a.elapse(const Duration(seconds: 30));
        final al = lecturas;
        a.elapse(const Duration(seconds: 30));
        expect(lecturas, al);
        expect(avisos, 0);
      });
    });

    test('en pausa no se sabe: esas miradas no cuentan', () {
      fakeAsync((a) {
        var avisos = 0;
        String? marca;
        final g = LiveReconnectGuard(
            marker: () => marca, onStuck: () => avisos++)
          ..reconnected();
        a.elapse(const Duration(seconds: 30));
        expect(avisos, 0);
        marca = '5';
        a.elapse(const Duration(seconds: 11));
        expect(avisos, 1);
        g.cancel();
      });
    });
  });
}
