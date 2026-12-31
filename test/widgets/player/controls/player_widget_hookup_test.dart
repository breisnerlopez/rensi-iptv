// El enganche en el PlayerWidget REAL, con el motor falso de caracterización:
// las teclas llegan a la capa, la capa manda en el motor, ATRÁS se entiende con
// la ruta y en el teléfono no aparece nada de esto.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit_video/media_kit_video.dart' show SubtitleView;
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_player_controls.dart';

import '../../../helpers/player/player_bench.dart';

const transport = ValueKey('player_layer_transport');
const options = ValueKey('player_layer_options');
const banner = ValueKey('player_live_banner');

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

  testReproductor('ATRÁS cierra la barra; sin barra, el aviso y la salida de siempre',
      (b) async {
    await b.reproduce(pelicula());
    await b.pulsa(Tecla.menu);
    expect(shows(b, options), isTrue);
    await b.pulsa(Tecla.atras);
    expect(shows(b, options), isFalse);
    expect(b.capas(), isNot(contains('aviso-salir')));
    await b.pulsa(Tecla.atras);
    expect(b.capas(), contains('aviso-salir'));
    await b.pulsa(Tecla.atras);
    expect(b.fuera, isTrue);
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
    expect(bottom(), base + 130);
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
