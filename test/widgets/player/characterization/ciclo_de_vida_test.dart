// Ciclo de vida: abrir, reanudar, cambiar de contenido, segundo plano, historial,
// salir y puente con el casting.
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState;
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/sleep_timer_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';

import '../../../helpers/player/player_bench.dart';
import 'estados.dart';

const _s = Duration(seconds: 1);

Future<void> _visto(ContentItem i, Duration pos,
        {Duration total = const Duration(hours: 1)}) =>
    WatchHistoryService().saveWatchHistory(WatchHistory(
      playlistId: 'm',
      contentType: i.contentType,
      streamId: i.id,
      lastWatched: DateTime(2026, 1, 1),
      title: i.name,
      watchDuration: pos,
      totalDuration: total,
    ));

void main() {
  setUpAll(PlayerBench.prepara);

  group('abrir', () {
    testReproductor('película nueva: desde 0 y reproduciendo', (b) async {
      final p = pelicula();
      await b.abre(p);
      expect(b.motor.ordenes, ['open pelicula.mkv', 'play']);
      expect(PlayerState.isPlayerActive, isTrue);
      expect(PlayerState.currentContent, same(p));
      expect(PlayerState.title, 'Película');
      expect(b.foco(), 'Reproducir ahora');
    });

    testReproductor('reanuda donde dice el historial', (b) async {
      final p = pelicula();
      await _visto(p, const Duration(minutes: 20));
      await b.abre(p);
      expect(b.motor.ordenes.first, 'open pelicula.mkv @1200s');
    });

    testReproductor('la posición recibida manda sobre el historial',
        (b) async {
      final p = pelicula();
      await _visto(p, const Duration(minutes: 20));
      await b.abre(p, desdeMs: 0);
      expect(b.motor.ordenes.first, 'open pelicula.mkv');
    });

    testReproductor('serie: abre la cola entera; los ya vistos, desde 0, también el elegido',
        (b) async {
      final e = episodios(4);
      await _visto(e[0], const Duration(minutes: 58));
      await _visto(e[1], const Duration(minutes: 58));
      await _visto(e[2], const Duration(minutes: 5));
      await b.abre(e[1], cola: e);
      expect(b.motor.ordenes.first, 'open ep2.mkv [2/4]');
      expect(
          b.motor.state.playlist.medias.map((m) => m.start?.inMinutes ?? 0).toList(),
          [0, 0, 5, 0]);
    });

    // El primer aviso de `completed` es un «false» (el archivo empieza): no es
    // motivo para abrirlo otra vez.
    testReproductor('directo: solo el canal, sin posición, y una vez',
        (b) async {
      final indices = b.escucha('player_content_item_index');
      final c = canales();
      await b.abre(c[1], cola: c);
      expect(b.motor.ordenes, ['open canal2.ts', 'play']);
      expect(indices, [1]);
    });
  });

  group('pistas y preferencias al arrancar', () {
    const pistas = Tracks(
      audio: [
        AudioTrack('1', 'Original', 'eng'),
        AudioTrack('2', 'Castellano', 'es'),
      ],
      subtitle: [SubtitleTrack('7', 'Castellano', 'es')],
    );

    testReproductor('sin preferencias: audio auto y sin subtítulos', (b) async {
      await peliculaReproduciendo(b);
      b.motor.emitePistas(pistas);
      await b.asienta();
      expect(b.motor.ajustes,
          containsAllInOrder(['audio auto', 'subtitulo no', 'velocidad 1.0']));
    });

    testReproductor('idioma y velocidad guardados', prefs: {
      'audio_track': 'spa',
      'subtitle_track': 'spa',
      'playback_speed': 1.5,
    }, (b) async {
      await peliculaReproduciendo(b);
      b.motor.emitePistas(pistas);
      await b.asienta();
      expect(b.motor.ajustes,
          containsAllInOrder(['audio 2', 'subtitulo 7', 'velocidad 1.5']));
    });

    testReproductor('subtítulo externo por URL', (b) async {
      await peliculaReproduciendo(b);
      await b.emite('load_external_subtitle_uri', ' http://x.invalid/a.srt ');
      expect(b.motor.ajustes.where((a) => a.startsWith('subtitulo')),
          ['subtitulo http://x.invalid/a.srt']);
    });
  });

  group('cambiar de contenido', () {
    testReproductor('fin de episodio: el siguiente pasa a ser el actual',
        (b) async {
      final e = episodios();
      await b.reproduce(e[0], cola: e);
      final items = b.escucha('player_content_item');
      b.motor.terminaYSigue(1);
      await b.asienta();
      expect(PlayerState.currentContent, same(e[1]));
      expect(PlayerState.currentIndex, 1);
      expect(PlayerState.title, 'Episodio 2');
      expect(items, [same(e[1])]);
      expect(b.motor.ordenes, isEmpty, reason: 'lo hace la lista nativa');
    });

    testReproductor('saltar de episodio guarda la posición del que se deja',
        (b) async {
      final e = episodios();
      await b.reproduce(e[0], cola: e);
      await b.emite('player_content_item_index_changed', 1);
      expect(b.motor.ordenes, ['jump 2/3']);
      await b.avanza(_s * 6);
      final h = await b.historial(e[0]);
      expect(h?.watchDuration, const Duration(minutes: 10));
      expect(h?.totalDuration, const Duration(hours: 1));
      expect((await b.historial(e[1]))?.watchDuration,
          isNot(const Duration(minutes: 10)));
    });

    testReproductor('cambiar de episodio descarta un salto pendiente',
        (b) async {
      final e = episodios();
      await b.reproduce(e[0], cola: e);
      await b.pulsa(Tecla.der);
      await b.emite('player_content_item_index_changed', 1);
      await b.avanza(_s);
      expect(b.motor.ordenes, ['jump 2/3']);
      // La barra que abrió el salto pasa a «pausa» y caduca como siempre.
      expect(b.capas(), ['transporte(play)']);
      await b.avanza(const Duration(milliseconds: 3600));
      expect(b.capas(), isEmpty);
    });

    testReproductor('el avance automático también descarta el salto pendiente',
        (b) async {
      final e = episodios();
      await b.reproduce(e[0], cola: e);
      await b.pulsa(Tecla.der);
      b.motor.terminaYSigue(1);
      await b.avanza(_s);
      expect(b.motor.ordenes, isEmpty);
    });

    testReproductor('zapping seguido: solo se abre el último', (b) async {
      await directoReproduciendo(b);
      await b.pulsa(Tecla.canalMas);
      await b.pulsa(Tecla.canalMas);
      expect(b.motor.ordenes, isEmpty);
      await b.avanza(const Duration(milliseconds: 400));
      expect(b.motor.ordenes.toSet(), {'open canal3.ts'});
      expect(PlayerState.currentIndex, 2);
      b.motor.ordenes.clear();
      await b.pulsa(Tecla.canalMas);
      await b.avanza(const Duration(milliseconds: 400));
      expect(b.motor.ordenes, ['open canal1.ts'], reason: 'tras el último, el primero');
    });

    testReproductor('cambiar de canal lo abre una sola vez', (b) async {
      await directoReproduciendo(b);
      await b.emite('player_content_item_index_changed', 1);
      expect(b.motor.ordenes, ['open canal2.ts']);
    });
  });

  group('historial', () {
    testReproductor('al salir guarda posición y duración', (b) async {
      final p = pelicula();
      final avisos = b.escucha('history_changed');
      await b.reproduce(p);
      await b.pulsa(Tecla.atras);
      await b.pulsa(Tecla.atras);
      expect(b.fuera, isTrue);
      await b.asienta();
      final h = await b.historial(p);
      expect(h?.watchDuration, const Duration(minutes: 10));
      expect(h?.totalDuration, const Duration(hours: 1));
      expect(h?.title, 'Película');
      expect(avisos, hasLength(1));
    });

    testReproductor('5 s después del último avance', (b) async {
      final p = pelicula();
      await b.reproduce(p);
      expect(await b.historial(p), isNull);
      await b.avanza(_s * 5);
      expect((await b.historial(p))?.watchDuration, const Duration(minutes: 10));
    });

    testReproductor('cada 20 s aunque la posición no pare', (b) async {
      final p = pelicula();
      await b.reproduce(p);
      for (var i = 1; i <= 21; i++) {
        b.motor.emitePosicion(Duration(seconds: 600 + i));
        await b.avanza(_s);
      }
      final pos = (await b.historial(p))?.watchDuration;
      expect(pos, isNotNull);
      expect(pos!.inSeconds, inInclusiveRange(601, 621));
    });

    testReproductor('el directo también deja fila al salir', (b) async {
      final c = canales();
      await b.reproduce(c[0], cola: c);
      b.motor.emitePosicion(_s * 40);
      await b.pulsa(Tecla.atras);
      await b.pulsa(Tecla.atras);
      await b.asienta();
      expect((await b.historial(c[0]))?.contentType, ContentType.liveStream);
    });

    testReproductor('un programa de archivo (catch-up) nunca se guarda',
        (b) async {
      final p = ContentItem('99', 'Programa', '', ContentType.vod,
          overrideUrl: 'http://panel.invalid/archivo.ts', isCatchup: true);
      await b.reproduce(p);
      await b.avanza(_s * 21);
      await b.pulsa(Tecla.atras);
      await b.pulsa(Tecla.atras);
      await b.asienta();
      expect(await b.historial(p), isNull);
    });
  });

  group('lo ya visto empieza de cero', () {
    for (final tv in [true, false]) {
      final donde = tv ? 'TV' : 'teléfono';
      testReproductor('$donde: el episodio elegido, al 95 %', (b) async {
        final e = episodios();
        await _visto(e[1], const Duration(minutes: 57));
        await b.abre(e[1], cola: e);
        expect(b.motor.ordenes.first, 'open ep2.mkv [2/3]');
      }, tv: tv);

      testReproductor('$donde: una película al 94 % sigue donde estaba',
          (b) async {
        final p = pelicula();
        await _visto(p, const Duration(minutes: 56));
        await b.abre(p);
        expect(b.motor.ordenes.first, 'open pelicula.mkv @3360s');
      }, tv: tv);
    }
  });

  group('segundo plano', () {
    Future<void> estado(PlayerBench b, AppLifecycleState s) async {
      b.t.binding.handleAppLifecycleStateChanged(s);
      await b.asienta();
    }

    testReproductor('TV: INICIO guarda al instante, pausa y al volver sigue',
        (b) async {
      final p = pelicula();
      await b.reproduce(p);
      await estado(b, AppLifecycleState.inactive);
      expect((await b.historial(p))?.watchDuration, const Duration(minutes: 10));
      await estado(b, AppLifecycleState.hidden);
      await estado(b, AppLifecycleState.paused);
      expect(b.motor.ordenes, contains('pausa'));
      expect(b.motor.state.playing, isFalse);
      await estado(b, AppLifecycleState.hidden);
      expect(b.motor.state.playing, isFalse, reason: 'aún detrás del lanzador');
      await estado(b, AppLifecycleState.inactive);
      await estado(b, AppLifecycleState.resumed);
      expect(b.motor.state.playing, isTrue);
    });

    testReproductor('teléfono: guarda al instante y sigue sonando', (b) async {
      final p = pelicula();
      await b.reproduce(p);
      await estado(b, AppLifecycleState.inactive);
      expect((await b.historial(p))?.watchDuration, const Duration(minutes: 10));
      await estado(b, AppLifecycleState.hidden);
      await estado(b, AppLifecycleState.paused);
      expect(b.motor.state.playing, isTrue);
      await estado(b, AppLifecycleState.hidden);
      await estado(b, AppLifecycleState.inactive);
      await estado(b, AppLifecycleState.resumed);
      expect(b.motor.ordenes, isEmpty);
    }, tv: false);

    testReproductor('teléfono sin «seguir en segundo plano»: pausa y reanuda al volver',
        prefs: {'background_play': false}, (b) async {
      await peliculaReproduciendo(b);
      await estado(b, AppLifecycleState.inactive);
      await estado(b, AppLifecycleState.hidden);
      await estado(b, AppLifecycleState.paused);
      expect(b.motor.ordenes, ['pausa']);
      await estado(b, AppLifecycleState.hidden);
      expect(b.motor.ordenes, ['pausa', 'play']);
      await estado(b, AppLifecycleState.inactive);
      await estado(b, AppLifecycleState.resumed);
    }, tv: false);

    testReproductor('menos de 5 s vistos: no pisa el historial', (b) async {
      final p = pelicula();
      await b.reproduce(p, posicion: _s * 3);
      await estado(b, AppLifecycleState.inactive);
      expect(await b.historial(p), isNull);
      await estado(b, AppLifecycleState.resumed);
    });

    testReproductor('directo: no guarda', (b) async {
      final c = canales();
      await b.reproduce(c[0], cola: c);
      b.motor.emitePosicion(_s * 40);
      await b.asienta();
      await estado(b, AppLifecycleState.inactive);
      expect(await b.historial(c[0]), isNull);
      await estado(b, AppLifecycleState.resumed);
    });

    testReproductor('cierre del sistema: guarda y libera el motor una vez',
        (b) async {
      final p = pelicula();
      await b.reproduce(p);
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.detached,
      ]) {
        await estado(b, s);
      }
      expect((await b.historial(p))?.watchDuration, const Duration(minutes: 10));
      expect(b.motor.ordenes.where((o) => o == 'dispose'), hasLength(1));
      await b.cierra();
      expect(b.motor.ordenes.last, 'dispose');
      expect(b.motor.ordenes.where((o) => o == 'dispose'), hasLength(1));
      b.t.binding.resetInternalState();
    });
  });

  group('salir', () {
    testReproductor('libera el motor y limpia el estado compartido',
        (b) async {
      await peliculaReproduciendo(b);
      SleepTimerService.instance.start(const Duration(minutes: 15));
      await b.pulsa(Tecla.atras);
      expect(find.text('INICIO'), findsOneWidget);
      expect(b.motor.ordenes, ['dispose']);
      expect(PlayerState.isPlayerActive, isFalse);
      expect(SleepTimerService.instance.isActive, isFalse);
    });
  });

  testReproductor('el temporizador de sueño pausa al llegar a cero', (b) async {
    await peliculaReproduciendo(b);
    SleepTimerService.instance.start(_s * 2);
    await b.avanza(const Duration(milliseconds: 2100));
    expect(b.motor.ordenes, ['pausa']);
  });

  group('puente de casting (TV receptora)', () {
    testReproductor('avisa de posición, estado y fin', (b) async {
      final pos = b.escucha('cast_player_position');
      final play = b.escucha('cast_player_playing');
      final fin = b.escucha('cast_player_completed');
      await peliculaReproduciendo(b);
      expect(pos.last, {'pos': 600000, 'dur': 3600000});
      b.motor.emitePlaying(false);
      b.motor.emitePosicion(const Duration(minutes: 59, seconds: 58));
      b.motor.emiteCompletado(true);
      await b.asienta();
      expect(play.last, false);
      expect(fin, ['http://panel.invalid/pelicula.mkv']);
    });

    testReproductor('un «fin» a los 10 min de 1 h es un corte: no lo avisa',
        (b) async {
      final fin = b.escucha('cast_player_completed');
      await peliculaReproduciendo(b);
      b.motor.emiteCompletado(true);
      await b.asienta();
      expect(fin, isEmpty);
    });

    testReproductor('órdenes del móvil: pausa, volumen y salto', (b) async {
      await peliculaReproduciendo(b);
      await b.emite('cast_set_volume', 30.0);
      expect(b.motor.ajustes, ['volumen 30.0']);
      await b.emite('cast_seek', 60000);
      expect(b.motor.ordenes, ['seek 60s', 'play']);
      b.motor.ordenes.clear();
      await b.emite('cast_seek', 99999999);
      expect(b.motor.ordenes, ['seek 3599s', 'play'],
          reason: 'tope a 1 s del final');
      b.motor.ordenes.clear();
      await b.emite('cast_play_pause', true);
      expect(b.motor.ordenes, ['alternar']);
      b.motor.ordenes.clear();
      await b.emite('cast_seek', 60000);
      expect(b.motor.ordenes, ['seek 60s'], reason: 'en pausa no reanuda');
    });

    testReproductor('en directo se ignora el salto', (b) async {
      await directoReproduciendo(b);
      await b.emite('cast_seek', 60000);
      expect(b.motor.ordenes, isEmpty);
    });
  });
}
