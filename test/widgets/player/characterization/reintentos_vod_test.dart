// Cine y series: un fallo pasajero se reintenta solo, sin perder el punto; uno
// definitivo, no.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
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
    // Otra vez en el mismo sitio, nada más volver, y otra: tampoco pasa, y se
    // reabre (una red que va y viene corta así).
    for (final espera in [5, 9]) {
      b.motor.ordenes.clear();
      b.motor.avanzaSolo(2);
      await b.avanza(_s * espera);
      expect(b.motor.ordenes, ['stop', 'open ep2.mkv [2/3] @600s']);
      expect(PlayerState.currentContent!.id, episodios()[1].id);
      expect(b.capas(), isNot(contains('error')));
    }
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
    // «No deja» puede ser la conexión recién cortada, que aún cuenta: dos
    // veces. «No existe» no es cosa de conexiones: a la primera.
    final veces = estado == 401 || estado == 403 ? 2 : 1;
    testReproductor(
        'a mitad pasa a contestar $estado: lo confirma '
        '${veces == 2 ? 'dos veces' : 'una vez'} y para', (b) async {
      await peliculaReproduciendo(b);
      final preguntas = _cuentaPreguntas(b);
      b.motor.estadoHttp = estado;
      b.motor.ordenes.clear();
      await _falla(b, 120);
      expect(_aperturas(b), veces);
      expect(preguntas, hasLength(veces));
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
    expect(_aperturas(b) - antes, lessThanOrEqualTo(4));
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
      // «Cargando» puede ser una red lenta: más margen antes de reabrir.
      b.motor.emitePlaying(true);
      b.motor.emiteBuffering(true);
      await b.avanza(_s * 25);
      expect(_aperturas(b), 0);
      b.motor.cargaSolo = false;
      await b.avanza(_s * 12);
      expect(_aperturas(b), 1);
    });

    testReproductor('el directo no entra aquí', (b) async {
      await directoReproduciendo(b);
      sinRed(b);
      b.motor.ordenes.clear();
      await b.avanza(_s * 8);
      expect(find.textContaining('Se perdió'), findsNothing);
    });
  });

  group('ritmo contra el proveedor', () {
    testReproductor(
        'caída de media hora: pasados 6 min, menos de una petición por '
        'minuto', (b) async {
      await peliculaReproduciendo(b);
      final preguntas = _cuentaPreguntas(b);
      b.motor.estadoHttp = 503;
      b.motor.ordenes.clear();
      b.motor.cargaSolo = false;
      b.motor.emiteError(_noAbre);
      // Peticiones (aperturas y preguntas) por minuto.
      final porMinuto = <int>[];
      for (var min = 0; min < 30; min++) {
        final antes = _aperturas(b) + preguntas.length;
        for (var seg = 0; seg < 60; seg++) {
          final a = _aperturas(b);
          await b.avanza(_s);
          if (_aperturas(b) > a) b.motor.emiteError(_noAbre);
        }
        porMinuto.add(_aperturas(b) + preguntas.length - antes);
      }
      expect(b.capas(), isNot(contains('error')));
      expect(porMinuto.first, lessThanOrEqualTo(7), reason: '$porMinuto');
      expect(porMinuto.skip(1).take(5).every((n) => n <= 3), isTrue,
          reason: '$porMinuto');
      // Ya cada 2 min: una apertura, y de cada tres, además una pregunta.
      final lento = porMinuto.skip(6).toList();
      for (var i = 0; i + 6 <= lento.length; i += 6) {
        expect(lento.skip(i).take(6).fold(0, (a, b) => a + b),
            lessThanOrEqualTo(4),
            reason: '$porMinuto');
      }
      expect(lento.every((n) => n <= 2), isTrue, reason: '$porMinuto');
      final total = porMinuto.fold(0, (a, b) => a + b);
      expect(total, lessThanOrEqualTo(40), reason: '$porMinuto');
      // Las preguntas van en el mismo presupuesto: una por cada tres fallos.
      expect(preguntas.length, lessThanOrEqualTo(_aperturas(b) ~/ 3 + 1));
      expect(preguntas, isNotEmpty);
    });

    testReproductor('el servidor ya contesta bien: reabre sin agotar la espera',
        (b) async {
      await peliculaReproduciendo(b);
      b.motor.estadoHttp = 503;
      await _falla(b, 200); // ya va cada 30 s
      final preguntas = _cuentaPreguntas(b);
      b.motor.estadoHttp = 206;
      // Hasta la próxima pregunta (una de cada tres aperturas): de esa
      // apertura fallida a la siguiente no pasan los 30 s.
      b.motor.cargaSolo = true; // la que venga ya abre
      var fallo = -1, reabre = -1;
      for (var seg = 0; seg < 150 && reabre < 0; seg++) {
        final a = _aperturas(b);
        await b.avanza(_s);
        if (_aperturas(b) == a) continue;
        if (fallo >= 0 || preguntas.isNotEmpty) {
          reabre = seg;
        } else {
          // Sin preguntar aún, esta sigue fallando.
        }
        if (preguntas.isEmpty) {
          fallo = seg;
          b.motor.cargaSolo = false;
          b.motor.emiteError(_noAbre);
          await b.avanza(const Duration(milliseconds: 400)); // y pregunta
          b.motor.cargaSolo = true;
          if (preguntas.isEmpty) fallo = -1;
          if (_aperturas(b) > a + 1) reabre = seg;
        }
      }
      expect(preguntas, hasLength(1));
      expect(reabre, greaterThanOrEqualTo(0));
      expect(reabre - fallo, lessThanOrEqualTo(2), reason: 'no espera los 30 s');
      expect(b.capas(), isNot(contains('error')));
    });
  });

  group('teléfono en segundo plano', () {
    Future<void> estado(PlayerBench b, AppLifecycleState s) async {
      b.t.binding.handleAppLifecycleStateChanged(s);
      await b.asienta();
    }

    testReproductor('no reintenta; al volver reabre en su punto', (b) async {
      addTearDown(() => b.t.binding
          .handleAppLifecycleStateChanged(AppLifecycleState.resumed));
      await peliculaReproduciendo(b);
      final en = b.motor.state.position;
      final preguntas = _cuentaPreguntas(b);
      b.motor.estadoHttp = 503;
      await _falla(b, 10);
      expect(b.capas(), isNot(contains('error')));
      b.motor.ordenes.clear();
      preguntas.clear();
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        await estado(b, s);
      }
      await _falla(b, 600);
      expect(_aperturas(b), 0, reason: 'nadie mira');
      expect(preguntas, isEmpty);
      b.motor.cargaSolo = true;
      await estado(b, AppLifecycleState.hidden);
      await estado(b, AppLifecycleState.inactive);
      expect(_aperturas(b), 0);
      await estado(b, AppLifecycleState.resumed);
      await b.avanza(_s);
      expect(b.motor.ordenes.where((o) => o.startsWith('open')),
          ['open pelicula.mkv @${en.inSeconds}s']);
      expect(b.capas(), isNot(contains('error')));
    }, tv: false);

    testReproductor('la imagen parada tampoco se reabre por detrás',
        (b) async {
      addTearDown(() => b.t.binding
          .handleAppLifecycleStateChanged(AppLifecycleState.resumed));
      await peliculaReproduciendo(b);
      b.motor.propiedades['stream-pos'] = '123456';
      b.motor.propiedades['demuxer-cache-duration'] = '0.000000';
      b.motor.ordenes.clear();
      await estado(b, AppLifecycleState.inactive);
      await estado(b, AppLifecycleState.hidden);
      await estado(b, AppLifecycleState.paused);
      await b.avanza(_s * 300);
      expect(_aperturas(b), 0);
      await estado(b, AppLifecycleState.resumed);
      await b.avanza(_s * 20);
      expect(_aperturas(b), 1);
    }, tv: false);

    testReproductor('solo dejar de estar delante (un diálogo) no lo para',
        (b) async {
      addTearDown(() => b.t.binding
          .handleAppLifecycleStateChanged(AppLifecycleState.resumed));
      await peliculaReproduciendo(b);
      b.motor.estadoHttp = 503;
      await _falla(b, 3);
      b.motor.ordenes.clear();
      await estado(b, AppLifecycleState.inactive);
      await _falla(b, 60);
      expect(_aperturas(b), greaterThanOrEqualTo(3));
    }, tv: false);
  });

  group('corte cerca del final', () {
    const casi = Duration(minutes: 58); // de 60: en el último 5 %

    testReproductor(
        'episodio: no pasa al siguiente; se reabre ahí y sigue', (b) async {
      await serieReproduciendo(b);
      b.motor.emitePosicion(casi);
      await b.avanza(_s);
      b.motor.ordenes.clear();
      b.motor.avanzaSolo(2); // mpv lo da por acabado
      await b.avanza(_s * 3);
      expect(b.motor.ordenes, ['stop', 'open ep2.mkv [2/3] @3480s']);
      expect(PlayerState.currentContent!.id, episodios()[1].id);
      expect(b.capas(), isNot(contains('error')));
      // Era un corte: sigue, y el final de verdad sí pasa.
      b.motor.emitePosicion(casi + _s * 30);
      await b.avanza(_s);
      b.motor.ordenes.clear();
      b.motor.terminaYSigue(2);
      await b.avanza(_s * 2);
      expect(b.motor.ordenes, isEmpty);
      expect(PlayerState.currentContent!.id, episodios()[2].id);
    });

    testReproductor(
        'episodio que de verdad acaba ahí: comprobado una vez y sin avisos, '
        'pasa', (b) async {
      await serieReproduciendo(b);
      b.motor.emitePosicion(casi);
      await b.avanza(_s);
      b.motor.ordenes.clear();
      b.motor.avanzaSolo(2);
      for (var i = 0; i < 6; i++) {
        await b.avanza(const Duration(milliseconds: 500));
        expect(find.textContaining('Se perdió'), findsNothing,
            reason: 'la comprobación es silenciosa');
      }
      expect(b.motor.ordenes, ['stop', 'open ep2.mkv [2/3] @3480s']);
      expect(find.textContaining('Reintentando'), findsNothing);
      b.motor.ordenes.clear();
      b.motor.avanzaSolo(2); // vuelve a acabar en el mismo punto
      await b.avanza(_s * 10);
      expect(b.motor.ordenes, isEmpty);
      expect(PlayerState.currentContent!.id, episodios()[2].id);
      expect(b.capas(), isNot(contains('error')));
    });

    testReproductor(
        'la comprobación abre y acaba sin dar ni una posición: a la segunda '
        'pasa, no se queda reabriendo', (b) async {
      await serieReproduciendo(b);
      b.motor.emitePosicion(casi);
      await b.avanza(_s);
      b.motor.cargaSolo = false; // abre, pero no da posición
      b.motor.ordenes.clear();
      b.motor.avanzaSolo(2);
      await b.avanza(_s * 3);
      expect(_aperturas(b), 1);
      b.motor.avanzaSolo(2);
      await b.avanza(_s * 5);
      expect(_aperturas(b), 2);
      expect(PlayerState.currentContent!.id, episodios()[1].id);
      b.motor.cargaSolo = true;
      b.motor.ordenes.clear();
      b.motor.avanzaSolo(2);
      await b.avanza(_s * 60);
      expect(PlayerState.currentContent!.id, episodios()[2].id);
      expect(_aperturas(b), 0);
      expect(b.capas(), isNot(contains('error')));
    });

    testReproductor(
        'corte de verdad cerca del final y el aviso de mpv llega después del '
        'salto, una y otra vez: nunca pasa al siguiente', (b) async {
      await serieReproduciendo(b);
      b.motor.emitePosicion(casi);
      await b.avanza(_s);
      b.motor.cargaSolo = false;
      b.motor.ordenes.clear();
      b.motor.avanzaSolo(2);
      for (var seg = 0; seg < 200; seg++) {
        final a = _aperturas(b);
        await b.avanza(_s);
        if (_aperturas(b) > a) {
          // No abre; mpv salta primero y lo dice después.
          b.motor.avanzaSolo(2);
          await b.avanza(const Duration(milliseconds: 50));
          b.motor.emiteError(_noAbre);
        }
        expect(PlayerState.currentContent!.id, episodios()[1].id,
            reason: 'a los $seg s');
      }
      expect(_aperturas(b), greaterThanOrEqualTo(5));
      expect(b.motor.ordenes.where((o) => o.startsWith('open')).toSet(),
          {'open ep2.mkv [2/3] @3480s'});
    });

    testReproductor('comprobando, la reapertura no abre: entonces sí lo dice',
        (b) async {
      await serieReproduciendo(b);
      b.motor.emitePosicion(casi);
      await b.avanza(_s);
      b.motor.cargaSolo = false;
      b.motor.avanzaSolo(2);
      await b.avanza(_s * 3);
      b.motor.emiteError(_noAbre);
      b.motor.avanzaSolo(2);
      await b.avanza(_s);
      expect(find.textContaining('Se perdió la conexión'), findsWidgets);
    });

    testReproductor('TV, película que acaba ahí: comprobada, sale sola',
        (b) async {
      await peliculaReproduciendo(b);
      Future<void> acaba() async {
        b.motor.emitePosicion(casi);
        await b.avanza(const Duration(milliseconds: 100));
        b.motor.emiteCompletado(true);
        b.motor.emitePlaying(false);
      }

      b.motor.ordenes.clear();
      await acaba();
      await b.avanza(_s * 2);
      expect(b.fuera, isFalse, reason: 'aún se está comprobando');
      expect(find.textContaining('Se perdió'), findsNothing);
      await b.avanza(_s * 4);
      expect(b.motor.ordenes.where((o) => o.startsWith('open')),
          ['open pelicula.mkv @3480s']);
      await acaba(); // vuelve a acabar en el mismo punto
      await b.avanza(_s * 3);
      expect(b.fuera, isTrue);
    });

    testReproductor('sin red: se queda en el episodio y reintenta', (b) async {
      await serieReproduciendo(b);
      b.motor.emitePosicion(casi);
      await b.avanza(_s);
      b.motor.ordenes.clear();
      b.motor.cargaSolo = false;
      b.motor.avanzaSolo(2);
      for (var seg = 0; seg < 90; seg++) {
        final a = _aperturas(b);
        await b.avanza(_s);
        if (_aperturas(b) > a) {
          b.motor.emiteError(_noAbre);
          b.motor.avanzaSolo(2);
        }
        expect(PlayerState.currentContent!.id, episodios()[1].id);
      }
      expect(b.motor.ordenes.where((o) => o.startsWith('open')).toSet(),
          {'open ep2.mkv [2/3] @3480s'});
      expect(_aperturas(b), greaterThanOrEqualTo(5));
    });

    testReproductor('película: se reabre ahí antes de darla por vista',
        (b) async {
      await peliculaReproduciendo(b);
      b.motor.emitePosicion(casi);
      await b.avanza(_s);
      b.motor.ordenes.clear();
      b.motor.emiteCompletado(true);
      b.motor.emitePlaying(false);
      await b.avanza(_s * 6);
      expect(b.motor.ordenes, ['open pelicula.mkv @3480s']);
      expect(b.capas(), isNot(contains('error')));
    });

    testReproductor('a menos de 5 s del final es el final', (b) async {
      await serieReproduciendo(b);
      b.motor.emitePosicion(const Duration(minutes: 59, seconds: 57));
      await b.avanza(_s);
      b.motor.ordenes.clear();
      b.motor.avanzaSolo(2);
      await b.avanza(_s * 2);
      expect(b.motor.ordenes, isEmpty);
      expect(PlayerState.currentContent!.id, episodios()[2].id);
    });
  });

  testReproductor(
      'elegir otro episodio durante la recuperación: empieza de cero, y si '
      'falla se reabre de cero', (b) async {
    await serieReproduciendo(b);
    b.motor.cargaSolo = false;
    for (var i = 0; i < 2; i++) {
      b.motor.emiteError(_noAbre);
      b.motor.avanzaSolo(2);
      await b.avanza(_s * 3);
    }
    b.motor.ordenes.clear();
    await b.emite('player_content_item_index_changed', 2);
    await b.avanza(_s);
    for (var i = 0; i < 3; i++) {
      b.motor.emiteError(_noAbre);
      await b.avanza(_s * 9);
    }
    final abiertas =
        b.motor.ordenes.where((o) => o.startsWith('open')).toList();
    expect(abiertas.length, greaterThanOrEqualTo(2));
    for (final o in abiertas) {
      expect(o, startsWith('open ep3.mkv [3/3]'));
      expect(o, isNot(contains('@600s')), reason: 'no el punto del anterior');
    }
    expect(PlayerState.currentContent!.id, episodios()[2].id);
  });

  testReproductor(
      'saltar dentro del título durante la recuperación: se reabre donde se '
      'pide', (b) async {
    await peliculaReproduciendo(b);
    final en = b.motor.state.position;
    b.motor.estadoHttp = 503;
    await _falla(b, 3); // cortado, ya reabierto una vez sin éxito
    // El motor conserva lo que dura; sin eso la capa de TV no deja saltar.
    b.motor.emiteDuracion(const Duration(hours: 1));
    await b.asienta();
    b.motor.ordenes.clear();
    await b.pulsa(Tecla.der);
    await b.avanza(_s * 2);
    final salto = b.motor.ordenes.where((o) => o.startsWith('seek')).toList();
    expect(salto, isNotEmpty, reason: '${b.motor.ordenes}');
    for (var seg = 0; seg < 20; seg++) {
      final a = _aperturas(b);
      await b.avanza(_s);
      if (_aperturas(b) > a) b.motor.emiteError(_noAbre);
    }
    final abiertas =
        b.motor.ordenes.where((o) => o.startsWith('open')).toList();
    expect(abiertas, isNotEmpty);
    final destino = salto.last.split(' ').last;
    for (final o in abiertas) {
      expect(o, 'open pelicula.mkv @$destino', reason: '$salto');
      expect(o, isNot('open pelicula.mkv @${en.inSeconds}s'));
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
