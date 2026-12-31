// Cortes del directo: aviso con el número de intento, espera creciente y tope.
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/widgets/player/controls/player_links.dart';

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
    testReproductor('colgado: dice que se perdió la conexión y el intento',
        (b) async {
      await _viendo(b);
      b.motor.cargaSolo = false;
      b.motor.emiteBuffering(true);
      await b.avanza(_s * 2);
      expect(find.textContaining('Se perdió'), findsNothing,
          reason: 'un búfer corto no es un corte');
      await b.avanza(_s * 5);
      expect(find.text('Se perdió la conexión. Reintentando…'), findsOneWidget);
      await b.avanza(_s * 9);
      expect(find.textContaining('(intento 1)'), findsOneWidget);
      b.motor.emiteBuffering(false);
      await _avanza(b, 2);
      expect(find.textContaining('Se perdió'), findsNothing);
      expect(b.capas(), isNot(contains('error')));
    });

    testReproductor('un canal que aún no ha abierto no «perdió» nada',
        (b) async {
      await directoReproduciendo(b);
      b.motor.cargaSolo = false;
      b.motor.emiteError(_noAbre);
      await b.avanza(_s * 2);
      expect(find.textContaining('Se perdió'), findsNothing);
    });
  });

  group('tope', () {
    testReproductor('se cierra siempre: 12 reaperturas cada vez más separadas',
        (b) async {
      await _viendo(b);
      final cuando = <int>[];
      for (var t = 0; t < 400; t++) {
        final antes = _aperturas(b);
        if (!b.motor.state.completed) b.motor.emiteCompletado(true);
        await b.avanza(_s);
        if (_aperturas(b) > antes) cuando.add(t);
      }
      expect(_aperturas(b), 12, reason: '$cuando');
      expect(cuando.last - cuando[cuando.length - 2], greaterThan(20));
      expect(cuando[1] - cuando[0], lessThan(5));
      expect(b.capas(), contains('error'));
      expect(b.foco(), 'Intentar de nuevo');
      await b.pulsa(Tecla.ok);
      expect(_aperturas(b), 13, reason: 'OK empieza de nuevo');
    });

    testReproductor('rechazo (403): 5 y pantalla; no insiste por debajo',
        (b) async {
      await _viendo(b);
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
    });

    testReproductor('servidor caído: sigue más allá de 5 y vuelve sola',
        (b) async {
      await _viendo(b);
      PlayerLinks.serverDown = (_) async => true;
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

    testReproductor('servidor caído del todo: también acaba en pantalla',
        (b) async {
      await _viendo(b);
      PlayerLinks.serverDown = (_) async => true;
      b.motor.cargaSolo = false;
      b.motor.emiteError(_noAbre);
      for (var seg = 0; seg < 400; seg++) {
        final antes = _aperturas(b);
        await b.avanza(_s);
        if (_aperturas(b) > antes) b.motor.emiteError(_noAbre);
      }
      expect(_aperturas(b), 13);
      expect(b.capas(), contains('error'));
    });

    testReproductor('tras medio minuto viéndose, la cuenta empieza de cero',
        (b) async {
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
    testReproductor('falla sin parar y el vídeo avanza: avisa una vez',
        (b) async {
      await _viendo(b);
      for (var i = 0; i < 30; i++) {
        b.motor.emiteError(_audio);
        await _avanza(b, 1);
        if (i == 2) expect(find.textContaining('Sin sonido'), findsNothing);
        if (i == 7) expect(find.textContaining('Sin sonido'), findsOneWidget);
      }
      expect(find.textContaining('Sin sonido'), findsNothing, reason: 'una vez');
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

    testReproductor('si se recupera con el reintento en espera, no reabre',
        (b) async {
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

  testReproductor('película que acaba antes de tiempo: error y sigue donde iba',
      (b) async {
    await peliculaReproduciendo(b);
    b.motor.ordenes.clear();
    b.motor.emiteCompletado(true);
    b.motor.emitePlaying(false);
    await b.avanza(_s * 4);
    expect(b.capas(), contains('error'));
    expect(find.textContaining('Se cortó antes del final'), findsOneWidget);
    await b.pulsa(Tecla.ok);
    expect(b.motor.ordenes, contains('open pelicula.mkv @600s'));
  });
}
