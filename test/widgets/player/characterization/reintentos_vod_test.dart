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
      await b.avanza(_s * 2);
      expect(b.motor.ordenes.single, startsWith('open pelicula.mkv @'));
      b.motor.emiteError(_noAbre);
      b.motor.cargaSolo = true;
      await b.avanza(_s * 5);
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
    // Otra vez en el mismo sitio, nada más volver: tampoco pasa, y se reabre
    // (una red que va y viene corta así).
    b.motor.ordenes.clear();
    b.motor.avanzaSolo(2);
    await b.avanza(_s * 5);
    expect(b.motor.ordenes, ['stop', 'open ep2.mkv [2/3] @600s']);
    expect(PlayerState.currentContent!.id, episodios()[1].id);
    expect(b.capas(), isNot(contains('error')));
    // Y otra: el archivo acaba ahí. Se dice y se queda en el episodio, como
    // una película.
    b.motor.ordenes.clear();
    b.motor.avanzaSolo(2);
    await b.avanza(_s * 40);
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

  testReproductor(
      'sin red a mitad: reintenta sin tope (2, 4, 8, 15, 30, 30…) y nunca '
      'la pantalla de error', (b) async {
    await peliculaReproduciendo(b);
    final en = b.motor.state.position;
    b.motor.estadoHttp = null; // ni contesta
    b.motor.ordenes.clear();
    b.motor.cargaSolo = false;
    b.motor.emiteError(_noAbre);
    await b.avanza(const Duration(milliseconds: 500));
    expect(find.textContaining('Se perdió la conexión. Reintentando…'),
        findsWidgets,
        reason: 'lo dice antes de la primera reapertura');
    final cuando = <int>[];
    int? grande;
    for (var seg = 1; seg <= 300; seg++) {
      final antes = _aperturas(b);
      await b.avanza(_s);
      if (_aperturas(b) > antes) {
        cuando.add(seg);
        b.motor.emiteError(_noAbre);
        await b.avanza(Duration.zero);
      }
      if (find.text('Intentar de nuevo').evaluate().isNotEmpty) grande ??= seg;
      expect(b.capas(), isNot(contains('error')), reason: 'a los $seg s');
    }
    // El aviso grande, con su botón, desde el medio minuto; antes, no.
    expect(grande, inInclusiveRange(29, 31));
    expect(b.foco(), 'Intentar de nuevo');
    expect(cuando.take(6), [2, 6, 14, 29, 59, 89]);
    expect(cuando.length, 5 + (300 - 59) ~/ 30);
    expect(find.textContaining('Se perdió la conexión. Reintentando…'),
        findsWidgets);
    // Todas en el mismo punto: ni al principio ni al final.
    expect(
        b.motor.ordenes.where((o) => o.startsWith('open')).toSet(),
        {'open pelicula.mkv @${en.inSeconds}s'});
    // Vuelve: sigue, sin aviso, y el próximo corte empieza de 2 s.
    b.motor.cargaSolo = true;
    await b.avanza(_s * 31);
    b.motor.emitePosicion(b.motor.state.position + _s);
    await b.avanza(_s);
    expect(find.textContaining('Se perdió'), findsNothing);
    expect(find.text('Intentar de nuevo'), findsNothing);
    expect(b.motor.state.position, en + _s);
    for (var i = 0; i < 35; i++) {
      b.motor.emitePosicion(b.motor.state.position + _s);
      await b.avanza(_s);
    }
    b.motor.ordenes.clear();
    b.motor.cargaSolo = false;
    b.motor.emiteError(_noAbre);
    await b.avanza(_s * 2 + const Duration(milliseconds: 100));
    expect(_aperturas(b), 1);
  });

  testReproductor('sin red a mitad de un episodio: nunca pasa al siguiente',
      (b) async {
    await serieReproduciendo(b);
    b.motor.estadoHttp = null;
    b.motor.ordenes.clear();
    b.motor.cargaSolo = false;
    b.motor.avanzaSolo(2); // mpv da el corte por un final
    b.motor.emiteError(_noAbre);
    for (var seg = 1; seg <= 120; seg++) {
      final antes = _aperturas(b);
      await b.avanza(_s);
      if (_aperturas(b) > antes) {
        // Como mpv: no abre, lo dice y pasa al siguiente de la lista.
        b.motor.emiteError(_noAbre);
        b.motor.avanzaSolo(2);
      }
      expect(PlayerState.currentContent!.id, episodios()[1].id);
      expect(b.capas(), isNot(contains('error')));
    }
    expect(b.motor.ordenes.where((o) => o.startsWith('open')).toSet(),
        {'open ep2.mkv [2/3] @600s'});
    expect(_aperturas(b), greaterThanOrEqualTo(6));
  });

  testReproductor('vuelve la red en plena espera larga: reabre en el acto',
      (b) async {
    await peliculaReproduciendo(b);
    _red(b, 'wifi'); // el primer aviso solo dice cómo está
    await b.avanza(const Duration(milliseconds: 100));
    b.motor.cargaSolo = false;
    b.motor.emiteBuffering(true);
    b.motor.emiteError(_noAbre);
    _red(b, 'none');
    for (var seg = 1; seg <= 61; seg++) {
      final antes = _aperturas(b);
      await b.avanza(_s);
      if (_aperturas(b) > antes) b.motor.emiteError(_noAbre);
    }
    // Ahora quedan ~28 s para la siguiente.
    b.motor.ordenes.clear();
    b.motor.cargaSolo = true;
    _red(b, 'wifi');
    await b.avanza(_s);
    expect(_aperturas(b), 1, reason: 'sin esperar al reintento');
    await b.avanza(_s * 40);
    expect(_aperturas(b), 1, reason: 'y el que esperaba ya no hace falta');
    expect(b.capas(), isNot(contains('error')));
  });

  for (final estado in [401, 403, 404, 410]) {
    testReproductor('a mitad pasa a contestar $estado: lo confirma y para',
        (b) async {
      await peliculaReproduciendo(b);
      final preguntas = _cuentaPreguntas(b);
      b.motor.estadoHttp = estado;
      b.motor.ordenes.clear();
      await _falla(b, 120);
      expect(_aperturas(b), 1);
      expect(preguntas, hasLength(1));
      expect(b.capas(), ['error']);
      expect(b.foco(), 'Intentar de nuevo');
    });
  }

  testReproductor(
      'tras una caída larga el servidor ya no lo tiene: deja de insistir',
      (b) async {
    await peliculaReproduciendo(b);
    final preguntas = _cuentaPreguntas(b);
    b.motor.estadoHttp = 503;
    b.motor.ordenes.clear();
    await _falla(b, 100);
    expect(b.capas(), isNot(contains('error')));
    final antes = _aperturas(b);
    b.motor.estadoHttp = 404;
    await _falla(b, 100);
    expect(b.capas(), ['error']);
    expect(_aperturas(b) - antes, lessThanOrEqualTo(2));
    expect(preguntas.length, greaterThan(1));
  });

  testReproductor(
      '«Intentar de nuevo» en el aviso grande: reabre ya, en su punto',
      (b) async {
    await peliculaReproduciendo(b);
    final en = b.motor.state.position;
    b.motor.estadoHttp = 503;
    await _falla(b, 40);
    expect(b.foco(), 'Intentar de nuevo');
    b.motor.ordenes.clear();
    b.motor.cargaSolo = true;
    await b.pulsa(Tecla.ok);
    await b.avanza(_s);
    expect(b.motor.ordenes.where((o) => o.startsWith('open')),
        ['open pelicula.mkv @${en.inSeconds}s']);
    b.motor.emitePosicion(en + _s);
    await b.avanza(_s);
    expect(find.text('Intentar de nuevo'), findsNothing);
    expect(b.capas(), isNot(contains('error')));
    await b.avanza(_s * 60);
    expect(_aperturas(b), 1, reason: 'no queda ningún reintento vivo');
  });

  for (final seg in [10, 40]) {
    testReproductor('ATRÁS a los $seg s de recuperación: sale y ni una '
        'petición más', (b) async {
      await peliculaReproduciendo(b);
      b.motor.estadoHttp = 503;
      await _falla(b, seg);
      expect(b.capas(), isNot(contains('error')));
      final preguntas = _cuentaPreguntas(b);
      b.motor.ordenes.clear();
      await b.pulsa(Tecla.atras);
      await b.avanza(_s * 90);
      expect(b.fuera, isTrue);
      expect(_aperturas(b), 0);
      expect(preguntas, isEmpty);
    });
  }

  group('imagen parada sin que el motor diga nada', () {
    void sinRed(PlayerBench b, {String guardado = '0.000000'}) {
      b.motor.propiedades['stream-pos'] = '123456';
      b.motor.propiedades['demuxer-cache-duration'] = guardado;
    }

    testReproductor('a los 5 s lo dice; a los 15 reabre en su punto',
        (b) async {
      await peliculaReproduciendo(b);
      final en = b.motor.state.position;
      sinRed(b);
      b.motor.ordenes.clear();
      await b.avanza(_s * 4);
      expect(find.textContaining('Se perdió'), findsNothing);
      await b.avanza(_s * 3);
      expect(find.textContaining('Se perdió la conexión. Reintentando…'),
          findsWidgets);
      expect(_aperturas(b), 0, reason: 'aún insiste el motor');
      b.motor.cargaSolo = false;
      await b.avanza(_s * 12);
      expect(b.motor.ordenes.where((o) => o.startsWith('open')),
          ['open pelicula.mkv @${en.inSeconds}s']);
      expect(find.textContaining('Se perdió la conexión. Reintentando…'),
          findsWidgets);
      expect(b.capas(), isNot(contains('error')));
      // Y sigue con las esperas de siempre.
      b.motor.emiteError(_noAbre);
      await b.avanza(_s * 5);
      expect(_aperturas(b), 2);
    });

    testReproductor('vuelve a avanzar antes: ni aviso ni reapertura',
        (b) async {
      await peliculaReproduciendo(b);
      sinRed(b);
      b.motor.ordenes.clear();
      await b.avanza(_s * 7);
      expect(find.textContaining('Se perdió'), findsWidgets);
      b.motor.emitePosicion(b.motor.state.position + _s);
      await b.avanza(_s * 2);
      expect(find.textContaining('Se perdió'), findsNothing);
      for (var i = 0; i < 30; i++) {
        b.motor.emitePosicion(b.motor.state.position + _s);
        await b.avanza(_s);
      }
      expect(_aperturas(b), 0);
    });

    testReproductor('con colchón, llegando datos o en pausa no es un corte',
        (b) async {
      await peliculaReproduciendo(b);
      b.motor.ordenes.clear();
      // Con algo guardado por delante lo que falla no es la red.
      sinRed(b, guardado: '12.5');
      await b.avanza(_s * 30);
      expect(find.textContaining('Se perdió'), findsNothing);
      // Lento, pero entra.
      sinRed(b);
      for (var i = 0; i < 30; i++) {
        b.motor.propiedades['stream-pos'] = '${200000 + i}';
        await b.avanza(_s);
      }
      expect(find.textContaining('Se perdió'), findsNothing);
      // En pausa.
      sinRed(b);
      b.motor.emitePlaying(false);
      await b.avanza(_s * 30);
      expect(find.textContaining('Se perdió'), findsNothing);
      expect(_aperturas(b), 0);
      // «Cargando»: lo lleva el motor, y aquí no se reabre.
      b.motor.emitePlaying(true);
      b.motor.emiteBuffering(true);
      await b.avanza(_s * 30);
      expect(_aperturas(b), 0);
    });

    testReproductor('el directo no entra aquí', (b) async {
      await directoReproduciendo(b);
      sinRed(b);
      b.motor.ordenes.clear();
      await b.avanza(_s * 8);
      expect(find.textContaining('Se perdió'), findsNothing);
    });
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
