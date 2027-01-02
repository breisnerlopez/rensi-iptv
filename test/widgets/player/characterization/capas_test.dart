// Capas del reproductor en TV: cuándo aparecen, cuánto duran, quién tiene el
// foco y cómo se cierran.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState;
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/repositories/favorites_repository.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/pip_service.dart';

import '../../../helpers/player/player_bench.dart';
import 'estados.dart';

const _s = Duration(seconds: 1);

void main() {
  setUpAll(PlayerBench.prepara);

  group('transporte', () {
    testReproductor('título, posición y lo que queda, durante 4 s', (b) async {
      await peliculaConTransporte(b);
      for (final s in ['Película', '10:00', '−50:00']) {
        expect(find.text(s), findsOneWidget);
      }
      await b.avanza(const Duration(milliseconds: 3700));
      expect(b.capas(), ['transporte(play)']);
      await b.avanza(const Duration(milliseconds: 400));
      expect(b.capas(), isEmpty);
    });

    testReproductor('directo: banner con el nombre del canal, 4 s', (b) async {
      await directoConBanner(b);
      expect(find.text('Canal 1'), findsOneWidget);
      await b.avanza(const Duration(milliseconds: 4100));
      expect(b.capas(), isEmpty);
    });

    testReproductor('reanudar lo deja 4 s', (b) async {
      await peliculaPausada(b);
      await b.pulsa(Tecla.playPausa);
      expect(b.capas(), ['transporte(play)']);
      await b.avanza(const Duration(milliseconds: 3700));
      expect(b.capas(), ['transporte(play)']);
      await b.avanza(const Duration(milliseconds: 400));
      expect(b.capas(), isEmpty);
    });

    testReproductor('un salto enseña el destino y, ya hecho, se va a los 4 s',
        (b) async {
      await peliculaReproduciendo(b);
      await b.pulsa(Tecla.der);
      expect(find.text('10:10'), findsWidgets, reason: 'posición proyectada');
      await b.avanza(const Duration(milliseconds: 4400));
      expect(b.capas(), ['transporte(bar)']);
      await b.avanza(const Duration(milliseconds: 400));
      expect(b.capas(), isEmpty);
    });
  });

  group('en pausa', () {
    testReproductor('película: transporte y, a los 8 s, título y tiempos',
        (b) async {
      await peliculaPausada(b);
      await b.avanza(_s * 9);
      expect(b.capas(), ['panel-pausa', 'sinopsis']);
      expect(find.text('Película'), findsOneWidget);
      expect(find.text('10:00'), findsOneWidget);
      expect(find.text('1:00:00'), findsOneWidget);
      expect(find.text('Siguiente episodio'), findsNothing);
      await b.avanza(_s * 30);
      expect(b.capas(), ['panel-pausa', 'sinopsis'], reason: 'no caduca');
    });

    testReproductor('serie: el botón «Siguiente» se alcanza salvo en el último',
        (b) async {
      await seriePausadaEnSiguiente(b);
    });

    testReproductor('último episodio: el foco no entra en «Siguiente»',
        (b) async {
      final e = episodios();
      await b.reproduce(e.last, cola: e);
      await b.pulsa(Tecla.ok);
      for (var i = 0; i < 2; i++) {
        await b.pulsa(Tecla.der);
      }
      expect(b.capas(), ['transporte(restart)']);
      expect(b.foco(), 'mando');
    });

    testReproductor('cerrar un selector vuelve a las opciones, y de ahí al vídeo '
        'con su marca de pausa', (b) async {
      await peliculaPausada(b);
      await b.pulsa(Tecla.menu);
      await b.pulsa(Tecla.ok);
      expect(b.capas(), ['selector audio(audio_delay)']);
      await b.pulsa(Tecla.atras);
      expect(b.capas(), ['opciones(audio)']);
      await b.pulsa(Tecla.atras);
      expect(b.capas(), isEmpty);
      expect(find.byKey(const ValueKey('player_paused_mark')), findsOneWidget);
      expect(b.motor.state.playing, isFalse);
      expect(b.foco(), 'mando');
    });

    testReproductor('la lista de episodios se cierra al vídeo, con la marca',
        (b) async {
      await seriePausada(b);
      await b.emite('toggle_channel_list', true);
      expect(b.capas(), ['selector episodes(item_1)']);
      await b.pulsa(Tecla.atras);
      expect(b.capas(), isEmpty);
      expect(find.byKey(const ValueKey('player_paused_mark')), findsOneWidget);
    });

    testReproductor('reanudar deja que se vaya, con el foco siempre en el mando',
        (b) async {
      await seriePausadaEnSiguiente(b);
      b.motor.emitePlaying(true);
      await b.avanza(_s * 9);
      expect(b.capas(), isEmpty);
      expect(b.foco(), 'mando');
    });

    testReproductor('una película terminada no enseña pausa: vuelve a su ficha',
        (b) async {
      await peliculaReproduciendo(b);
      b.motor.emitePosicion(const Duration(hours: 1));
      b.motor.emiteCompletado(true);
      b.motor.emitePlaying(false);
      await b.asienta();
      expect(b.capas(), isEmpty);
      await b.avanza(_s * 2);
      expect(b.fuera, isTrue);
    });

    testReproductor('no sale con la parada transitoria de un salto (1,2 s)',
        (b) async {
      await peliculaReproduciendo(b);
      await b.emite('cast_seek', 60000);
      b.motor.emitePlaying(false);
      await b.asienta();
      expect(b.capas(), isEmpty);
      b.motor.emitePlaying(true);
      await b.avanza(const Duration(milliseconds: 1300));
      b.motor.emitePlaying(false);
      await b.avanza(const Duration(milliseconds: 600));
      expect(b.capas(), ['transporte(play)']);
    });
  });

  group('pista «Mantén OK»', () {
    testReproductor('5 s, y cuenta una vez más', prefs: {
      'ok_hint_shown_count': 3,
    }, (b) async {
      await b.abre(pelicula());
      await b.quitaPrebufer();
      expect(b.capas(), ['pista-ok']);
      expect(await UserPreferences.getOkHintShownCount(), 4);
      await b.avanza(_s * 5);
      expect(b.capas(), isEmpty);
    });

    testReproductor('a la quinta apertura ya no sale', (b) async {
      await b.abre(pelicula());
      await b.quitaPrebufer();
      expect(b.capas(), isEmpty);
    });
  });

  group('salir con ATRÁS', () {
    testReproductor('una pulsación', (b) async {
      await peliculaReproduciendo(b);
      await b.pulsa(Tecla.atras);
      expect(b.fuera, isTrue);
    });

    testReproductor('con «Confirmar al salir»: dos en 3 s', (b) async {
      await salidaArmada(b);
      expect(b.fuera, isFalse);
      await b.avanza(const Duration(milliseconds: 3100));
      await b.pulsa(Tecla.atras);
      expect(b.fuera, isFalse, reason: 'pasados 3 s vuelve a empezar');
      await b.pulsa(Tecla.atras);
      expect(b.fuera, isTrue);
    });

    // Antes, cerrar una capa dejaba marcado `overlayClosedByBack` y hacían falta
    // TRES pulsaciones más. Ahora: las capas que haya abiertas y una para salir.
    for (final (nombre, prepara, capas) in [
      ('lista de canales', listaDeCanales, 1),
      ('selector de audio', panelDePistas, 2), // selector y opciones
      ('panel de información', panelDeInfo, 1),
    ]) {
      testReproductor('$nombre: cada ATRÁS cierra una capa y el siguiente sale',
          (b) async {
        await prepara(b);
        for (var i = 0; i < capas; i++) {
          await b.pulsa(Tecla.atras);
          // Algunos sistemas entregan además el «atrás» de la ruta.
          await b.t.binding.handlePopRoute();
          await b.asienta();
          expect(b.fuera, isFalse);
        }
        expect(b.capas(), isEmpty);
        await b.pulsa(Tecla.atras);
        expect(b.fuera, isTrue);
      });
    }

    testReproductor('«atrás» de la ruta con una capa abierta solo la cierra',
        (b) async {
      await listaDeCanales(b);
      await b.t.binding.handlePopRoute();
      await b.asienta();
      expect(b.capas(), isEmpty);
      expect(b.fuera, isFalse);
    });
  });

  group('lista de canales', () {
    testReproductor('favoritos primero, con su marca; el foco en el actual',
        (b) async {
      final c = canales();
      await FavoritesRepository().addFavorite(c[2]);
      await b.reproduce(c[0], cola: c);
      await b.emite('toggle_channel_list', true);
      expect(b.capas(), ['selector channels(item_0)']);
      double y(int i) =>
          b.t.getTopLeft(find.byKey(ValueKey('f:player:item_$i'))).dy;
      expect(y(2), lessThan(y(0)));
      expect(y(0), lessThan(y(1)));
      final rows = b.controlesTv!.controller.panel!.rows;
      expect([for (final r in rows) (r.favorite, r.selected)],
          [(true, false), (false, true), (false, false)]);
    });

    testReproductor('elegir un canal lo abre y deja el vídeo a la vista',
        (b) async {
      await listaDeCanales(b);
      await b.pulsa(Tecla.abajo);
      await b.pulsa(Tecla.abajo);
      await b.pulsa(Tecla.ok);
      expect(b.motor.ordenes, ['open canal3.ts']);
      expect(b.capas(), ['banner']);
      // «Último canal» encabeza la lista en la siguiente visita.
      b.motor.ordenes.clear();
      await b.pulsa(Tecla.izq);
      expect(b.controlesTv!.controller.panel!.rows[1].id, 'last_channel');
      b.controlesTv!.controller.activate('last_channel');
      await b.asienta();
      expect(b.motor.ordenes, ['open canal1.ts']);
      expect(PlayerState.currentContent?.name, 'Canal 1');
    });

    testReproductor('episodios: título propio y salto al elegir', (b) async {
      await listaDeEpisodios(b);
      expect(find.text('Episodios'), findsOneWidget);
      await b.pulsa(Tecla.arriba);
      await b.pulsa(Tecla.ok);
      expect(b.motor.ordenes, ['jump 1/3']);
      expect(b.capas(), isEmpty);
    });
  });

  group('panel de pistas', () {
    testReproductor('OK mantenido abre las opciones y soltarlo no elige nada',
        (b) async {
      await peliculaReproduciendo(b);
      await b.pulsa(Tecla.okLargo); // incluye repeticiones y la suelta
      expect(b.capas(), ['opciones(audio)']);
      expect(b.foco(), 'mando');
      await b.pulsa(Tecla.atras);
      expect(b.capas(), isEmpty);
    });

    testReproductor('OK soltado antes de 450 ms es corto: pausa', (b) async {
      await peliculaReproduciendo(b);
      await b.t.sendKeyDownEvent(Tecla.ok.logica, platform: 'android');
      await b.t.pump(const Duration(milliseconds: 440));
      await b.t.sendKeyUpEvent(Tecla.ok.logica, platform: 'android');
      await b.avanza(_s);
      expect(b.capas(), ['transporte(play)']);
      expect(b.motor.ordenes, ['pausa']);
    });

    testReproductor('lista las pistas y elegir una la aplica y la recuerda',
        (b) async {
      await peliculaReproduciendo(b);
      b.motor.emitePistas(const Tracks(
        audio: [
          AudioTrack('1', 'Castellano', 'spa'),
          AudioTrack('2', 'Original', 'eng'),
        ],
        subtitle: [SubtitleTrack('7', 'Forzados', 'spa')],
      ));
      await b.asienta();
      b.motor.ajustes.clear();
      await b.pulsa(Tecla.menu);
      await b.pulsa(Tecla.ok);
      expect(find.textContaining('Original'), findsWidgets);
      b.controlesTv!.controller.activate('audio_2');
      await b.asienta();
      await b.pulsa(Tecla.der);
      b.controlesTv!.controller.activate('subs_7');
      await b.asienta();
      expect(b.motor.ajustes, containsAll(['audio 2', 'subtitulo 7']));
      expect(await UserPreferences.getAudioTrack(), 'eng');
      expect(await UserPreferences.getSubtitleTrack(), 'spa');
    });
  });

  group('número de canal', () {
    testReproductor('se confirma solo a los 2 s', (b) async {
      await numeroEnCurso(b);
      await b.avanza(const Duration(milliseconds: 1800));
      expect(b.motor.ordenes, isEmpty);
      await b.avanza(const Duration(milliseconds: 300));
      expect(b.motor.ordenes.first, 'open canal2.ts');
      expect(b.capas(), ['banner']);
    });

    testReproductor('un número que no existe lo dice y no cambia de canal',
        (b) async {
      await numeroEnCurso(b);
      for (var i = 0; i < 3; i++) {
        await b.pulsa(Tecla.dos);
      }
      await b.pulsa(Tecla.ok);
      expect(b.motor.ordenes, isEmpty);
      expect(b.capas(), ['«No existe el canal 2222»']);
    });

    testReproductor('en una serie es un porcentaje, y solo salta con OK',
        (b) async {
      final e = episodios();
      await b.reproduce(e[0], cola: e);
      await b.pulsa(Tecla.dos);
      expect(b.motor.ordenes, isEmpty);
      await b.pulsa(Tecla.ok);
      expect(b.motor.ordenes, ['seek 720s', 'play']);
    });

    testReproductor('con la lista de episodios abierta, lleva al episodio N',
        (b) async {
      await listaDeEpisodios(b);
      await b.pulsa(Tecla.arriba);
      expect(b.capas(), ['selector episodes(item_0)']);
      await b.pulsa(Tecla.dos);
      await b.pulsa(Tecla.ok);
      expect(b.capas(), ['selector episodes(item_1)']);
      expect(b.motor.ordenes, isEmpty);
    });
  });

  // `PlayerState.currentIndex` sigue naciendo en 0 (móvil), pero la capa de TV
  // busca el canal por identidad.
  group('índice inicial del directo', () {
    testReproductor('abierto el canal 3: CH▲ va al 4', (b) async {
      final c = canales(4);
      await b.reproduce(c[2], cola: c);
      expect(PlayerState.currentIndex, 0);
      await b.pulsa(Tecla.canalMas);
      await b.avanza(const Duration(milliseconds: 400));
      expect(PlayerState.currentContent?.name, 'Canal 4');
    });

    testReproductor('abierto el canal 3: CH▼ va al 2', (b) async {
      final c = canales(4);
      await b.reproduce(c[2], cola: c);
      await b.pulsa(Tecla.canalMenos);
      await b.avanza(const Duration(milliseconds: 400));
      expect(PlayerState.currentContent?.name, 'Canal 2');
    });
  });

  group('rebúfer a mitad', () {
    // Defecto actual: al empezar el archivo, el evento de la lista nativa llega
    // justo después del de reproducción y borra la marca «ya arrancó». Hasta que
    // el usuario pausa y reanuda, un parón a mitad no enseña nada en la TV.
    testReproductor('en TV no sale si no hubo antes una pausa', (b) async {
      await peliculaReproduciendo(b);
      b.motor.emiteBuffering(true);
      await b.avanza(_s);
      expect(b.capas(), isEmpty);
    });

    testReproductor('muestra segundos y velocidad; se va al recuperarse',
        (b) async {
      await peliculaReproduciendo(b);
      await pausaYVuelve(b);
      b.motor.propiedades['demuxer-cache-duration'] = '3.0';
      b.motor.propiedades['cache-speed'] = '1048576';
      b.motor.emiteBuffering(true);
      await b.asienta();
      expect(b.capas(), ['rebufer']);
      expect(find.text('3s · 1.00 MB/s'), findsOneWidget);
      b.motor.propiedades['demuxer-cache-duration'] = '5.0';
      await b.avanza(const Duration(milliseconds: 700));
      expect(find.text('5s · 1.00 MB/s'), findsOneWidget);
      b.motor.emiteBuffering(false);
      await b.asienta();
      expect(b.capas(), isEmpty);
    });

    testReproductor('no sale durante el rebúfer de un salto', (b) async {
      await peliculaReproduciendo(b);
      await pausaYVuelve(b);
      await b.emite('cast_seek', 60000);
      b.motor.emiteBuffering(true);
      await b.asienta();
      expect(b.capas(), isEmpty);
    });
  });

  group('grabación (DVR)', () {
    setUp(() => DvrService.canMuxOverride = true);
    tearDown(() => DvrService.canMuxOverride = null);
    testReproductor('en directo hay botón de grabar, sin interruptor', (b) async {
      await directoReproduciendo(b);
      // En TV se graba desde las opciones del mando (OK › Más); el botón
      // flotante es del reproductor táctil.
      expect(find.byIcon(Icons.fiber_manual_record),
          b.tv ? findsNothing : findsOneWidget);
    });
    testReproductor('si el motor no sabe escribir archivos, no se ofrece',
        (b) async {
      DvrService.canMuxOverride = false;
      await directoReproduciendo(b);
      expect(find.byIcon(Icons.fiber_manual_record), findsNothing);
    });
    testReproductor('la app graba pero este canal no: el botón sale apagado y '
        'al tocarlo dice por qué', (b) async {
      // Sin muxers y con relevo (Android), y un canal que no va por él.
      DvrService.canMuxOverride = false;
      DvrService.relayOffered = true;
      addTearDown(() => DvrService.relayOffered = null);
      await directoReproduciendo(b);
      final button = find.byKey(const ValueKey('player_record_button'));
      if (b.tv) {
        expect(button, findsNothing);
        return;
      }
      expect(button, findsOneWidget);
      final icon = b.t.widget<Icon>(find.descendant(
          of: button, matching: find.byIcon(Icons.fiber_manual_record)));
      expect(icon.color, Colors.white38, reason: 'apagado');
      expect(b.t.widget<IconButton>(button).tooltip, 'Grabar: No disponible');
      expect(b.t.getSize(button).shortestSide, greaterThanOrEqualTo(48));
      await b.t.tap(button);
      await b.asienta();
      expect(find.textContaining('Este canal no se puede grabar'),
          findsOneWidget);
      expect(DvrService.instance.isRecording, isFalse);
      await b.t.pump(const Duration(seconds: 8));
    });
  });

  testReproductor('entrar en imagen flotante cierra las capas', (b) async {
    await listaDeCanales(b);
    addTearDown(() => PipService.instance.isInPip.value = false);
    PipService.instance.isInPip.value = true;
    await b.asienta();
    expect(b.capas(), isEmpty);
    expect(PlayerState.showChannelList, isFalse);
  });
}
