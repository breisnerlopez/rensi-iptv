// Capas del reproductor en TV: cuándo aparecen, cuánto duran, quién tiene el
// foco y cómo se cierran.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState;
import 'package:rensi_iptv/repositories/favorites_repository.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/pip_service.dart';

import '../../../helpers/player/player_bench.dart';
import 'estados.dart';
import 'tabla.dart';

const _s = Duration(seconds: 1);

void main() {
  setUpAll(PlayerBench.prepara);

  // CARACTERIZACIÓN: cambiará con «controles» (todo el grupo)
  group('mini barra $marcaControles', () {
    testReproductor('OK: título, posición y duración durante 4 s', (b) async {
      await peliculaConMiniBarra(b);
      for (final s in ['Película', '10:00', '1:00:00']) {
        expect(
            find.descendant(
                of: PlayerBench.miniBarra, matching: find.text(s)),
            findsOneWidget);
      }
      await b.avanza(const Duration(milliseconds: 3700));
      expect(b.capas(), ['mini-barra']);
      await b.avanza(const Duration(milliseconds: 400));
      expect(b.capas(), isEmpty);
    });

    testReproductor('directo: solo el título', (b) async {
      await directoConMiniBarra(b);
      final textos = find.descendant(
          of: PlayerBench.miniBarra, matching: find.byType(Text));
      expect(b.t.widgetList<Text>(textos).map((t) => t.data), ['Canal 1']);
    });

    testReproductor('reanudar con play/pausa: 3 s', (b) async {
      await peliculaPausada(b);
      await b.pulsa(Tecla.playPausa);
      expect(b.capas(), ['mini-barra']);
      await b.avanza(const Duration(milliseconds: 2700));
      expect(b.capas(), ['mini-barra']);
      await b.avanza(const Duration(milliseconds: 400));
      expect(b.capas(), isEmpty);
    });

    testReproductor('un salto la muestra 1,5 s desde la pulsación', (b) async {
      await peliculaReproduciendo(b);
      await b.pulsa(Tecla.der);
      expect(find.text('10:10'), findsOneWidget, reason: 'posición proyectada');
      await b.avanza(const Duration(milliseconds: 1200));
      expect(b.capas(), ['mini-barra']);
      await b.avanza(const Duration(milliseconds: 300));
      expect(b.capas(), isEmpty);
    });
  });

  group('panel de pausa', () {
    testReproductor('película: título y tiempos; sin «Siguiente episodio»',
        (b) async {
      await peliculaPausada(b);
      expect(find.text('Película'), findsOneWidget);
      expect(find.text('10:00'), findsOneWidget);
      expect(find.text('1:00:00'), findsOneWidget);
      expect(find.text('Siguiente episodio'), findsNothing);
      await b.avanza(_s * 30);
      expect(b.capas(), ['panel-pausa'], reason: 'no caduca');
    });

    testReproductor('serie: hay «Siguiente episodio» salvo en el último',
        (b) async {
      await seriePausada(b);
      expect(find.text('Siguiente episodio'), findsOneWidget);
    });

    testReproductor('último episodio: sin botón y ABAJO no mueve el foco',
        (b) async {
      final e = episodios();
      await b.reproduce(e.last, cola: e);
      b.motor.emitePlaying(false);
      await b.asienta();
      expect(b.capas(), ['panel-pausa']);
      expect(find.text('Siguiente episodio'), findsNothing);
      await b.pulsa(Tecla.abajo);
      expect(b.foco(), 'mando');
    });

    // Defecto actual: el panel de pistas se cierra solo sin avisar al
    // reproductor, que no se redibuja hasta que pasa otra cosa.
    testReproductor('se esconde bajo el panel de pistas y al cerrarlo NO vuelve',
        (b) async {
      await peliculaPausada(b);
      await b.emite('toggle_video_settings', true);
      expect(b.capas(), ['ajustes']);
      await b.pulsa(Tecla.atras);
      expect(b.capas(), isEmpty);
      expect(b.motor.state.playing, isFalse);
      expect(b.foco(), 'mando');
      await b.emite('toggle_video_info', false); // cualquier redibujado
      expect(b.capas(), ['panel-pausa']);
    });

    testReproductor('se esconde bajo la lista de episodios y vuelve',
        (b) async {
      await seriePausada(b);
      await b.emite('toggle_channel_list', true);
      expect(b.capas(), ['lista 2 / 3']);
      await b.pulsa(Tecla.atras);
      expect(b.capas(), ['panel-pausa']);
    });

    testReproductor('reanudar lo quita y devuelve el foco al mando',
        (b) async {
      await seriePausadaEnSiguiente(b);
      b.motor.emitePlaying(true);
      await b.asienta();
      expect(b.capas(), isEmpty);
      expect(b.foco(), 'mando');
    });

    testReproductor('no sale al terminar el archivo', (b) async {
      await peliculaReproduciendo(b);
      b.motor.emiteCompletado(true);
      b.motor.emitePlaying(false);
      await b.asienta();
      expect(b.capas(), isEmpty);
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
      await b.asienta();
      expect(b.capas(), ['panel-pausa']);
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
    testReproductor('dos pulsaciones en 3 s', (b) async {
      await peliculaReproduciendo(b);
      await b.pulsa(Tecla.atras);
      expect(b.capas(), ['aviso-salir']);
      expect(b.fuera, isFalse);
      await b.pulsa(Tecla.atras);
      expect(b.fuera, isTrue);
    });

    testReproductor('pasados 3 s hay que volver a empezar', (b) async {
      await peliculaReproduciendo(b);
      await b.pulsa(Tecla.atras);
      await b.avanza(const Duration(milliseconds: 3100));
      await b.pulsa(Tecla.atras);
      expect(b.fuera, isFalse);
      await b.pulsa(Tecla.atras);
      expect(b.fuera, isTrue);
    });

    // Defecto actual: cerrar una capa con ATRÁS deja marcado
    // `overlayClosedByBack` a la espera de un segundo aviso del sistema que,
    // si Flutter consumió la tecla, no llega. Se come el siguiente ATRÁS y hacen
    // falta TRES para salir.
    for (final (nombre, prepara) in [
      ('lista de canales', listaDeCanales),
      ('panel de pistas', panelDePistas),
      ('panel de información', panelDeInfo),
    ]) {
      testReproductor('tras cerrar $nombre, el siguiente ATRÁS se pierde',
          (b) async {
        await prepara(b);
        await b.pulsa(Tecla.atras);
        expect(b.capas(), isEmpty);
        await b.pulsa(Tecla.atras);
        expect(b.capas(), isEmpty, reason: 'ni aviso ni salida');
        await b.pulsa(Tecla.atras);
        expect(b.capas(), ['aviso-salir']);
        await b.pulsa(Tecla.atras);
        expect(b.fuera, isTrue);
      });

      testReproductor('$nombre: si además llega el «atrás» de la ruta, no sale',
          (b) async {
        await prepara(b);
        await b.pulsa(Tecla.atras);
        await b.t.binding.handlePopRoute();
        await b.asienta();
        expect(b.capas(), isEmpty);
        await b.pulsa(Tecla.atras);
        expect(b.capas(), ['aviso-salir']);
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
    testReproductor('favoritos primero, con su estrella; actual marcado',
        (b) async {
      final c = canales();
      await FavoritesRepository().addFavorite(c[2]);
      await b.reproduce(c[0], cola: c);
      await b.emite('toggle_channel_list', true);
      expect(find.text('Seleccionar Canal'), findsOneWidget);
      final y = [
        for (final n in ['Canal 3', 'Canal 1', 'Canal 2'])
          b.t.getTopLeft(find.text(n)).dy
      ];
      expect(y, [...y]..sort());
      expect(find.byIcon(Icons.star), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      expect(b.capas(), ['lista 2 / 3'], reason: 'posición en la lista pintada');
    });

    testReproductor('elegir un canal lo abre y NO cierra la lista', (b) async {
      await listaDeCanales(b);
      await b.t.tap(find.text('Canal 3'));
      await b.asienta();
      expect(b.motor.ordenes, ['open canal3.ts']);
      expect(b.capas(), ['lista 3 / 3']);
      expect(find.text('Último canal'), findsOneWidget);
      b.motor.ordenes.clear();
      await b.t.tap(find.text('Último canal'));
      await b.asienta();
      expect(b.motor.ordenes, ['open canal1.ts']);
      expect(PlayerState.currentContent?.name, 'Canal 1');
    });

    testReproductor('episodios: título propio y salto al elegir', (b) async {
      await listaDeEpisodios(b);
      expect(find.text('Episodios'), findsOneWidget);
      await b.t.tap(find.text('Episodio 1'));
      await b.asienta();
      expect(b.motor.ordenes, ['jump 1/3']);
    });

    // Defecto actual: cerrarla tocando fuera (o en la X) no limpia
    // `PlayerState.showChannelList`; el primer ATRÁS «cierra» una lista que ya
    // no se ve.
    testReproductor('cerrar tocando fuera deja una capa fantasma', (b) async {
      await listaDeCanales(b);
      await b.t.tapAt(const Offset(100, 270));
      await b.asienta();
      expect(b.capas(), isEmpty);
      expect(PlayerState.showChannelList, isTrue);
      await b.pulsa(Tecla.atras);
      expect(b.capas(), isEmpty, reason: 'se gasta en la capa fantasma');
      await b.pulsa(Tecla.atras);
      expect(b.capas(), ['aviso-salir']);
    });
  });

  group('panel de pistas', () {
    // CARACTERIZACIÓN: cambiará con «controles»
    testReproductor('OK mantenido no lo cierra al soltar $marcaControles',
        (b) async {
      await peliculaReproduciendo(b);
      await b.pulsa(Tecla.okLargo); // incluye repeticiones y la suelta
      expect(b.capas(), ['ajustes']);
      expect(b.foco(), 'cerrar');
      await b.pulsa(Tecla.ok);
      expect(b.capas(), isEmpty);
      expect(b.foco(), 'mando');
    });

    // CARACTERIZACIÓN: cambiará con «controles»
    testReproductor('OK soltado antes de 450 ms es corto $marcaControles',
        (b) async {
      await peliculaReproduciendo(b);
      await b.t.sendKeyDownEvent(Tecla.ok.logica, platform: 'android');
      await b.t.pump(const Duration(milliseconds: 440));
      await b.t.sendKeyUpEvent(Tecla.ok.logica, platform: 'android');
      await b.avanza(_s);
      expect(b.capas(), ['mini-barra']);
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
      await b.emite('toggle_video_settings', true);
      EventBus().emit(
          'audio_track_changed', const AudioTrack('2', 'Original', 'eng'));
      EventBus().emit('subtitle_track_changed',
          const SubtitleTrack('7', 'Forzados', 'spa'));
      await b.asienta();
      expect(b.motor.ajustes, containsAll(['audio 2', 'subtitulo 7']));
      expect(await UserPreferences.getAudioTrack(), 'eng');
      expect(await UserPreferences.getSubtitleTrack(), 'spa');
      expect(find.textContaining('Original'), findsWidgets);
    });
  });

  group('número de canal', () {
    testReproductor('se confirma solo a los 1,5 s', (b) async {
      await numeroEnCurso(b);
      await b.avanza(const Duration(milliseconds: 1300));
      expect(b.motor.ordenes, isEmpty);
      await b.avanza(const Duration(milliseconds: 300));
      expect(b.motor.ordenes.first, 'open canal2.ts');
      expect(b.capas(), isEmpty);
    });

    testReproductor('al cuarto dígito, al momento y acotado a la cola',
        (b) async {
      await numeroEnCurso(b);
      for (var i = 0; i < 3; i++) {
        await b.pulsa(Tecla.dos);
      }
      expect(b.motor.ordenes.first, 'open canal3.ts');
    });

    testReproductor('en una serie salta al episodio N', (b) async {
      final e = episodios();
      await b.reproduce(e[0], cola: e);
      await b.pulsa(Tecla.dos);
      await b.pulsa(Tecla.ok);
      expect(b.motor.ordenes, ['jump 2/3']);
    });
  });

  // Defecto actual: al abrir un directo que no es el primero de la cola, el
  // índice interno queda en 0. El primer CH▲ va al canal 2, sea cual sea el
  // canal abierto, y CH▼ no hace nada.
  group('índice inicial del directo', () {
    testReproductor('abierto el canal 3: CH▲ va al 2', (b) async {
      final c = canales(4);
      await b.reproduce(c[2], cola: c);
      expect(PlayerState.currentIndex, 0);
      await b.pulsa(Tecla.canalMas);
      await b.avanza(const Duration(milliseconds: 400));
      expect(PlayerState.currentContent?.name, 'Canal 2');
    });

    testReproductor('abierto el canal 3: CH▼ no hace nada', (b) async {
      final c = canales(4);
      await b.reproduce(c[2], cola: c);
      await b.pulsa(Tecla.canalMenos);
      await b.avanza(const Duration(milliseconds: 400));
      expect(b.motor.ordenes, isEmpty);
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
    testReproductor('sin el ajuste experimental no hay botón', (b) async {
      await directoReproduciendo(b);
      expect(find.byIcon(Icons.fiber_manual_record), findsNothing);
    });
    testReproductor('con él, botón solo en directo', prefs: {
      'dvr_experimental_enabled': true,
    }, (b) async {
      await directoReproduciendo(b);
      expect(find.byIcon(Icons.fiber_manual_record), findsOneWidget);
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
