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
    // Como pide la app un canal de un panel Xtream: sin extensión.
    expect(LiveReconnect.optionsFor('http://h:8080/u/p/123'), si);
    expect(LiveReconnect.optionsFor('http://h/play?id=1.m3u8'), si);
    expect(LiveReconnect.optionsFor('http://h/live/u/p/1.mpd'), '');
    expect(LiveReconnect.optionsFor('http://h/live/u/p/1.mp4'), '');
    expect(LiveReconnect.optionsFor('/u/p/123'), '');
    expect(LiveReconnect.optionsFor('::no es una dirección'), '');
  });

  test('una lista se recuerda por canal, no por servidor', () {
    LiveReconnect.givenUp('http://a/u/p/1');
    expect(LiveReconnect.optionsFor('http://a/u/p/1'), '');
    expect(LiveReconnect.optionsFor('http://a/u/p/2'), LiveReconnect.standard);
  });

  group('tope', () {
    test('repone y no entra nada en 10 s: avisa una sola vez', () {
      fakeAsync((a) {
        var avisos = 0;
        final g = LiveReconnectGuard(
          marker: () => '',
          onStuck: (_) => avisos++,
        );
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

    test('ocho reposiciones en el mismo punto (una lista en bucle): avisa ya, '
        'también en pausa', () {
      fakeAsync((a) {
        final avisos = <bool>[];
        final g = LiveReconnectGuard(marker: () => null, onStuck: avisos.add);
        for (var i = 0; i < 7; i++) {
          g.reconnected('421');
          a.elapse(const Duration(milliseconds: 200));
        }
        expect(avisos, isEmpty);
        g.reconnected('421');
        expect(avisos, [true]);
      });
    });

    test('un canal que se corta (cada vez en otro punto) o que se reabre entre '
        'medias no es un bucle', () {
      fakeAsync((a) {
        final avisos = <bool>[];
        var n = 0;
        final g = LiveReconnectGuard(
          marker: () => '${n++}',
          onStuck: avisos.add,
        );
        for (var i = 0; i < 20; i++) {
          g.reconnected('${1000 + i}');
        }
        for (var i = 0; i < 20; i++) {
          g.reconnected('0');
          if (i % 3 == 2) g.opened(); // reintentos de un canal caído
        }
        expect(avisos, isEmpty);
        g.cancel();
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
          onStuck: (_) => avisos++,
        );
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
          marker: () => marca,
          onStuck: (_) => avisos++,
        )..reconnected();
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
