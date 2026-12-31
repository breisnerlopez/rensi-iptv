// Teléfono 390×844: arranque, gestos y barra táctil.
//
// Los gestos de media_kit (tocar para ver la barra, doble toque, arrastre,
// pulsación larga) no se pueden ejecutar aquí: su `initState` dispara un assert
// de Flutter en modo depuración. Se comprueba, en cambio, la configuración que
// el reproductor les entrega, y los botones de la barra se montan sobre el
// reproductor real y se tocan.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import '../../../helpers/player/player_bench.dart';
import 'estados.dart';

const _ms = Duration(milliseconds: 1);

// Hay dos en el árbol: el del reproductor (fuera) y otro interno de media_kit.
MaterialVideoControlsThemeData _controles(PlayerBench b) => b.t
    .widgetList<MaterialVideoControlsTheme>(
        find.byType(MaterialVideoControlsTheme))
    .first
    .normal;

/// Monta los botones superiores de media_kit encima del reproductor.
Future<void> _muestraBarra(PlayerBench b) async {
  final barra = OverlayEntry(
    builder: (_) => Positioned(
      left: 0,
      right: 0,
      top: 40,
      child: Material(
        type: MaterialType.transparency,
        child: Row(children: _controles(b).topButtonBar),
      ),
    ),
  );
  Navigator.of(b.t.element(find.byType(PlayerWidget))).overlay!.insert(barra);
  addTearDown(barra.dispose);
  addTearDown(barra.remove);
  await b.asienta();
}

void _enTelefono(String n, Future<void> Function(PlayerBench b) f,
        {Map<String, Object> prefs = const {}}) =>
    testReproductor(n, f, tv: false, prefs: prefs);

