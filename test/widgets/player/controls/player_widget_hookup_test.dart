// El enganche en el PlayerWidget REAL, con el motor falso de caracterización:
// las teclas llegan a la capa, la capa manda en el motor, ATRÁS se entiende con
// la ruta y en el teléfono no aparece nada de esto.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:media_kit_video/media_kit_video.dart' show SubtitleView;
import 'package:rensi_iptv/design/player_tokens.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/utils/audio_handler.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_player_controls.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_player_parts.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import '../../../helpers/player/player_bench.dart';

const transport = ValueKey('player_layer_transport');
const options = ValueKey('player_layer_options');
const banner = ValueKey('player_live_banner');

/// La misma respuesta nativa que consulta la app al arrancar.
Future<void> marcaTelevision(bool valor) async {
  const canal = MethodChannel('info.breisner.rensi.iptv/pip');
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  m.setMockMethodCallHandler(
      canal, (c) async => c.method == 'isTelevision' ? valor : null);
  await ResponsiveHelper.initTelevisionFlag();
}

void main() {
  setUpAll(PlayerBench.prepara);

  bool shows(PlayerBench b, Key k) => b.t.any(find.byKey(k));

  testReproductor('película: OK pausa con la barra y OK reanuda', (b) async {
    await b.reproduce(pelicula());
    await b.pulsa(Tecla.ok);
    expect(b.motor.state.playing, isFalse);
    expect(shows(b, transport), isTrue);
    expect(b.foco(), 'mando'); // el foco de Flutter no se mueve nunca
    await b.pulsa(Tecla.ok);
    expect(b.motor.state.playing, isTrue);
  });

  testReproductor('incógnito: se sabe fuera del reproductor hasta cerrarlo',
      (b) async {
    await b.reproduce(pelicula());
    b.t
        .widget<TvPlayerControls>(find.byType(TvPlayerControls))
        .controller
        .delegate
        .setIncognito(true);
    await b.asienta();
    expect(PlayerState.incognito.value, isTrue);
    await b.pulsa(Tecla.atras);
    expect(b.fuera, isTrue);
    await b.asienta();
    expect(PlayerState.incognito.value, isFalse);
  });

  testReproductor('película: tres DERECHA son un solo salto de 30 s', (b) async {
    await b.reproduce(pelicula());
    for (var i = 0; i < 3; i++) {
      await b.pulsa(Tecla.der);
    }
    await b.avanza(const Duration(milliseconds: 800));
    expect(b.motor.ordenes.where((o) => o.startsWith('seek')), ['seek 630s']);
    expect(b.motor.state.playing, isTrue);
  });

  testReproductor('película en pausa: saltar no la reanuda', (b) async {
    await b.reproduce(pelicula());
    await b.pulsa(Tecla.ok);
    await b.pulsa(Tecla.arriba);
    await b.pulsa(Tecla.der);
    await b.pulsa(Tecla.ok);
    await b.avanza(const Duration(seconds: 2));
    expect(b.motor.ordenes, contains('seek 610s'));
    expect(b.motor.state.playing, isFalse);
    expect(shows(b, transport), isTrue);
  });

  testReproductor('ATRÁS cierra la barra; con el vídeo limpio sale a la primera',
      (b) async {
    await b.reproduce(pelicula());
    await b.pulsa(Tecla.menu);
    expect(shows(b, options), isTrue);
    await b.pulsa(Tecla.atras);
    expect(shows(b, options), isFalse);
    // El «atrás» de ruta que mandan algunos sistemas por la misma pulsación.
    await b.t.binding.handlePopRoute();
    await b.asienta();
    expect(b.fuera, isFalse);
    await b.pulsa(Tecla.atras);
    expect(b.fuera, isTrue);
  });

  testReproductor('con «Confirmar al salir» hacen falta dos', (b) async {
    await UserPreferences.setPlayerExitConfirm(true);
    await b.reproduce(pelicula());
    await b.pulsa(Tecla.atras);
    expect(b.fuera, isFalse);
    expect(shows(b, const ValueKey('player_toast')), isTrue);
    await b.pulsa(Tecla.atras);
    expect(b.fuera, isTrue);
  });

  Future<void> falla(PlayerBench b) async {
    for (var i = 0; i < 14 && !b.capas().contains('error'); i++) {
      b.motor.emiteError('Decoder crashed');
      await b.avanza(const Duration(seconds: 6));
    }
    expect(b.capas(), contains('error'));
    b.motor.emitePlaying(false); // el motor informa de «parado» algo después
    await b.avanza(const Duration(seconds: 2));
  }

  testReproductor('tras un error, ATRÁS sale a la primera', (b) async {
    await b.reproduce(pelicula());
    await falla(b);
    await b.pulsa(Tecla.atras);
    expect(b.fuera, isTrue);
  });

  testReproductor('un canal caído no corta el zapping', (b) async {
    final cola = canales();
    await b.reproduce(cola[1], cola: cola);
    await falla(b);
    await b.pulsa(Tecla.izq);
    expect(find.byKey(const ValueKey('f:player:item_1')), findsOneWidget);
    await b.pulsa(Tecla.atras);
    expect(b.fuera, isFalse);
    b.motor.ordenes.clear();
    await b.pulsa(Tecla.canalMas);
    await b.avanza(const Duration(milliseconds: 400));
    expect(b.motor.ordenes.join(' '), contains('canal3.ts'));
    await b.asienta();
    expect(b.capas(), isNot(contains('error')));
    // Y el mando vuelve a mandar en el vídeo.
    await b.pulsa(Tecla.menu);
    expect(shows(b, options), isTrue);
  });

  testReproductor('«Preparando…»: solo OK (reproducir ya) y ATRÁS (salir)',
      (b) async {
    await b.abre(pelicula());
    expect(b.capas(), contains('prebufer'));
    b.motor.ordenes.clear();
    await b.pulsa(Tecla.menu);
    await b.pulsa(Tecla.der);
    expect(b.motor.ordenes, isEmpty);
    expect(shows(b, options), isFalse);
    await b.pulsa(Tecla.ok);
    expect(b.capas(), isNot(contains('prebufer')));
    expect(b.motor.ordenes, ['play']);
    await b.pulsa(Tecla.menu);
    expect(shows(b, options), isTrue);
  });

  testReproductor('«Preparando…» en directo: ARRIBA ya cambia de canal',
      (b) async {
    final c = canales();
    await b.abre(c[0], cola: c);
    expect(b.foco(), 'Reproducir ahora');
    await b.pulsa(Tecla.arriba);
    await b.avanza(const Duration(milliseconds: 400));
    expect(PlayerState.currentContent?.name, 'Canal 2');
    await b.pulsa(Tecla.canalMas);
    await b.avanza(const Duration(milliseconds: 400));
    expect(PlayerState.currentContent?.name, 'Canal 3');
  });

  testReproductor('«Preparando…»: ATRÁS sale a la primera', (b) async {
    await b.abre(pelicula());
    await b.pulsa(Tecla.atras);
    expect(b.fuera, isTrue);
  });

  testReproductor('serie: al pasar sola al siguiente no queda la barra',
      (b) async {
    final cola = episodios();
    await b.reproduce(cola[0], cola: cola);
    b.motor.emiteCompletado(true);
    await b.asienta();
    b.motor.avanzaSolo(1);
    await b.asienta();
    expect(shows(b, transport), isFalse);
    await b.avanza(const Duration(seconds: 12));
    expect(shows(b, transport), isFalse);
  });

  testReproductor('directo en pausa: OK vuelve al directo', (b) async {
    final cola = canales();
    await b.reproduce(cola[1], cola: cola);
    await b.motor.pause(); // temporizador, móvil…
    await b.avanza(const Duration(seconds: 1));
    expect(find.textContaining('OK para volver'), findsOneWidget);
    b.motor.ordenes.clear();
    await b.pulsa(Tecla.ok);
    expect(b.motor.ordenes.join(' '), contains('open canal2.ts'));
    expect(b.motor.state.playing, isTrue);
  });

  Future<void> estados(PlayerBench b, List<AppLifecycleState> es) async {
    for (final e in es) {
      b.t.binding.handleAppLifecycleStateChanged(e);
      await b.asienta();
    }
  }

  const fuera = [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ];
  const vuelta = [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ];

  testReproductor('INICIO pausa la película y al volver sigue', (b) async {
    await b.reproduce(pelicula());
    await estados(b, fuera);
    expect(b.motor.state.playing, isFalse);
    await estados(b, vuelta);
    expect(b.motor.state.playing, isTrue);
  });

  testReproductor('INICIO con la película ya en pausa: al volver sigue en pausa',
      (b) async {
    await b.reproduce(pelicula());
    await b.pulsa(Tecla.ok);
    await estados(b, fuera);
    await estados(b, vuelta);
    expect(b.motor.state.playing, isFalse);
  });

  testReproductor('INICIO mientras carga: tampoco suena detrás', (b) async {
    await b.abre(pelicula());
    await estados(b, fuera);
    await b.motor.play();
    await b.asienta();
    expect(b.motor.state.playing, isFalse);
    await estados(b, vuelta);
    expect(b.motor.state.playing, isTrue);
  });

  testReproductor('INICIO en directo: al volver, el directo se reabre en su borde',
      (b) async {
    final cola = canales();
    await b.reproduce(cola[1], cola: cola);
    b.motor.ordenes.clear();
    await estados(b, fuera);
    expect(b.motor.ordenes, ['stop'], reason: 'suelta la conexión');
    expect(b.motor.state.playing, isFalse);
    await b.avanza(const Duration(minutes: 2));
    expect(b.motor.ordenes, ['stop'], reason: 'nadie lo reabre detrás');
    await estados(b, vuelta);
    expect(b.motor.ordenes.join(' '), contains('open canal2.ts'));
    expect(b.motor.state.playing, isTrue);
  });

  testReproductor('directo detrás: ni la red ni un reintento lo reabren', (
    b,
  ) async {
    final cola = canales();
    await b.reproduce(cola[1], cola: cola);
    b.motor.emiteError('Failed to open http://panel.invalid/canal2.ts.');
    await b.asienta(); // reintento a 1 s
    b.motor.ordenes.clear();
    await estados(b, fuera);
    await b.avanza(const Duration(seconds: 40));
    await b.cambiaRed('none');
    await b.avanza(const Duration(seconds: 2));
    await b.cambiaRed('wifi');
    await b.avanza(const Duration(seconds: 40));
    expect(b.motor.ordenes, ['stop']);
    await estados(b, vuelta);
    expect(b.motor.ordenes[1], startsWith('open canal2.ts'));
    expect(b.motor.state.playing, isTrue);
  });

  testReproductor('película con un reintento pendiente: se reabre al volver', (
    b,
  ) async {
    await b.reproduce(pelicula());
    b.motor.emiteError('Failed to open http://panel.invalid/pelicula.mkv.');
    await b.asienta();
    b.motor.ordenes.clear();
    await estados(b, fuera);
    await b.avanza(const Duration(seconds: 40));
    expect(b.motor.ordenes, ['pausa']);
    await estados(b, vuelta);
    expect(b.motor.ordenes.last, 'open pelicula.mkv @600s');
  });

  testReproductor('INICIO mientras carga el directo: para, no pausa', (b) async {
    final cola = canales();
    b.motor.cargaSolo = false;
    await b.abre(cola[1], cola: cola);
    b.motor.ordenes.clear();
    await estados(b, fuera);
    expect(b.motor.ordenes, ['stop']);
    b.motor.cargaSolo = true;
    await estados(b, vuelta);
    expect(b.motor.ordenes[1], startsWith('open canal2.ts'));
  });

  // Al apagar la TV el sistema pausa antes de que la app pase detrás: en
  // pausa seguía con la conexión del proveedor abierta y llenando el colchón.
  testReproductor(
      'directo que pausó el sistema (foco o salida de audio, al apagar): '
      'INICIO lo para ya y al volver se reabre en su borde', (b) async {
    final cola = canales();
    await b.reproduce(cola[1], cola: cola);
    await GetIt.instance<MyAudioHandler>().pause();
    await b.asienta();
    b.motor.ordenes.clear();
    await estados(b, fuera);
    expect(b.motor.ordenes, ['stop'], reason: 'suelta la conexión');
    await b.avanza(const Duration(minutes: 2));
    expect(b.motor.ordenes, ['stop'], reason: 'nadie lo reabre detrás');
    await estados(b, vuelta);
    expect(b.motor.ordenes[1], startsWith('open canal2.ts'));
    expect(b.motor.state.playing, isTrue);
  });

  testReproductor(
      'directo pausado por el usuario: INICIO no lo para si vuelve antes de '
      '90 s, aunque después lo pause también el sistema', (b) async {
    final cola = canales();
    await b.reproduce(cola[1], cola: cola);
    await b.motor.pause();
    await b.asienta();
    await GetIt.instance<MyAudioHandler>().pause();
    await b.asienta();
    b.motor.ordenes.clear();
    await estados(b, fuera);
    await b.avanza(const Duration(seconds: 80));
    await estados(b, vuelta);
    expect(b.motor.ordenes, ['pausa']);
    await b.avanza(const Duration(minutes: 3));
    expect(b.motor.ordenes, ['pausa'], reason: 'el plazo murió al volver');
  });

  testReproductor(
      'directo pausado por el usuario y 90 s detrás: suelta la conexión y al '
      'volver se reabre en su borde', (b) async {
    final cola = canales();
    await b.reproduce(cola[1], cola: cola);
    await b.motor.pause();
    await b.asienta();
    b.motor.ordenes.clear();
    await estados(b, fuera);
    await b.avanza(const Duration(seconds: 89));
    expect(b.motor.ordenes, ['pausa']);
    await b.avanza(const Duration(seconds: 2));
    expect(b.motor.ordenes, ['pausa', 'stop']);
    await b.avanza(const Duration(minutes: 5));
    expect(b.motor.ordenes, ['pausa', 'stop'], reason: 'nadie lo reabre detrás');
    await estados(b, vuelta);
    expect(b.motor.ordenes[2], startsWith('open canal2.ts'));
    expect(b.motor.state.playing, isTrue);
  });

  testReproductor(
      'directo pausado por el usuario y la TV se apaga (pantalla apagada): '
      'no hay plazo, lo para ya', (b) async {
    final m = b.t.binding.defaultBinaryMessenger;
    const pip = MethodChannel('info.breisner.rensi.iptv/pip');
    m.setMockMethodCallHandler(pip,
        (c) async => c.method == 'isTelevision' || c.method == 'isScreenOff');
    addTearDown(() => m.setMockMethodCallHandler(pip, null));
    final cola = canales();
    await b.reproduce(cola[1], cola: cola);
    await b.motor.pause();
    await b.asienta();
    b.motor.ordenes.clear();
    await estados(b, fuera);
    expect(b.motor.ordenes, ['stop']);
    await estados(b, vuelta);
    expect(b.motor.ordenes[1], startsWith('open canal2.ts'));
  });

  testReproductor('directo con la pantalla de error: INICIO no lo reabre al volver',
      (b) async {
    final cola = canales();
    await b.reproduce(cola[1], cola: cola);
    b.motor.emiteError('Decoder crashed');
    await b.asienta();
    expect(find.byType(PlayerWidget), findsOneWidget);
    final error =
        (b.t.state(find.byType(PlayerWidget)) as dynamic).hasError as bool;
    expect(error, isTrue);
    b.motor.ordenes.clear();
    await estados(b, fuera);
    await estados(b, vuelta);
    expect(b.motor.ordenes.where((o) => o.startsWith('open')), isEmpty);
  });

  for (final receptor in [false, true]) {
    testReproductor(
        'lo de debajo no se queda con el foco ni con las teclas'
        '${receptor ? ' (receptor)' : ''}', (b) async {
      b.receptor = receptor;
      await b.abre(pelicula());
      final inicio = find.text('INICIO', skipOffstage: false);
      final nodo = Focus.of(b.t.element(inicio));
      // Durante «Preparando…» y con el vídeo en marcha.
      for (final prepara in [true, false]) {
        if (!prepara) await b.quitaPrebufer();
        final antes = FocusManager.instance.primaryFocus;
        nodo.requestFocus();
        await b.t.idle();
        expect(FocusManager.instance.primaryFocus, same(antes),
            reason: 'antes de que llegue ninguna tecla');
        await b.asienta();
        expect(nodo.hasFocus, isFalse);
      }
      b.motor.arranca();
      await b.asienta();
      nodo.requestFocus();
      await b.pulsa(Tecla.ok);
      expect(find.byType(PlayerWidget, skipOffstage: false), findsOneWidget);
      expect(b.motor.state.playing, isFalse, reason: 'OK pausa el vídeo');
    });
  }

  testReproductor('una película va sola aunque llegue con su categoría', (
    b,
  ) async {
    final otra = ContentItem('99', 'Otra', '', ContentType.vod,
        overrideUrl: 'http://127.0.0.1:1/99.mp4');
    await b.reproduce(pelicula(), cola: [pelicula(), otra]);
    expect(PlayerState.queue, hasLength(1));
    await b.pulsa(Tecla.ok); // pausa
    expect(find.text('Siguiente episodio'), findsNothing);
    // MENU: opciones con el foco puesto, no la lista de la categoría.
    await b.pulsa(Tecla.menu);
    expect(b.capas().where((c) => c.startsWith('lista')), isEmpty);
    expect(b.controlesTv!.controller.focusId, isNotEmpty);
  });

  testReproductor('bajo el PIN de la app no suena ni se reabre nada', (b) async {
    addTearDown(() {
      AppLock.detach();
      b.t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    await b.abre(pelicula());
    AppLock.attach(() async => AppLock.set(true));
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      if (s == AppLifecycleState.resumed) unawaited(AppLock.check());
      b.t.binding.handleAppLifecycleStateChanged(s);
      await b.asienta();
    }
    b.motor.ordenes.clear();
    // «Preparando…» termina con el PIN en pantalla.
    await b.quitaPrebufer();
    expect(b.motor.ordenes.where((o) => o.startsWith('play')), isEmpty);
    expect(b.motor.ordenes.where((o) => o.startsWith('open')), isEmpty);
    AppLock.set(false);
    await b.asienta();
    expect(b.motor.state.playing, isTrue);
  });

  testReproductor('en pausa, la red que vuelve bajo el PIN no reabre', (
    b,
  ) async {
    addTearDown(() {
      AppLock.detach();
      b.t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    await b.reproduce(pelicula());
    b.motor.emitePlaying(false);
    await b.asienta();
    AppLock.attach(() async => AppLock.set(true));
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      if (s == AppLifecycleState.resumed) unawaited(AppLock.check());
      b.t.binding.handleAppLifecycleStateChanged(s);
      await b.asienta();
    }
    b.motor.ordenes.clear();
    for (final red in ['wifi', 'none', 'wifi']) {
      await b.cambiaRed(red);
      await b.avanza(const Duration(seconds: 3));
    }
    expect(b.motor.ordenes, isEmpty);
    AppLock.set(false);
    await b.asienta();
    expect(b.motor.ordenes.where((o) => o.startsWith('open')), hasLength(1));
  });

  testReproductor('un ATRÁS sale también mientras se prepara', (b) async {
    await b.abre(pelicula(), esperaCarga: false);
    await b.pulsa(Tecla.atras);
    await b.avanza(const Duration(milliseconds: 600));
    expect(b.fuera, isTrue);
    expect(find.byType(SnackBar), findsNothing);
  });

  testReproductor('la pista de teclas espera al vídeo y no usa emoji', (
    b,
  ) async {
    await UserPreferences.setOkHintShownCount(0);
    await b.abre(pelicula());
    expect(b.capas(), isNot(contains('pista-ok')));
    await b.quitaPrebufer();
    expect(b.capas(), contains('pista-ok'));
    final pista = b.t.widget<Text>(find.descendant(
        of: find.byType(TvKeyText), matching: find.byType(Text)));
    expect(pista.textSpan!.toPlainText(includePlaceholders: false),
        'OK pausa ·   saltar ·  audio y subtítulos');
  });

  testReproductor('volver a abrir algo visto no le quita el visto', (b) async {
    final p = pelicula();
    await b.reproduce(p, posicion: const Duration(minutes: 59));
    await b.avanza(const Duration(seconds: 6));
    expect((await b.historial(p))!.watchedAt, isNotNull);
    b.motor.emitePosicion(const Duration(seconds: 40));
    await b.avanza(const Duration(seconds: 25));
    final h = (await b.historial(p))!;
    expect(h.watchDuration, const Duration(seconds: 40));
    expect(h.isWatched, isTrue);
    expect(resumableFrom([h]), isEmpty);
  });

  testReproductor('si la app tarda en saber que está en una TV, los controles aparecen',
      (b) async {
    await b.reproduce(pelicula());
    expect(find.byType(TvPlayerControls), findsNothing);
    await marcaTelevision(true);
    await b.pulsa(Tecla.arriba);
    expect(find.byType(TvPlayerControls), findsOneWidget);
    expect(shows(b, transport), isTrue);
    await marcaTelevision(false);
  }, tv: false);

  testReproductor('el receptor de casting sigue sonando con INICIO', (b) async {
    b.receptor = true;
    await b.reproduce(pelicula());
    await estados(b, fuera);
    expect(b.motor.state.playing, isTrue);
  });

  testReproductor('un «atrás» de ruta sin tecla también cierra la capa', (b) async {
    await b.reproduce(pelicula());
    await b.pulsa(Tecla.menu);
    await b.t.binding.handlePopRoute();
    await b.asienta();
    expect(shows(b, options), isFalse);
    expect(b.fuera, isFalse);
  });

  testReproductor('serie: CH▲ pasa al siguiente episodio', (b) async {
    final cola = episodios();
    await b.reproduce(cola[1], cola: cola);
    await b.pulsa(Tecla.canalMas);
    expect(b.motor.ordenes, contains('jump 3/3'));
  });

  testReproductor('directo: ARRIBA sintoniza el siguiente y enseña el canal',
      (b) async {
    final cola = canales();
    await b.reproduce(cola[1], cola: cola);
    await b.pulsa(Tecla.arriba);
    expect(shows(b, banner), isTrue);
    await b.avanza(const Duration(milliseconds: 400));
    expect(b.motor.ordenes.join(' '), contains('canal3.ts'));
  });

  testReproductor('directo: IZQUIERDA abre la lista en el canal que se ve',
      (b) async {
    final cola = canales();
    await b.reproduce(cola[1], cola: cola);
    await b.pulsa(Tecla.izq);
    final row = find.byKey(const ValueKey('f:player:item_1'));
    expect(row, findsOneWidget);
    // La lista antigua no se monta a la vez.
    expect(find.text('2 / 3'), findsOneWidget);
    await b.pulsa(Tecla.abajo);
    await b.pulsa(Tecla.ok);
    expect(b.motor.ordenes.join(' '), contains('canal3.ts'));
  });

  testReproductor('el evento de la lista abre el selector, no la lista antigua',
      (b) async {
    final cola = episodios();
    await b.reproduce(cola[1], cola: cola);
    await b.emite('toggle_channel_list', true);
    expect(find.byKey(const ValueKey('f:player:item_1')), findsOneWidget);
    expect(PlayerState.showChannelList, isFalse);
    await b.pulsa(Tecla.atras);
    expect(find.byKey(const ValueKey('f:player:item_1')), findsNothing);
    expect(b.fuera, isFalse);
  });

  testReproductor('los subtítulos suben con la barra y vuelven a su sitio',
      (b) async {
    await b.reproduce(pelicula());
    double bottom() => b.t
        .widget<AnimatedContainer>(find.descendant(
            of: find.byType(SubtitleView),
            matching: find.byType(AnimatedContainer)))
        .padding!
        .resolve(TextDirection.ltr)
        .bottom;
    final base = bottom();
    await b.pulsa(Tecla.arriba);
    // Por encima del velo inferior (240 dp), no dentro de él.
    expect(bottom(), base + 245);
    expect(245, greaterThan(PlayerTokens.bottomScrimHeight));
    await b.pulsa(Tecla.atras);
    expect(bottom(), base);
  });

  testReproductor('teléfono: ni la capa ni sus teclas', (b) async {
    await b.reproduce(pelicula());
    expect(find.byType(TvPlayerControls), findsNothing);
    await b.pulsa(Tecla.arriba);
    expect(shows(b, transport), isFalse);
  }, tv: false);
}
