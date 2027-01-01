// Cine y series: un fallo pasajero se reintenta solo, sin perder el punto; uno
// definitivo, no.
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/player_state.dart';

import '../../../helpers/player/player_bench.dart';
import 'estados.dart';

const _s = Duration(seconds: 1);
const _noAbre = 'Failed to open http://panel.invalid/x.mkv.';

int _aperturas(PlayerBench b) =>
    b.motor.ordenes.where((o) => o.startsWith('open')).length;

/// Todas las aperturas fallan durante [seg] segundos.
Future<void> _falla(PlayerBench b, int seg) async {
  b.motor.cargaSolo = false;
  b.motor.emiteError(_noAbre);
  for (var i = 0; i < seg; i++) {
    final antes = _aperturas(b);
    await b.avanza(_s);
    if (_aperturas(b) > antes) b.motor.emiteError(_noAbre);
  }
}

void main() {
  setUpAll(PlayerBench.prepara);

  testReproductor('al abrir: «Reintentando…» en vez de la pantalla de error',
      (b) async {
    await b.abre(pelicula());
    b.motor.ordenes.clear();
    await _falla(b, 12);
    expect(b.capas(), isNot(contains('error')));
    expect(find.textContaining('Reintentando… (intento 3)'), findsWidgets);
    await _falla(b, 12);
    expect(_aperturas(b), 4);
    expect(b.capas(), ['error']);
    expect(b.foco(), 'Intentar de nuevo');
  });

  testReproductor('«Connection refused» al abrir también se reintenta',
      (b) async {
    await b.abre(pelicula());
    b.motor.emiteError('tcp: Connection to tcp://x:80 failed: Connection refused');
    b.motor.emiteError(_noAbre);
    await b.avanza(_s * 2);
    expect(b.capas(), isNot(contains('error')));
  });

  for (final estado in [401, 403, 404, 410]) {
    testReproductor('$estado: lo confirma una vez y para', (b) async {
      await b.abre(pelicula());
      b.motor.ordenes.clear();
      b.motor.estadoHttp = estado;
      await _falla(b, 40);
      expect(_aperturas(b), 1);
      expect(b.capas(), ['error']);
    });
  }

  testReproductor('503 y luego bien: sigue donde iba y olvida los fallos',
      (b) async {
    await peliculaReproduciendo(b);
    for (var vez = 0; vez < 3; vez++) {
      b.motor.ordenes.clear();
      b.motor.estadoHttp = 503;
      b.motor.cargaSolo = false;
      b.motor.emiteError(_noAbre);
      await b.avanza(_s * 1);
      expect(b.motor.ordenes.single, startsWith('open pelicula.mkv @'));
      b.motor.emiteError(_noAbre);
      b.motor.cargaSolo = true;
      await b.avanza(_s * 3);
      expect(_aperturas(b), 2);
      for (var i = 0; i < 35; i++) {
        b.motor.emitePosicion(b.motor.state.position + _s);
        await b.avanza(_s);
      }
      expect(b.capas(), isNot(contains('rebufer')));
    }
  });

  testReproductor('corte a mitad de un episodio: no pasa al siguiente',
      (b) async {
    await serieReproduciendo(b);
    b.motor.ordenes.clear();
    b.motor.avanzaSolo(2);
    await b.avanza(_s * 2);
    expect(b.motor.ordenes, ['stop', 'open ep2.mkv [2/3] @600s']);
    expect(PlayerState.currentContent!.id, episodios()[1].id);
    // Otra vez en el mismo sitio: es que el archivo acaba ahí.
    b.motor.ordenes.clear();
    b.motor.avanzaSolo(2);
    await b.avanza(_s * 2);
    expect(b.motor.ordenes, isEmpty);
    expect(PlayerState.currentContent!.id, episodios()[2].id);
  });

  testReproductor('un formato que no se entiende no se reintenta', (b) async {
    await peliculaReproduciendo(b);
    b.motor.ordenes.clear();
    b.motor.emiteError('Failed to recognize file format.');
    await b.avanza(_s * 20);
    expect(b.motor.ordenes, isEmpty);
    expect(b.capas(), contains('error'));
  });
}
