// Cortes del directo: aviso con el número de intento, espera creciente y tope.
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/player_state.dart';

import '../../../helpers/player/player_bench.dart';
import 'estados.dart';

const _s = Duration(seconds: 1);
const _audio = 'Error decoding audio.';
const _noAbre = 'Failed to open http://panel.invalid/canal1.ts.';

Future<void> _avanza(PlayerBench b, int n) async {
  for (var i = 0; i < n; i++) {
    b.motor.emitePosicion(b.motor.state.position + _s);
    await b.avanza(_s);
  }
}

/// Un canal que ya se estaba viendo.
Future<void> _viendo(PlayerBench b) async {
  await directoReproduciendo(b);
  await _avanza(b, 20);
  b.motor.ordenes.clear();
}

int _aperturas(PlayerBench b) =>
    b.motor.ordenes.where((o) => o.startsWith('open')).length;

void main() {
  setUpAll(PlayerBench.prepara);

  group('aviso', () {
    testReproductor('colgado: dice que se perdió la conexión y el intento', (
      b,
    ) async {
      await _viendo(b);
      b.motor.cargaSolo = false;
      b.motor.emiteBuffering(true);
      await b.avanza(_s * 2);
      expect(
        find.textContaining('Se perdió'),
        findsNothing,
        reason: 'un búfer corto no es un corte',
      );
      await b.avanza(_s * 5);
      expect(find.text('Se perdió la conexión. Reintentando…'), findsOneWidget);
      await b.avanza(_s * 9);
      expect(find.textContaining('(intento 1)'), findsOneWidget);
      b.motor.emiteBuffering(false);
      await _avanza(b, 2);
      expect(find.textContaining('Se perdió'), findsNothing);
      expect(b.capas(), isNot(contains('error')));
    });

    testReproductor('un canal que aún no ha abierto no «perdió» nada', (
      b,
    ) async {
      await directoReproduciendo(b);
      b.motor.cargaSolo = false;
      b.motor.emiteError(_noAbre);
      await b.avanza(_s * 2);
      expect(find.textContaining('Se perdió'), findsNothing);
    });
  });

  group('tope', () {
    testReproductor('se cierra siempre: 12 seguidas y luego una cada 45 s', (
      b,
    ) async {
      await _viendo(b);
      final cuando = <int>[];
      for (var t = 0; t < 400; t++) {
        final antes = _aperturas(b);
        if (!b.motor.state.completed) b.motor.emiteCompletado(true);
        await b.avanza(_s);
        if (_aperturas(b) > antes) cuando.add(t);
      }
      expect(cuando[11] - cuando[10], greaterThan(20));
      expect(cuando.sublist(12), isNotEmpty);
      for (var i = 13; i < cuando.length; i++) {
        expect(cuando[i] - cuando[i - 1], 45, reason: '$cuando');
      }
      expect(cuando[1] - cuando[0], lessThan(5));
      expect(b.capas(), isNot(contains('error')));
      expect(find.text('Se perdió la conexión. Reintentando…'), findsOneWidget);
      expect(b.foco(), 'Intentar de nuevo');
      b.motor.ordenes.clear();
      await b.pulsa(Tecla.ok);
      expect(_aperturas(b), 1, reason: 'OK reabre ya');
      expect(find.text('Intentar de nuevo'), findsNothing);
    });

    for (final rechazo in [401, 403]) {
      testReproductor(
        'rechazo ($rechazo): 5 y pantalla; no insiste por debajo',
        (b) async {
          await _viendo(b);
          b.motor.estadoHttp = rechazo;
          b.motor.cargaSolo = false;
          for (final e in [1, 2, 4, 8, 16, 0]) {
            b.motor.emiteCompletado(true); // mpv da también el final
            b.motor.emiteError(_noAbre);
            await b.avanza(_s * e + const Duration(milliseconds: 100));
          }
          expect(_aperturas(b), 5);
          expect(b.capas(), contains('error'));
          b.motor.emiteCompletado(false);
          b.motor.emiteCompletado(true);
          b.motor.emiteBuffering(false);
          b.motor.emiteBuffering(true);
          await b.avanza(_s * 120);
          expect(_aperturas(b), 5);
        },
      );
    }

    testReproductor('«Connection refused» no salta a la pantalla de error', (
      b,
    ) async {
      await _viendo(b);
      b.motor.cargaSolo = false;
      b.motor.emiteError(
        'tcp: Connection to tcp://panel.invalid:80 failed: Connection refused',
      );
      b.motor.emiteError(_noAbre);
      await b.avanza(_s * 2);
      expect(b.capas(), isNot(contains('error')));
      expect(_aperturas(b), 1);
    });

    testReproductor('servidor caído: sigue más allá de 5 y vuelve sola', (
      b,
    ) async {
      await _viendo(b);
      b.motor.cargaSolo = false;
      b.motor.emiteError(_noAbre);
      var seg = 0;
      for (; seg < 90; seg++) {
        final antes = _aperturas(b);
        await b.avanza(_s);
        if (_aperturas(b) > antes) b.motor.emiteError(_noAbre);
      }
      expect(b.capas(), isNot(contains('error')));
      expect(find.textContaining('(intento '), findsOneWidget);
      b.motor.cargaSolo = true; // vuelve
      b.motor.ordenes.clear();
      await b.avanza(_s * 16);
      expect(_aperturas(b), 1);
      await _avanza(b, 3);
      expect(find.textContaining('Se perdió'), findsNothing);
    });

    for (final (minutos, como) in [
      (5, 'rechaza la conexión'),
      (15, 'rechaza la conexión'),
      (5, 'se cuelga'),
      (15, 'se cuelga'),
    ]) {
      testReproductor('caída de $minutos min ($como): al volver, se ve sola', (
        b,
      ) async {
        await _viendo(b);
        final rechaza = como == 'rechaza la conexión';
        b.motor.cargaSolo = false;
        rechaza ? b.motor.emiteError(_noAbre) : b.motor.emiteBuffering(true);
        for (var seg = 0; seg < minutos * 60; seg++) {
          final antes = _aperturas(b);
          await b.avanza(_s);
          if (rechaza && _aperturas(b) > antes) b.motor.emiteError(_noAbre);
        }
        expect(b.capas(), isNot(contains('error')));
        expect(
          find.text('Se perdió la conexión. Reintentando…'),
          findsOneWidget,
        );
        expect(b.foco(), 'Intentar de nuevo');
        b.motor.cargaSolo = true;
        b.motor.ordenes.clear();
        await b.avanza(_s * 46);
        expect(_aperturas(b), 1);
        await _avanza(b, 2);
        expect(find.textContaining('Se perdió'), findsNothing);
        expect(find.text('Intentar de nuevo'), findsNothing);
        await _avanza(b, 60);
        expect(_aperturas(b), 1, reason: 'ya no insiste');
      });
    }

    /// Se corta, se agotan los intentos rápidos y pasan [seg] segundos más.
    Future<void> caido(PlayerBench b, int seg) async {
      for (var i = 0; i < seg; i++) {
        final antes = _aperturas(b);
        await b.avanza(_s);
        if (_aperturas(b) > antes) b.motor.emiteError(_noAbre);
      }
    }

    for (final rechazo in [401, 403]) {
      testReproductor('esperando, un $rechazo repetido sí es definitivo', (
        b,
      ) async {
        await _viendo(b);
        b.motor.cargaSolo = false;
        b.motor.emiteError(_noAbre);
        await caido(b, 300);
        b.motor.estadoHttp = 502; // el proxy contesta, la emisión sigue caída
        await caido(b, 300);
        expect(b.capas(), isNot(contains('error')));
        b.motor.estadoHttp = rechazo;
        b.motor.ordenes.clear();
        await caido(b, 600);
        expect(_aperturas(b), 3);
        expect(b.capas(), contains('error'));
      });
    }

    testReproductor('404 pasajero en un canal que se veía: vuelve solo', (
      b,
    ) async {
      await _viendo(b);
      b.motor
        ..cargaSolo = false
        ..estadoHttp = 404
        ..emiteError(_noAbre);
      await caido(b, 360);
      expect(b.capas(), isNot(contains('error')));
      b.motor
        ..cargaSolo = true
        ..estadoHttp = 200;
      await b.avanza(_s * 46);
      await _avanza(b, 2);
      expect(find.textContaining('Se perdió'), findsNothing);
      expect(b.capas(), isNot(contains('error')));
    });

    testReproductor(
      '404 que no se pasa: pantalla de error y se deja de pedir',
      (b) async {
        await _viendo(b);
        b.motor
          ..cargaSolo = false
          ..estadoHttp = 404
          ..emiteError(_noAbre);
        await caido(b, 900);
        expect(b.capas(), contains('error'));
        expect(b.foco(), 'Intentar de nuevo');
        b.motor.ordenes.clear();
        await caido(b, 300);
        expect(_aperturas(b), 0);
      },
    );

    testReproductor('404 en un canal que no llegó a verse: 5 y pantalla', (
      b,
    ) async {
      await directoReproduciendo(b);
      b.motor.ordenes.clear();
      b.motor
        ..cargaSolo = false
        ..estadoHttp = 404
        ..emiteError(_noAbre);
      await caido(b, 40);
      expect(_aperturas(b), 5);
      expect(b.capas(), contains('error'));
    });

    testReproductor('esperando se puede cambiar de canal', (b) async {
      await _viendo(b);
      final antes = PlayerState.currentContent!.id;
      b.motor.cargaSolo = false;
      b.motor.emiteBuffering(true);
      await b.avanza(_s * 300);
      expect(b.foco(), 'Intentar de nuevo');
      b.motor.cargaSolo = true;
      await b.pulsa(Tecla.canalMas);
      await b.avanza(_s * 2);
      expect(PlayerState.currentContent!.id, isNot(antes));
      expect(find.textContaining('Se perdió'), findsNothing);
      b.motor.ordenes.clear();
      await _avanza(b, 100);
      expect(_aperturas(b), 0);
    });

    for (final cada in [8, 13, 20]) {
      testReproductor('emisión que se cierra cada $cada s: se sigue viendo', (
        b,
      ) async {
        await _viendo(b);
        for (var i = 0; i < 40; i++) {
          b.motor.emitePlaying(false);
          b.motor.emiteCompletado(true);
          await b.avanza(const Duration(milliseconds: 2100));
          expect(_aperturas(b), i + 1);
          await _avanza(b, cada);
        }
        expect(b.capas(), isNot(contains('error')));
        expect(find.textContaining('Se perdió'), findsNothing);
      });
    }

    testReproductor('tras medio minuto viéndose, la cuenta empieza de cero', (
      b,
    ) async {
      await _viendo(b);
      for (var i = 0; i < 15; i++) {
        b.motor.emiteCompletado(true);
        await b.avanza(_s * 2);
        await _avanza(b, 40);
      }
      expect(_aperturas(b), 15);
      expect(b.capas(), isNot(contains('error')));
    });
  });

  group('audio', () {
    testReproductor('falla sin parar y el vídeo avanza: avisa una vez', (
      b,
    ) async {
      await _viendo(b);
      for (var i = 0; i < 30; i++) {
        b.motor.emiteError(_audio);
        await _avanza(b, 1);
        if (i == 2) expect(find.textContaining('Sin sonido'), findsNothing);
        if (i == 7) expect(find.textContaining('Sin sonido'), findsOneWidget);
      }
      expect(
        find.textContaining('Sin sonido'),
        findsNothing,
        reason: 'una vez',
      );
      expect(b.capas(), isNot(contains('error')));
      expect(_aperturas(b), 0);
    });

    testReproductor('un trozo dañado de 2 s no avisa', (b) async {
      await _viendo(b);
      for (var i = 0; i < 60; i++) {
        b.motor.emiteError(_audio);
      }
      await _avanza(b, 1);
      b.motor.emiteError(_audio);
      await _avanza(b, 10);
      expect(find.textContaining('Sin sonido'), findsNothing);
    });

    testReproductor('si se recupera con el reintento en espera, no reabre', (
      b,
    ) async {
      await _viendo(b);
      b.motor.emiteError(_audio);
      await b.avanza(const Duration(milliseconds: 10500)); // pedido, en espera
      expect(_aperturas(b), 0);
      await b.avanza(_s * 1);
      expect(_aperturas(b), 1);
      // El segundo reintento espera 2 s: vuelve antes.
      b.motor.ordenes.clear();
      await b.avanza(const Duration(milliseconds: 10200));
      await _avanza(b, 20);
      expect(_aperturas(b), 0);
    });
  });

  testReproductor(
      'película que acaba antes de tiempo: se reabre; si repite y repite, '
      'error y botón', (b) async {
    await peliculaReproduciendo(b);
    b.motor.ordenes.clear();
    Future<void> corta(int seg) async {
      b.motor.emiteCompletado(true);
      b.motor.emitePlaying(false);
      await b.avanza(_s * seg);
    }

    // 3 s de margen al decodificador y la espera que toque (2, 4 y 8 s).
    for (final seg in [6, 8, 12]) {
      await corta(seg);
      expect(b.motor.ordenes, ['open pelicula.mkv @600s']);
      expect(b.capas(), isNot(contains('error')));
      b.motor.ordenes.clear();
    }
    // Reabierta tres veces, acaba en el mismo punto: el archivo termina ahí.
    await corta(40);
    expect(b.motor.ordenes, isEmpty);
    expect(b.capas(), contains('error'));
    expect(find.textContaining('Se cortó antes del final'), findsOneWidget);
    await b.pulsa(Tecla.ok);
    expect(b.motor.ordenes, contains('open pelicula.mkv @600s'));
  });
}