void main() {
  setUpAll(PlayerBench.prepara);

  group('arranque', () {
    _enTelefono('retiene el vídeo en pausa hasta tener colchón', (b) async {
      await b.abre(pelicula());
      expect(b.motor.ordenes, ['open pelicula.mkv @0s', 'pausa']);
      expect(b.capas(), ['prebufer']);
      b.motor.propiedades['demuxer-cache-duration'] = '8';
      // Sin mínimo de 1,5 s: basta con dos muestras.
      await b.avanza(_ms * 1100);
      expect(b.capas(), isEmpty);
      expect(b.motor.ordenes.last, 'play');
    });

    _enTelefono('tocar «Reproducir ahora» empieza ya', (b) async {
      await b.abre(pelicula());
      await b.t.tap(find.text('Reproducir ahora'));
      await b.asienta();
      expect(b.capas(), isEmpty);
      expect(b.motor.state.playing, isTrue);
    });

    _enTelefono('no hay pista «Mantén OK»', (b) async {
      await peliculaReproduciendo(b);
      expect(b.capas(), isEmpty);
    }, prefs: {'ok_hint_shown_count': 0});
  });

  _enTelefono('en pausa no aparece el panel de la TV', (b) async {
    await peliculaReproduciendo(b);
    b.motor.emitePlaying(false);
    await b.asienta();
    expect(b.capas(), isEmpty);
  });

  _enTelefono('el gesto «atrás» también pide confirmación', (b) async {
    await peliculaReproduciendo(b);
    await b.t.binding.handlePopRoute();
    await b.asienta();
    expect(b.capas(), ['aviso-salir']);
    await b.t.binding.handlePopRoute();
    await b.avanza(_ms * 700);
    expect(b.fuera, isTrue);
    expect(find.text('Pulsa atrás de nuevo para salir'), findsNothing,
        reason: 'el aviso se va con el reproductor');
  });

  _enTelefono('deslizar en vertical no cambia de canal', (b) async {
    await directoReproduciendo(b);
    await b.t.drag(find.byType(PlayerWidget), const Offset(0, -300));
    await b.avanza(_ms * 500);
    await b.t.drag(find.byType(PlayerWidget), const Offset(0, 300));
    await b.avanza(_ms * 500);
    expect(b.motor.ordenes, isEmpty);
    expect(PlayerState.currentContent?.name, 'Canal 1');
  });

  group('configuración de los controles táctiles', () {
    _enTelefono('película: valores por defecto', (b) async {
      await peliculaReproduciendo(b);
      final c = _controles(b);
      expect(c.displaySeekBar, isTrue);
      expect(c.brightnessGesture, isTrue);
      expect(c.volumeGesture, isTrue);
      expect(c.seekGesture, isTrue);
      expect(c.speedUpOnLongPress, isTrue);
      expect(c.seekOnDoubleTap, isTrue);
      expect(
          c.topButtonBar
              .map((w) => (w is Expanded ? w.child : w).runtimeType.toString()),
          [
            'BackButtonWidget',
            'VideoTitleWidget',
            'VideoInfoWidget',
            'VideoChannelSelectorWidget',
            'VideoNextEpisodeWidget',
            'VideoFavoriteWidget',
            'SleepTimerWidget',
            'VideoSettingsWidget',
          ]);
    });

    _enTelefono('las preferencias de gestos llegan a los controles', (b) async {
      await peliculaReproduciendo(b);
      final c = _controles(b);
      expect(c.brightnessGesture, isFalse);
      expect(c.volumeGesture, isFalse);
      expect(c.seekGesture, isFalse);
      expect(c.speedUpOnLongPress, isFalse);
      expect(c.seekOnDoubleTap, isFalse);
    }, prefs: {
      'brightness_gesture': false,
      'volume_gesture': false,
      'seek_gesture': false,
      'speed_up_on_long_press': false,
      'seek_on_double_tap': false,
    });

    _enTelefono('directo: sin barra de avance', (b) async {
      await directoReproduciendo(b);
      expect(_controles(b).displaySeekBar, isFalse);
    });
  });

  group('barra táctil', () {
    _enTelefono('la flecha sale a la primera, sin confirmar', (b) async {
      await peliculaReproduciendo(b);
      await _muestraBarra(b);
      await b.t.tap(find.byIcon(Icons.arrow_back_ios));
      await b.avanza(_ms * 400);
      expect(b.capas(), ['FUERA']);
    });

    _enTelefono('siguiente episodio; en el último desaparece', (b) async {
      await serieReproduciendo(b);
      await _muestraBarra(b);
      await b.t.tap(find.byIcon(Icons.skip_next));
      await b.asienta();
      expect(b.motor.ordenes, ['jump 3/3']);
      expect(find.byIcon(Icons.skip_next), findsNothing);
    });

    _enTelefono('ajustes e información se abren y se cierran con su X',
        (b) async {
      await peliculaReproduciendo(b);
      await _muestraBarra(b);
      await b.t.tap(find.byIcon(Icons.settings));
      await b.asienta();
      expect(b.capas(), contains('ajustes'));
      await b.t.tap(find.byIcon(Icons.close));
      await b.asienta();
      expect(b.capas(), isNot(contains('ajustes')));
      await b.t.tap(find.byIcon(Icons.info_outline));
      await b.asienta();
      expect(b.capas(), contains('info'));
      await b.t.tap(find.byIcon(Icons.close).last);
      await b.asienta();
      expect(b.capas(), isNot(contains('info')));
    });
  });

  group('aviso «Siguiente episodio»', () {
    Future<void> casiAcabado(PlayerBench b, {int ep = 0}) async {
      final e = episodios();
      await b.reproduce(e[ep], cola: e);
      b.motor.emitePosicion(const Duration(minutes: 59, seconds: 29));
      await b.asienta();
      expect(b.capas(), isEmpty, reason: 'faltan 31 s');
      b.motor.emitePosicion(const Duration(minutes: 59, seconds: 30));
      await b.asienta();
    }

    _enTelefono('sale a falta de 30 s y tocarlo salta', (b) async {
      await casiAcabado(b);
      expect(b.capas(), ['aviso-siguiente']);
      await b.t.tap(find.text('Siguiente episodio'));
      await b.asienta();
      expect(b.motor.ordenes, ['jump 2/3']);
      expect(b.capas(), isEmpty);
    });

    _enTelefono('la X lo descarta para ese episodio', (b) async {
      await casiAcabado(b);
      await b.t.tap(find.byIcon(Icons.close));
      await b.asienta();
      expect(b.capas(), isEmpty);
      b.motor.emitePosicion(const Duration(minutes: 59, seconds: 40));
      await b.asienta();
      expect(b.capas(), isEmpty);
      expect(b.motor.ordenes, isEmpty);
    });

    _enTelefono('en el último episodio no sale', (b) async {
      await casiAcabado(b, ep: 2);
      expect(b.capas(), isEmpty);
    });
  });

  testReproductor('en TV el aviso «Siguiente episodio» es el de la capa de mando',
      (b) async {
    final e = episodios();
    await b.reproduce(e[0],
        cola: e, posicion: const Duration(minutes: 59, seconds: 40));
    expect(b.capas(), ['aviso-nextEpisode(now)']);
  });
}
