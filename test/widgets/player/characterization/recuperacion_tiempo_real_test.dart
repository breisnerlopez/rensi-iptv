// Lo que el reproductor mide con el reloj REAL (`Stopwatch`, `DateTime.now()`),
// que `flutter_test` no puede adelantar: velo de pre-búfer, tarjeta de conexión
// lenta, aceleración del salto. Estos tests esperan de verdad.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/prefs/bufer_prefs.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import '../../../helpers/player/player_bench.dart';
import 'estados.dart';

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

    testReproductor(
        '«Reproducir ahora» sin datos: el aviso sigue hasta que se mueve',
        (b) async {
      b.motor.cargaSolo = false; // el servidor aún no ha dado nada
      await b.abre(pelicula());
      await b.quitaPrebufer();
      expect(b.capas(), ['rebufer']);
      final aviso = find.descendant(
          of: find.byType(PlayerBufferingIndicator),
          matching: find.byType(CircularProgressIndicator));
      expect(aviso, findsOneWidget, reason: 'nunca en negro sin decir nada');
      await b.avanza(const Duration(seconds: 5));
      expect(aviso, findsOneWidget);
      b.motor.emitePosicion(const Duration(seconds: 100));
      await b.asienta();
      expect(aviso, findsOneWidget, reason: 'un salto no es imagen');
      await b.esperaReal(_ms * 300);
      b.motor.emitePosicion(const Duration(milliseconds: 100300));
      await b.asienta();
      expect(aviso, findsNothing);
    });

    testReproductor('directo: el objetivo es el de «Empezar el canal cuando '
        'haya» (8 s de fábrica)', (b) async {
      final c = canales();
      b.motor.propiedades['demuxer-cache-duration'] = '1';
      await b.abre(c[0], cola: c);
      await b.avanza(_ms * 600);
      expect(find.text('1 s / 8 s'), findsOneWidget);
    });

    testReproductor('directo con «Enseguida»: el objetivo del velo es 4 s, como '
        'antes', (b) async {
      await liveStartSeconds.write(0);
      final c = canales();
      b.motor.propiedades['demuxer-cache-duration'] = '1';
      await b.abre(c[0], cola: c);
      await b.avanza(_ms * 600);
      expect(find.text('1 s / 4 s'), findsOneWidget);
    });

    for (final (tipo, abre, meta) in [
      ('película', (PlayerBench b) => b.abre(pelicula()), 7),
      (
        'directo',
        (PlayerBench b) => b.abre(canales().first, cola: canales()),
        8
      ),
    ]) {
      testReproductor('$tipo: la velocidad sale antes que `cache-speed`',
          (b) async {
        void cache(int bytes) => b.motor.propiedades['demuxer-cache-state'] =
            '{"eof":false,"total-bytes":$bytes,"fw-bytes":$bytes}';
        b.motor.propiedades.remove('cache-speed');
        b.motor.propiedades.remove('demuxer-cache-duration');
        await abre(b);
        await b.avanza(_ms * 600);
        expect(b.capas(), ['prebufer']);
        expect(find.textContaining('MB/s'), findsNothing);
        expect(find.textContaining('—'), findsNothing);
        expect(find.textContaining('$meta s'), findsNothing);
        expect(find.byType(LinearProgressIndicator), findsNothing);

        cache(5000000); // lo del sondeo: no es velocidad
        b.motor.propiedades['cache-speed'] = '0';
        b.motor.propiedades['demuxer-cache-duration'] = '0';
        await b.avanza(_ms * 500);
        expect(find.textContaining('MB/s'), findsNothing);
        expect(find.textContaining('$meta s'), findsNothing);

        await b.esperaReal(_ms * 300);
        cache(6000000);
        b.motor.propiedades['demuxer-cache-duration'] = '2';
        await b.avanza(_ms * 500);
        expect(find.textContaining(RegExp(r'^\d+\.\d\d MB/s$')), findsOneWidget);
        expect(find.text('2 s / $meta s'), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
      });
    }

    testReproductor('MP4 lento: ningún campo hasta que entra el primer dato',
        (b) async {
      b.motor.cargaSolo = false;
      for (final p in ['cache-speed', 'demuxer-cache-duration']) {
        b.motor.propiedades.remove(p); // mpv sigue abriendo: sin demuxer
      }
      await b.abre(pelicula());
      for (var i = 0; i < 6; i++) {
        await b.avanza(_ms * 500);
        expect(b.capas(), ['prebufer']);
        expect(find.textContaining(RegExp('MB/s|—|7 s')), findsNothing);
      }
      b.motor.propiedades['demuxer-cache-duration'] = '1';
      b.motor.propiedades['cache-speed'] = '524288';
      await b.avanza(_ms * 600);
      expect(find.text('0.50 MB/s'), findsOneWidget);
      expect(find.text('1 s / 7 s'), findsOneWidget);
    });

    testReproductor('6 s sin entrar datos: se va y deja mandar al reproductor',
        (b) async {
      await b.abre(pelicula());
      await b.esperaReal(_ms * 6200);
      await b.avanza(_ms * 600);
      expect(b.capas(), isEmpty);
    }, timeout: const Timeout(Duration(seconds: 60)));
  });

  // La tarjeta tiene el foco: arriba y abajo van de un botón a otro, OK pulsa el
  // enfocado, ATRÁS sale y ninguna otra tecla maneja el vídeo tapado.
  Future<void> recorre(PlayerBench b, List<(Tecla, String)> pasos) async {
    for (final (k, esperado) in pasos) {
      b.motor.ordenes.clear();
      final c = await b.pulsa(k);
      expect('${c ? 'sí' : 'no'} | ${b.foto()}', esperado, reason: k.name);
    }
  }

  group('conexión demasiado lenta', () {
    testReproductor('recorrido con el mando: lo primero, ver ya', (b) async {
      await conexionLenta(b);
      expect(b.foco(), 'Reproducir ahora');
      await recorre(b, const [
        (Tecla.abajo, 'sí | - | conexion-lenta | Reintentar | ▶'),
        (Tecla.arriba, 'sí | - | conexion-lenta | Reproducir ahora | ▶'),
        (Tecla.izq, 'sí | - | conexion-lenta | Reproducir ahora | ▶'),
        (Tecla.der, 'sí | - | conexion-lenta | Reproducir ahora | ▶'),
        (Tecla.canalMas, 'sí | - | conexion-lenta | Reproducir ahora | ▶'),
        (Tecla.guia, 'sí | - | conexion-lenta | Reproducir ahora | ▶'),
        (Tecla.playPausa, 'sí | - | conexion-lenta | Reproducir ahora | ▶'),
        (Tecla.menu, 'sí | - | conexion-lenta | Reproducir ahora | ▶'),
        (Tecla.dos, 'sí | - | conexion-lenta | Reproducir ahora | ▶'),
        (Tecla.ok, 'sí | play | - | mando | ▶'),
        (Tecla.atras, 'no | dispose | FUERA | ambito | ▶'),
      ]);
    }, timeout: const Timeout(Duration(seconds: 60)));

    testReproductor('Reintentar con el mando reabre', (b) async {
      await conexionLenta(b);
      await recorre(b, const [
        (Tecla.abajo, 'sí | - | conexion-lenta | Reintentar | ▶'),
        (Tecla.ok, 'sí | open pelicula.mkv | - | mando | ▶'),
      ]);
    }, timeout: const Timeout(Duration(seconds: 60)));

    testReproductor('ATRÁS sale a la primera', (b) async {
      await conexionLenta(b);
      await recorre(b, const [
        (Tecla.atras, 'no | dispose | FUERA | ambito | ▶'),
      ]);
    }, timeout: const Timeout(Duration(seconds: 60)));

    testReproductor('Reintentar reabre; y después «Reproducir ahora»',
        (b) async {
      await conexionLenta(b);
      expect(find.text('Reproducir ahora'), findsOneWidget);
      await b.t.tap(find.text('Reintentar'));
      await b.asienta();
      expect(b.motor.ordenes, ['open pelicula.mkv']);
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

  testReproductor('sin ninguna medida en 25 s: no responde, y OK reintenta',
      (b) async {
    await sinRespuesta(b);
    await recorre(b, const [
      (Tecla.menu, 'sí | - | sin-respuesta | Reintentar | ▶'),
      (Tecla.ok, 'sí | open pelicula.mkv | - | mando | ▶'),
    ]);
  }, timeout: const Timeout(Duration(seconds: 60)));

  group('salto acumulado', () {
    testReproductor('pulsaciones rápidas: suma pasos de 10 s, un solo salto',
        (b) async {
      await peliculaReproduciendo(b);
      for (var i = 0; i < 4; i++) {
        await b.pulsa(Tecla.der);
      }
      await b.avanza(_ms * 400);
      expect(b.motor.ordenes, isEmpty, reason: 'espera 700 ms');
      await b.avanza(_ms * 400);
      expect(b.motor.ordenes, ['seek 640s', 'play']);
    });

    testReproductor('mantener pulsado sube el paso a 30 s y luego a 60 s',
        (b) async {
      await peliculaReproduciendo(b);
      // Repeticiones cada ~200 ms reales; el paso sube como mucho cada 750 ms.
      final objetivos = <int>[];
      int proyectado() =>
          b.controlesTv!.controller.displayPosition.inSeconds;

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
      await b.avanza(_ms * 800);
      expect(b.motor.ordenes, ['seek ${objetivos.last}s', 'play']);
    });

    testReproductor('topes: 0 s y 1 s antes del final', (b) async {
      await b.reproduce(pelicula(), posicion: const Duration(seconds: 5));
      await b.pulsa(Tecla.izq);
      await b.avanza(_ms * 800);
      expect(b.motor.ordenes, ['seek 0s', 'play']);
      b.motor.ordenes.clear();
      b.motor.emitePosicion(const Duration(minutes: 59, seconds: 58));
      await b.asienta();
      await b.pulsa(Tecla.der);
      await b.avanza(_ms * 800);
      expect(b.motor.ordenes, ['seek 3599s', 'play']);
    });

    testReproductor('sin duración conocida no hay salto', (b) async {
      await b.reproduce(pelicula(), duracion: Duration.zero);
      await b.pulsa(Tecla.der);
      await b.avanza(_ms * 800);
      expect(b.motor.ordenes, isEmpty);
      expect(b.capas(), ['transporte(play)'], reason: 'se ve que se pulsó');
    });
  });
}
