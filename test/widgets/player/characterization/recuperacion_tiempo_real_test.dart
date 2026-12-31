// Lo que el reproductor mide con el reloj REAL (`Stopwatch`, `DateTime.now()`),
// que `flutter_test` no puede adelantar: velo de pre-búfer, tarjeta de conexión
// lenta, aceleración del salto. Estos tests esperan de verdad.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/player/player_bench.dart';
import 'estados.dart';
import 'tabla.dart';

const _ms = Duration(milliseconds: 1);

void main() {
  setUpAll(PlayerBench.prepara);

  group('velo de pre-búfer en TV', () {
    testReproductor('con colchón se va solo, pero no antes de 1,5 s',
        (b) async {
      b.motor.propiedades['demuxer-cache-duration'] = '9';
      b.motor.propiedades['cache-speed'] = '2097152';
      await b.abre(pelicula());
      await b.avanza(_ms * 1100);
      expect(b.capas(), ['prebufer'], reason: 'listo, pero falta el mínimo');
      expect(find.text('Listo para reproducción fluida'), findsOneWidget);
      expect(find.text('2.00 MB/s'), findsOneWidget);
      expect(find.text('9 s / 7 s'), findsOneWidget);
      await b.esperaReal(_ms * 1600);
      await b.avanza(_ms * 600);
      expect(b.capas(), isEmpty);
    });

    testReproductor('directo: el objetivo es 4 s', (b) async {
      final c = canales();
      b.motor.propiedades['demuxer-cache-duration'] = '1';
      await b.abre(c[0], cola: c);
      await b.avanza(_ms * 600);
      expect(find.text('1 s / 4 s'), findsOneWidget);
    });

    testReproductor('6 s sin entrar datos: se va y deja mandar al reproductor',
        (b) async {
      await b.abre(pelicula());
      await b.esperaReal(_ms * 6200);
      await b.avanza(_ms * 600);
      expect(b.capas(), isEmpty);
    }, timeout: const Timeout(Duration(seconds: 60)));
  });

  // Con el mando no se puede llegar a «Reintentar» ni a «Reproducir ahora»: el
  // foco se queda en el nodo del reproductor (el autofocus del botón no actúa
  // porque el foco ya está puesto) y las teclas manejan el vídeo tapado.
  // Es un defecto actual; los botones sí responden al toque.
  group('conexión demasiado lenta', () {
    // CARACTERIZACIÓN: cambiará con «controles»
    testReproductor('recorrido con el mando $marcaControles', (b) async {
      await conexionLenta(b);
      expect(b.foco(), 'mando');
      const pasos = [
        (Tecla.arriba, 'sí | - | conexion-lenta | mando | ▶'),
        (Tecla.abajo, 'sí | - | conexion-lenta | mando | ▶'),
        (Tecla.izq, 'sí | - | conexion-lenta | mando | ▶'),
        (Tecla.der, 'sí | - | conexion-lenta | mando | ▶'),
        (Tecla.canalMas, 'sí | - | conexion-lenta | mando | ▶'),
        (Tecla.canalMenos, 'sí | - | conexion-lenta | mando | ▶'),
        (Tecla.guia, 'no | - | conexion-lenta | mando | ▶'),
        (Tecla.ok, 'sí | - | conexion-lenta+mini-barra | mando | ▶'),
        (Tecla.ok, 'sí | alternar | conexion-lenta+mini-barra | mando | ⏸'),
        (Tecla.playPausa, 'sí | alternar | conexion-lenta+mini-barra | mando | ▶'),
        (Tecla.menu, 'sí | - | conexion-lenta+mini-barra+ajustes | cerrar | ▶'),
        (Tecla.ok, 'sí | - | conexion-lenta+mini-barra | mando | ▶'),
        (Tecla.okLargo, 'sí | - | conexion-lenta+mini-barra+ajustes | cerrar | ▶'),
        (Tecla.ok, 'sí | - | conexion-lenta+mini-barra | mando | ▶'),
        (Tecla.atras, 'no | - | conexion-lenta+mini-barra+aviso-salir | mando | ▶'),
        (Tecla.atras, 'no | dispose | FUERA | ambito | ▶'),
      ];
      for (final (k, esperado) in pasos) {
        b.motor.ordenes.clear();
        final c = await b.pulsa(k);
        expect('${c ? 'sí' : 'no'} | ${b.foto()}', esperado, reason: k.name);
      }
    }, timeout: const Timeout(Duration(seconds: 60)));

    testReproductor('Reintentar reabre; y después «Reproducir ahora»',
        (b) async {
      await conexionLenta(b);
      expect(find.text('Reproducir ahora'), findsOneWidget);
      await b.t.tap(find.text('Reintentar'));
      await b.asienta();
      expect(b.motor.ordenes, ['open pelicula.mkv @0s']);
      // El reintento no vuelve a poner el velo de pre-búfer.
      expect(b.capas(), isEmpty);
    }, timeout: const Timeout(Duration(seconds: 60)));

    testReproductor('se va sola en cuanto la posición avanza de verdad',
        (b) async {
      await conexionLenta(b);
      b.motor.emitePosicion(const Duration(seconds: 100));
      await b.asienta();
      b.motor.emitePosicion(const Duration(seconds: 200));
      await b.asienta();
      expect(b.capas(), ['conexion-lenta'], reason: 'un salto no cuenta');
      await b.esperaReal(_ms * 300);
      b.motor.emitePosicion(const Duration(milliseconds: 200300));
      await b.asienta();
      expect(b.capas(), isEmpty);
    }, timeout: const Timeout(Duration(seconds: 60)));
  });

  group('salto acumulado', () {
    testReproductor('pulsaciones rápidas: suma pasos de 10 s, un solo salto',
        (b) async {
      await peliculaReproduciendo(b);
      for (var i = 0; i < 4; i++) {
        await b.pulsa(Tecla.der);
      }
      expect(b.motor.ordenes, isEmpty);
      await b.avanza(_ms * 400);
      expect(b.motor.ordenes, ['seek 640s', 'play']);
    });

    testReproductor('mantener pulsado sube el paso a 30 s y luego a 60 s',
        (b) async {
      await peliculaReproduciendo(b);
      // Repeticiones cada ~200 ms reales; el paso sube como mucho cada 750 ms.
      final objetivos = <int>[];
      int proyectado() {
        final t = b.t
            .widgetList<Text>(find.descendant(
                of: PlayerBench.miniBarra, matching: find.byType(Text)))
            .elementAt(1)
            .data!;
        final p = t.split(':').map(int.parse).toList();
        return p.fold(0, (a, x) => a * 60 + x);
      }

      await b.t.sendKeyDownEvent(Tecla.der.logica, platform: 'android');
      await b.t.pump();
      objetivos.add(proyectado());
      for (var i = 0; i < 10; i++) {
        await b.esperaReal(_ms * 200);
        await b.t.sendKeyRepeatEvent(Tecla.der.logica, platform: 'android');
        await b.t.pump();
        objetivos.add(proyectado());
      }
      await b.t.sendKeyUpEvent(Tecla.der.logica, platform: 'android');
      final pasos = [
        for (var i = 1; i < objetivos.length; i++)
          objetivos[i] - objetivos[i - 1]
      ];
      expect(pasos.toSet(), {10, 30, 60});
      expect(pasos, [...pasos]..sort(), reason: 'solo sube');
      expect(b.motor.ordenes, isEmpty);
      await b.avanza(_ms * 400);
      expect(b.motor.ordenes, ['seek ${objetivos.last}s', 'play']);
    });

    testReproductor('topes: 0 s y 1 s antes del final', (b) async {
      await b.reproduce(pelicula(), posicion: const Duration(seconds: 5));
      await b.pulsa(Tecla.izq);
      await b.avanza(_ms * 400);
      expect(b.motor.ordenes, ['seek 0s', 'play']);
      b.motor.ordenes.clear();
      b.motor.emitePosicion(const Duration(minutes: 59, seconds: 58));
      await b.asienta();
      await b.pulsa(Tecla.der);
      await b.avanza(_ms * 400);
      expect(b.motor.ordenes, ['seek 3599s', 'play']);
    });

    testReproductor('sin duración conocida no hay salto', (b) async {
      await b.reproduce(pelicula(), duracion: Duration.zero);
      await b.pulsa(Tecla.der);
      await b.avanza(_ms * 400);
      expect(b.motor.ordenes, isEmpty);
      expect(b.capas(), isEmpty);
    });
  });
}
