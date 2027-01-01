import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/services/event_bus.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

class _TresCanales extends Proveedor {
  _TresCanales(super.tester) : super(corte: 60, rafaga: 6);

  @override
  ContentItem contenido(String base) => liveItem('$base/u/p/1', 'Uno');

  @override
  List<ContentItem> cola(ContentItem item, String base) => [
        item,
        liveItem('$base/u/p/2', 'Dos'),
        liveItem('$base/u/p/3', 'Tres'),
      ];
}

void main() {
  preparaCortes();

  testWidgets('zapeo A→B→C por el relevo: antes de abrir un canal se cierra el '
      'anterior; nunca hay dos conexiones con el proveedor', (t) async {
    final d = _TresCanales(t);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 2, 20);
    for (final n in [1, 2]) {
      EventBus().emit('player_content_item_index_changed', n);
      await d.hasta(() => d.peticiones > n, 15);
      // Sin esperar a que se vea: la siguiente pulsación llega enseguida.
      await d.hasta(() => false, n == 1 ? 1 : 4);
    }
    // ignore: avoid_print
    print('ZAPEO con=${d.peticiones} max_a_la_vez=${d.maxALaVez}'
        ' pos=${d.posicion.inMilliseconds} error=${d.error()}');
    expect(d.peticiones, 3);
    expect(d.maxALaVez, 1);
    expect(d.error(), isFalse);
    expect(d.posicion.inSeconds, greaterThanOrEqualTo(1));
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 120)));
}
