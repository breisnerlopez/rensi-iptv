// Cine y series: un fallo pasajero se reintenta solo, sin perder el punto; uno
// definitivo, no.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/widgets/player/controls/player_links.dart';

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

/// Cuenta las veces que la app pregunta por el código.
List<Duration> _cuentaPreguntas(PlayerBench b) {
  final plazos = <Duration>[];
  PlayerLinks.httpStatus = (_, __, plazo) async {
    plazos.add(plazo);
    return b.motor.estadoHttp;
  };
  return plazos;
}

void _red(PlayerBench b, String red) {
  const canal = 'dev.fluttercommunity.plus/connectivity_status';
  b.t.binding.defaultBinaryMessenger.handlePlatformMessage(canal,
      const StandardMethodCodec().encodeSuccessEnvelope([red]), (_) {});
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
    // Otra vez en el mismo sitio, nada más volver: tampoco pasa. El archivo
    // acaba ahí: se dice y se queda en el episodio, como una película.
    b.motor.ordenes.clear();
    b.motor.avanzaSolo(2);
    await b.avanza(_s * 20);
    expect(b.motor.ordenes, ['stop']);
    expect(PlayerState.currentContent!.id, episodios()[1].id);
    expect(find.textContaining('Se cortó antes del final'), findsOneWidget);
  });

  testReproductor('cortes seguidos en sitios distintos: siempre el mismo episodio',
      (b) async {
    await serieReproduciendo(b);
    for (final seg in [600, 700, 800]) {
      b.motor.ordenes.clear();
      b.motor.avanzaSolo(2);
      await b.avanza(_s * 9);
      expect(b.motor.ordenes, ['stop', 'open ep2.mkv [2/3] @${seg}s']);
      expect(PlayerState.currentContent!.id, episodios()[1].id);
      b.motor.emitePosicion(Duration(seconds: seg + 100));
      await b.avanza(_s);
    }
  });

  testReproductor('el final de verdad sí pasa al siguiente', (b) async {
    await serieReproduciendo(b);
    b.motor.ordenes.clear();
    b.motor.terminaYSigue(2);
    await b.avanza(_s * 2);
    expect(b.motor.ordenes, isEmpty);
    expect(PlayerState.currentContent!.id, episodios()[2].id);
  });

  testReproductor(
      'la duración del episodio anterior no cuenta para el siguiente',
      (b) async {
    final e = episodios();
    await b.reproduce(e[0], cola: e);
    // El segundo no dice cuánto dura y acaba de verdad a los 20 min.
    b.motor.duracion = Duration.zero;
    b.motor.terminaYSigue(1);
    await b.avanza(_s * 2);
    expect(PlayerState.currentContent!.id, e[1].id);
    b.motor.emitePosicion(const Duration(minutes: 20));
    await b.avanza(_s);
    b.motor.ordenes.clear();
    b.motor.avanzaSolo(2);
    await b.avanza(_s * 2);
    expect(b.motor.ordenes, isEmpty);
    expect(PlayerState.currentContent!.id, e[2].id);
  });

  testReproductor('un formato que no se entiende no se reintenta', (b) async {
    await peliculaReproduciendo(b);
    b.motor.ordenes.clear();
    b.motor.emiteError('Failed to recognize file format.');
    await b.avanza(_s * 20);
    expect(b.motor.ordenes, isEmpty);
    expect(b.capas(), contains('error'));
  });

  testReproductor('dos avisos del mismo fallo cuentan como uno', (b) async {
    await b.abre(pelicula());
    final preguntas = _cuentaPreguntas(b);
    b.motor.estadoHttp = 403;
    b.motor.ordenes.clear();
    b.motor.cargaSolo = false;
    b.motor.emiteError(_noAbre);
    b.motor.emiteError(_noAbre);
    await b.avanza(const Duration(milliseconds: 900));
    expect(b.capas(), isNot(contains('error')));
    b.motor.cargaSolo = true;
    await b.avanza(_s * 3);
    expect(_aperturas(b), 1);
    expect(b.capas(), isNot(contains('error')));
    expect(preguntas.length, lessThanOrEqualTo(1));
  });

  testReproductor('caído: una sola pregunta en toda la tanda', (b) async {
    await b.abre(pelicula());
    final preguntas = _cuentaPreguntas(b);
    b.motor.estadoHttp = 503;
    b.motor.ordenes.clear();
    await _falla(b, 25);
    expect(_aperturas(b), 4);
    expect(b.capas(), ['error']);
    expect(preguntas, hasLength(1));
    expect(preguntas.single, lessThan(_s * 2),
        reason: 'acaba antes de que toque reabrir');
  });

  for (final directo in [false, true]) {
    testReproductor(
        'vuelve la red con un reintento en espera: se abre una vez '
        '(${directo ? 'directo' : 'película'})', (b) async {
      await (directo ? directoReproduciendo(b) : peliculaReproduciendo(b));
      b.motor.emiteBuffering(true);
      b.motor.emiteError(_noAbre);
      await b.avanza(const Duration(milliseconds: 300));
      b.motor.ordenes.clear();
      _red(b, 'none');
      await b.avanza(const Duration(milliseconds: 100));
      _red(b, 'wifi');
      await b.avanza(_s * 8);
      expect(_aperturas(b), 1);
    });
  }

  testReproductor('un reintento que vence con otra reapertura en marcha sobra',
      (b) async {
    await serieReproduciendo(b);
    final parada = b.motor.paradaColgada = Completer<void>();
    b.motor.cargaSolo = false;
    b.motor.emiteError(_noAbre);
    b.motor.avanzaSolo(2); // para, y esa orden tarda
    await b.avanza(const Duration(milliseconds: 1500)); // ya espera a que pare
    b.motor.ordenes.clear();
    b.motor.cargaSolo = true;
    b.motor.emiteError(_noAbre);
    _red(b, 'none');
    await b.avanza(const Duration(milliseconds: 100));
    _red(b, 'wifi');
    await b.avanza(const Duration(milliseconds: 1500));
    parada.complete();
    b.motor.paradaColgada = null;
    await b.avanza(_s * 8);
    expect(_aperturas(b), 1);
  });

  testReproductor('ATRÁS: ni una petición más', (b) async {
    await b.abre(pelicula());
    b.motor.estadoHttp = 503;
    await _falla(b, 1); // ya va por el segundo fallo
    final preguntas = _cuentaPreguntas(b);
    b.motor.ordenes.clear();
    await b.pulsa(Tecla.atras);
    await b.avanza(_s * 20);
    expect(b.fuera, isTrue);
    expect(_aperturas(b), 0);
    expect(preguntas, isEmpty);
  });

  testReproductor('directo que no abre: «tcp:» se trata como siempre',
      (b) async {
    await b.abre(canales().first);
    b.motor.emiteError('tcp: Connection to tcp://x:80 failed: timed out');
    await b.asienta();
    expect(b.capas(), contains('error'));
  });
}
