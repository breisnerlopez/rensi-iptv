// El enganche en el PlayerWidget REAL, con el motor falso de caracterización:
// las teclas llegan a la capa, la capa manda en el motor, ATRÁS se entiende con
// la ruta y en el teléfono no aparece nada de esto.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit_video/media_kit_video.dart' show SubtitleView;
import 'package:rensi_iptv/design/player_tokens.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_player_controls.dart';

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
    await estados(b, fuera);
    expect(b.motor.state.playing, isFalse);
    b.motor.ordenes.clear();
    await estados(b, vuelta);
    expect(b.motor.ordenes.join(' '), contains('open canal2.ts'));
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
