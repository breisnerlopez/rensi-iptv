// Recuperación: errores, reintentos, cortes de red y vigilantes que usan
// temporizadores (tiempo falso). Los que miden tiempo real están en
// `recuperacion_tiempo_real_test.dart`.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/widgets/player/controls/player_links.dart';

import '../../../helpers/player/player_bench.dart';
import 'estados.dart';

const _s = Duration(seconds: 1);

void main() {
  setUpAll(PlayerBench.prepara);

  // mpv lee `start` de la lista del motor al cargar cada archivo.
  testReproductor('zapeo rápido: ningún canal se abre con un salto', (b) async {
    await directoReproduciendo(b);
    for (var i = 0; i < 6; i++) {
      await b.pulsa(Tecla.canalMas);
      // Aviso rezagado del canal anterior, con el nuevo ya pedido. El guardado
      // va como mucho una vez por segundo REAL.
      await b.esperaReal(const Duration(milliseconds: 1050));
      b.motor.emitePosicion(_s * (100 + i));
      await b.asienta();
      expect(b.motor.state.playlist.medias.single.start, isNull);
      b.motor.emiteError('Cannot seek in this stream.');
      b.motor.emiteError("You can force it with '--force-seekable=yes'.");
      await b.asienta();
      expect(b.capas(), isNot(contains('error')));
    }
    expect(b.motor.ordenes.where((o) => o.contains('@')), isEmpty);
  });

  group('un trozo que no se descodifica', () {
    const audio = 'Error decoding audio.';

    /// El vídeo avanza [n] segundos.
    Future<void> avanza(PlayerBench b, int n) async {
      for (var i = 0; i < n; i++) {
        b.motor.emitePosicion(b.motor.state.position + _s);
        await b.avanza(_s);
      }
    }

    for (final (tipo, abre) in [
      ('directo', directoReproduciendo),
      ('película', peliculaReproduciendo),
    ]) {
      testReproductor('$tipo: si sigue avanzando, no pasa nada', (b) async {
        await abre(b);
        final antes = b.capas();
        b.motor.ordenes.clear();
        for (final e in [audio, 'Error decoding video.', audio]) {
          b.motor.emiteError(e);
          await avanza(b, 15);
        }
        expect(b.capas(), antes);
        expect(b.motor.ordenes, isEmpty);
      });
    }

    testReproductor('directo parado: reabre una vez, sin pantalla de error',
        (b) async {
      await directoReproduciendo(b);
      b.motor.ordenes.clear();
      for (var i = 0; i < 10; i++) {
        b.motor.emiteError(audio);
      }
      await b.avanza(_s * 8);
      expect(b.motor.ordenes, isEmpty, reason: 'aún puede seguir');
      await b.avanza(_s * 4);
      expect(b.motor.ordenes, ['open canal1.ts']);
      expect(b.capas(), isNot(contains('error')));
      await avanza(b, 30);
      expect(b.motor.ordenes, ['open canal1.ts'], reason: 'ya va');
    });

    testReproductor('película parada: reabre donde iba', (b) async {
      await peliculaReproduciendo(b);
      b.motor.ordenes.clear();
      b.motor.emiteError(audio);
      await b.avanza(_s * 12);
      expect(b.motor.ordenes, ['open pelicula.mkv @600s']);
      expect(b.capas(), isNot(contains('error')));
    });

    testReproductor('en pausa no se reabre', (b) async {
      await peliculaReproduciendo(b);
      b.motor.emiteError(audio);
      await b.motor.pause();
      b.motor.ordenes.clear();
      await b.avanza(_s * 40);
      expect(b.motor.ordenes, isEmpty);
    });

    testReproductor('si nunca arranca, 5 reaperturas y la pantalla de error',
        (b) async {
      await directoReproduciendo(b);
      b.motor.ordenes.clear();
      b.motor.emiteError(audio);
      await b.avanza(_s * 120);
      expect(b.motor.ordenes, List.filled(5, 'open canal1.ts'));
      expect(b.capas(), contains('error'));
      b.motor.ordenes.clear();
      b.motor.emiteError(audio);
      await b.avanza(_s * 15);
      expect(b.motor.ordenes, isEmpty, reason: 'ya no insiste');
    });

    testReproductor('si al reabrir el proveedor rechaza, el tope es el mismo',
        (b) async {
      await directoReproduciendo(b);
      b.motor.ordenes.clear();
      b.motor.emiteError(audio);
      b.motor.cargaSolo = false;
      await b.avanza(_s * 12);
      for (final e in [2, 4, 8, 16, 0]) {
        b.motor.emiteBuffering(false);
        b.motor.emiteError('Failed to open http://panel.invalid/canal1.ts.');
        b.motor.emiteError(audio); // no anula el reintento en espera
        await b.avanza(_s * e + const Duration(milliseconds: 100));
      }
      expect(b.motor.ordenes, List.filled(5, 'open canal1.ts'));
      expect(b.capas(), contains('error'));
    });
  });

  group('«Failed to open»', () {
    // Lo que se estaba viendo se reabre sin tope (el corte largo, en
    // `reintentos_vod_test.dart`); lo que no llega a abrir, cuatro veces.
    testReproductor(
        'a mitad: reintentos a 2, 4, 8 y 15 s en su punto; después, el aviso '
        'grande y sigue', (b) async {
      await peliculaReproduciendo(b);
      b.motor.cargaSolo = false;
      for (final espera in [2, 4, 8, 15]) {
        b.motor.ordenes.clear();
        b.motor.emiteError('Failed to open http://panel.invalid/pelicula.mkv.');
        await b.avanza(_s * espera - const Duration(milliseconds: 100));
        expect(b.motor.ordenes, isEmpty, reason: 'antes de $espera s');
        await b.avanza(const Duration(milliseconds: 200));
        // Reanuda en la última posición buena aunque el motor vuelva a 0.
        expect(b.motor.ordenes, ['open pelicula.mkv @600s']);
        expect(b.capas(), ['rebufer'], reason: 'única señal del reintento');
      }
      b.motor.ordenes.clear();
      b.motor.emiteError('Failed to open http://panel.invalid/pelicula.mkv.');
      await b.asienta();
      expect(b.capas(), isNot(contains('error')));
      expect(find.textContaining('Se perdió la conexión'), findsOneWidget);
      expect(b.foco(), 'Intentar de nuevo');
      expect(find.textContaining('Failed to open'), findsNothing);
      await b.avanza(_s * 30 + const Duration(milliseconds: 100));
      expect(b.motor.ordenes, ['open pelicula.mkv @600s']);
    });

    testReproductor('al abrir: 4 reintentos a 1, 2, 4 y 8 s; después, error',
        (b) async {
      await b.abre(pelicula());
      b.motor.cargaSolo = false;
      for (final espera in [1, 2, 4, 8]) {
        b.motor.ordenes.clear();
        b.motor.emiteError('Failed to open http://panel.invalid/pelicula.mkv.');
        await b.avanza(_s * espera - const Duration(milliseconds: 100));
        expect(b.motor.ordenes.where((o) => o.startsWith('open')), isEmpty,
            reason: 'antes de $espera s');
        await b.avanza(const Duration(milliseconds: 200));
        expect(b.motor.ordenes.where((o) => o.startsWith('open')),
            hasLength(1));
      }
      b.motor.emiteError('Failed to open http://panel.invalid/pelicula.mkv.');
      await b.asienta();
      expect(b.capas(), ['error']);
      expect(b.foco(), 'Intentar de nuevo');
      expect(find.textContaining('Failed to open'), findsNothing);
      expect(find.textContaining('El servidor no responde'), findsOneWidget);
    });

    testReproductor('error mientras se prepara: el botón nace enfocado',
        (b) async {
      await b.abre(pelicula());
      expect(b.capas(), contains('prebufer'));
      b.motor.cargaSolo = false;
      for (final espera in [1, 2, 4, 8, 16, 0]) {
        b.motor.emiteError('Failed to open http://panel.invalid/pelicula.mkv.');
        await b.avanza(_s * espera + const Duration(milliseconds: 100));
      }
      await b.asienta();
      expect(b.capas(), ['error']);
      expect(b.foco(), 'Intentar de nuevo');
      b.motor.ordenes.clear();
      await b.pulsa(Tecla.ok);
      expect(b.motor.ordenes, isNotEmpty, reason: 'OK reintenta');
    });

    // Reabrir pone la posición del motor a 0; ese 0 no es avance y no debe borrar
    // «Continuar viendo».
    testReproductor('un reintento fallido conserva la posición guardada',
        (b) async {
      final p = pelicula();
      await b.reproduce(p);
      await b.avanza(_s * 6);
      expect((await b.historial(p))?.watchDuration, const Duration(minutes: 10));
      b.motor.cargaSolo = false;
      // El guardado diferido se rearma como mucho una vez por segundo REAL.
      await b.esperaReal(const Duration(milliseconds: 1100));
      b.motor.emiteError('Failed to open http://panel.invalid/pelicula.mkv.');
      await b.avanza(_s * 7);
      expect((await b.historial(p))?.watchDuration, const Duration(minutes: 10));
    });

    testReproductor('directo: reabre sin posición', (b) async {
      await directoReproduciendo(b);
      b.motor.emiteError('Failed to open http://panel.invalid/canal1.ts.');
      await b.avanza(const Duration(milliseconds: 1100));
      expect(b.motor.ordenes.first, 'open canal1.ts');
    });

    testReproductor('serie: reabre la cola entera en el mismo episodio',
        (b) async {
      await serieReproduciendo(b);
      b.motor.emiteError('Failed to open http://panel.invalid/ep2.mkv.');
      await b.avanza(const Duration(milliseconds: 2100));
      expect(b.motor.ordenes, ['open ep2.mkv [2/3] @600s']);
    });
  });

  group('el proveedor rechaza y mpv salta solo al siguiente', () {
    Future<void> rechaza(PlayerBench b) async {
      b.motor.cargaSolo = false;
      for (final i in [2, 0]) {
        b.motor.emiteError('Failed to open http://panel.invalid/ep.mkv.');
        b.motor.avanzaSolo(i);
      }
      await b.asienta();
    }

    testReproductor(
        'para y reintenta el mismo donde iba, sin tope mientras no conteste',
        (b) async {
      await serieReproduciendo(b);
      for (final espera in [2, 4, 8, 15, 30, 30]) {
        b.motor.ordenes.clear();
        await rechaza(b);
        expect(b.motor.ordenes, ['stop']);
        expect(PlayerState.currentContent?.id, episodios()[1].id);
        expect(b.capas(), isNot(contains('error')));
        await b.avanza(_s * espera + const Duration(milliseconds: 100));
        expect(b.motor.ordenes, ['stop', 'open ep2.mkv [2/3] @600s']);
      }
    });

    testReproductor(
        'si de verdad rechaza (403), lo confirma dos veces y acaba en error',
        (b) async {
      await serieReproduciendo(b);
      b.motor.estadoHttp = 403;
      b.motor.ordenes.clear();
      await rechaza(b);
      await b.avanza(_s * 2 + const Duration(milliseconds: 100));
      expect(b.motor.ordenes, ['stop', 'open ep2.mkv [2/3] @600s']);
      expect(b.capas(), isNot(contains('error')));
      // Un 403 suelto puede ser la conexión recién cortada, que aún cuenta.
      await rechaza(b);
      await b.avanza(_s * 4 + const Duration(milliseconds: 100));
      expect(b.capas(), isNot(contains('error')));
      await rechaza(b);
      await b.avanza(_s);
      expect(b.capas(), ['error']);
      expect(PlayerState.currentContent?.id, episodios()[1].id);
      b.motor.ordenes.clear();
      await b.avanza(_s * 90);
      expect(b.motor.ordenes.where((o) => o.startsWith('open')), isEmpty);
    });

    testReproductor('también si el salto llega antes que el aviso', (b) async {
      await serieReproduciendo(b);
      b.motor.cargaSolo = false;
      b.motor.terminaYSigue(2); // el 2 terminó; el 3 no se abre
      await b.asienta();
      b.motor.ordenes.clear();
      b.motor.avanzaSolo(0);
      b.motor.emiteError('Failed to open http://panel.invalid/ep3.mkv.');
      await b.asienta();
      expect(b.motor.ordenes, ['stop']);
      expect(PlayerState.currentContent?.id, episodios()[2].id);
      await b.avanza(const Duration(milliseconds: 1100));
      expect(b.motor.ordenes.last, startsWith('open ep3.mkv [3/3]'));
    });

    // `stop` puede tardar más que el primer reintento: al acabar vacía la lista,
    // y eso no es otro salto.
    testReproductor('si parar tarda, se reabre después y no queda mudo',
        (b) async {
      await serieReproduciendo(b);
      final parada = b.motor.paradaColgada = Completer<void>();
      b.motor.ordenes.clear();
      await rechaza(b);
      await b.avanza(_s * 3); // el reintento era a 2 s
      expect(b.motor.ordenes, ['stop']);
      b.motor.paradaColgada = null;
      parada.complete();
      await b.avanza(_s);
      expect(b.motor.ordenes, ['stop', 'open ep2.mkv [2/3] @600s']);
      expect(PlayerState.currentContent?.id, episodios()[1].id);
      // Y el siguiente rechazo sigue contando hasta el error.
      b.motor.estadoHttp = 403;
      for (final espera in [2, 4, 8, 16, 0]) {
        await rechaza(b);
        await b.avanza(_s * espera + const Duration(milliseconds: 300));
      }
      expect(b.capas(), ['error']);
    });

    testReproductor('si parar no acaba nunca, da error y se puede reintentar',
        (b) async {
      await serieReproduciendo(b);
      final parada = b.motor.paradaColgada = Completer<void>();
      b.motor.ordenes.clear();
      await rechaza(b);
      await b.avanza(_s * 12);
      expect(b.capas(), ['error']);
      expect(b.foco(), 'Intentar de nuevo');
      expect(b.motor.ordenes, ['stop']);
      b.motor
        ..paradaColgada = null
        ..cargaSolo = true;
      parada.complete();
      await b.asienta();
      await b.pulsa(Tecla.ok);
      await b.avanza(_s);
      expect(b.motor.ordenes.last, 'open ep2.mkv [2/3] @600s');
      expect(b.motor.state.playing, isTrue);
      expect(b.capas(), isEmpty);
    });

    testReproductor(
        'una reapertura que no vuelve: lo dice en grande y sigue intentándolo',
        (b) async {
      await serieReproduciendo(b);
      final abierta = b.motor.aperturaColgada = Completer<void>();
      await rechaza(b);
      b.motor.ordenes.clear();
      await b.avanza(_s * 180);
      expect(b.capas(), isNot(contains('error')));
      expect(b.foco(), 'Intentar de nuevo');
      expect(b.motor.ordenes.where((o) => o.startsWith('open')).length,
          greaterThanOrEqualTo(4));
      expect(PlayerState.currentContent?.id, episodios()[1].id);
      b.motor.aperturaColgada = null;
      abierta.complete();
      await b.asienta();
    });

    testReproductor('dos «siguiente» seguidos de la notificación valen', (
      b,
    ) async {
      final e = episodios();
      await b.reproduce(e[0], cola: e);
      b.motor.cargaSolo = false;
      for (final i in [1, 2]) {
        EventBus().emit('player_jump_requested', null);
        await b.asienta();
        b.motor.avanzaSolo(i);
        await b.asienta();
      }
      expect(b.motor.ordenes, isNot(contains('stop')));
      expect(PlayerState.currentContent?.id, e[2].id);
    });

    testReproductor('mientras espera se puede elegir otro episodio', (b) async {
      await serieReproduciendo(b);
      await rechaza(b);
      b.motor
        ..ordenes.clear()
        ..cargaSolo = true;
      await b.emite('player_content_item_index_changed', 2);
      expect(b.motor.ordenes, ['open ep3.mkv [3/3]']);
      expect(PlayerState.currentContent?.id, episodios()[2].id);
      await b.avanza(_s * 40);
      expect(b.motor.ordenes, hasLength(1), reason: 'sin reintentos viejos');
    });

    testReproductor('un fallo del que se recuperó no frena el avance normal',
        (b) async {
      await serieReproduciendo(b);
      b.motor.emiteError('Failed to open http://panel.invalid/ep2.mkv.');
      await b.avanza(_s * 2);
      b.motor.emitePosicion(const Duration(minutes: 59, seconds: 59));
      await b.asienta();
      b.motor.avanzaSolo(2);
      await b.asienta();
      expect(b.motor.ordenes, isNot(contains('stop')));
      expect(PlayerState.currentContent?.id, episodios()[2].id);
    });
  });

  group('ceder la conexión antes de abrir', () {
    tearDown(() => PlayerLinks.beforeOpen = null);

    testReproductor('se espera, y un fallo no impide ver el vídeo', (b) async {
      final pedidas = <String>[];
      final libre = Completer<void>();
      PlayerLinks.beforeOpen = (url) {
        pedidas.add(url);
        return libre.future;
      };
      await b.abre(pelicula(), esperaCarga: false);
      expect(pedidas, [pelicula().url]);
      expect(b.motor.ordenes, isEmpty);
      libre.completeError(StateError('cola rota'));
      await b.asienta();
      expect(b.motor.ordenes.first, startsWith('open pelicula.mkv'));
    });

    testReproductor('si no contesta, a los 5 s abre igual', (b) async {
      PlayerLinks.beforeOpen = (_) => Completer<void>().future;
      await b.abre(pelicula(), esperaCarga: false);
      await b.avanza(_s * 5);
      expect(b.motor.ordenes.first, startsWith('open pelicula.mkv'));
    });
  });

  group('otros errores', () {
    testReproductor('«cannot seek» en directo se ignora', (b) async {
      await directoReproduciendo(b);
      b.motor.emiteError('Cannot seek in this stream.');
      await b.avanza(_s * 2);
      expect(b.motor.ordenes, isEmpty);
      expect(b.capas(), isEmpty);
    });

    testReproductor('en una película, a la pantalla de error', (b) async {
      await peliculaReproduciendo(b);
      b.motor.emiteError('Cannot seek in this stream.');
      await b.asienta();
      expect(b.capas(), ['error']);
      expect(find.textContaining('Cannot seek'), findsNothing,
          reason: 'la frase de mpv es para el registro');
      expect(find.textContaining('en un formato que'), findsOneWidget);
    });

    testReproductor('sin red, la pantalla de error lo dice', (b) async {
      await peliculaReproduciendo(b);
      const canal = MethodChannel('dev.fluttercommunity.plus/connectivity');
      final mensajero =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      mensajero.setMockMethodCallHandler(canal, (_) async => ['none']);
      addTearDown(() => mensajero.setMockMethodCallHandler(canal, null));
      b.motor.emiteError('Cannot seek in this stream.');
      await b.asienta();
      expect(b.capas(), ['error']);
      expect(find.text(lookupAppLocalizations(const Locale('es')).dat_offline),
          findsOneWidget);
    });

    testReproductor('el detalle no enseña credenciales', (b) async {
      b.usaXtream();
      final p = ContentItem('7', 'Película', '', ContentType.series,
          containerExtension: 'mkv');
      await b.reproduce(p);
      b.motor.emiteError('Fallo en ${p.url}');
      await b.asienta();
      expect(b.capas(), ['error']);
      expect(find.textContaining('clave'), findsNothing);
      expect(find.textContaining('en un formato que'), findsOneWidget);
    });

    testReproductor('«Intentar de nuevo» reabre y devuelve el foco al mando',
        (b) async {
      await conError(b);
      await b.pulsa(Tecla.ok);
      expect(b.motor.ordenes, ['open pelicula.mkv @600s']);
      expect(b.capas(), isEmpty);
      expect(b.foco(), 'mando');
    });
  });

  group('extensión caducada (película Xtream)', () {
    testReproductor('prueba mp4 y avi, y a la tercera muestra el error',
        (b) async {
      b.usaXtream();
      final p = ContentItem('7', 'Película', '', ContentType.vod,
          containerExtension: 'mkv');
      await b.reproduce(p);
      const fallo = 'Failed to recognize file format.';
      b.motor.cargaSolo = false;
      // El segundo intento empieza en 0: la URL nueva cuenta como un cambio de
      // episodio y borra la posición buena.
      for (final o in ['mp4 @600s', 'avi']) {
        b.motor.emiteError(fallo);
        await b.asienta();
        expect(b.motor.ordenes, ['open 7.$o']);
        b.motor.ordenes.clear();
      }
      b.motor.emiteError(fallo);
      await b.asienta();
      expect(b.motor.ordenes, isEmpty);
      expect(b.capas(), ['error']);
    });

    testReproductor('en una lista M3U no se intenta', (b) async {
      await peliculaReproduciendo(b);
      b.motor.emiteError('Failed to recognize file format.');
      await b.asienta();
      expect(b.motor.ordenes, isEmpty);
      expect(b.capas(), ['error']);
    });
  });

  group('directo atascado', () {
    testReproductor('15 s de búfer seguidos: reabre', (b) async {
      await directoReproduciendo(b);
      b.motor.emiteBuffering(true);
      await b.avanza(const Duration(milliseconds: 14900));
      expect(b.motor.ordenes, isEmpty);
      await b.avanza(const Duration(milliseconds: 200));
      expect(b.motor.ordenes.first, 'open canal1.ts');
    });

    testReproductor('si se recupera antes, no', (b) async {
      await directoReproduciendo(b);
      b.motor.emiteBuffering(true);
      await b.avanza(_s * 10);
      b.motor.emiteBuffering(false);
      await b.avanza(_s * 10);
      expect(b.motor.ordenes, isEmpty);
    });

    testReproductor('una película en búfer no se reabre sola', (b) async {
      await peliculaReproduciendo(b);
      await pausaYVuelve(b);
      b.motor.emiteBuffering(true);
      await b.avanza(_s * 40);
      expect(b.motor.ordenes, isEmpty);
      expect(b.capas(), ['rebufer']);
    });

    testReproductor('fin inesperado del directo: reabre', (b) async {
      await directoReproduciendo(b);
      b.motor.emiteCompletado(true);
      await b.avanza(_s);
      expect(b.motor.ordenes, ['open canal1.ts']);
    });
  });

  // El aviso «atascado» exige que el contenido no haya llegado a reproducir.
  // En la primera apertura el pre-búfer siempre ordena `play`, así que en la
  // práctica solo se llega tras cambiar de episodio.
  group('episodio que no arranca', () {
    Future<void> atascado(PlayerBench b) async {
      final e = episodios();
      await b.reproduce(e[0], cola: e);
      b.motor.terminaYSigue(1);
      b.motor.emitePlaying(false);
      b.motor.emiteBuffering(true);
      await b.avanza(const Duration(milliseconds: 11800));
      expect(b.capas(), isNot(contains('tarda')));
      await b.avanza(const Duration(milliseconds: 400));
      expect(b.capas(), contains('tarda'));
    }

    testReproductor('a los 12 s ofrece Reintentar, con el foco',
        (b) async {
      await atascado(b);
      expect(b.foco(), 'Reintentar');
    });

    testReproductor('OK reintenta el episodio nuevo desde 0', (b) async {
      await atascado(b);
      await b.pulsa(Tecla.ok);
      expect(b.motor.ordenes, ['open ep2.mkv [2/3]']);
      expect(b.capas(), isEmpty);
      expect(b.foco(), 'mando');
    });
  });

  group('red', () {
    testReproductor('corte y vuelta con el vídeo parado: avisa y reabre',
        (b) async {
      await peliculaReproduciendo(b);
      await b.cambiaRed('wifi'); // la primera lectura solo fija el estado
      await b.cambiaRed('none');
      expect(find.text('No Connection'), findsOneWidget);
      b.motor.emiteBuffering(true);
      await b.asienta();
      await b.cambiaRed('wifi');
      await b.avanza(_s);
      expect(find.text('Online'), findsOneWidget);
      expect(b.motor.ordenes, ['open pelicula.mkv @600s']);
    });

    testReproductor('corte breve que no paró el vídeo: no reabre', (b) async {
      await peliculaReproduciendo(b);
      await b.cambiaRed('wifi');
      await b.cambiaRed('none');
      await b.cambiaRed('wifi');
      await b.asienta();
      expect(b.motor.ordenes, isEmpty);
    });
  });
}
