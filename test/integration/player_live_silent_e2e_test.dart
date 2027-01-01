import 'package:flutter_test/flutter_test.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

void main() {
  preparaCortes();

  testWidgets('el servidor calla sin cerrar: se recarga como siempre, y nunca '
      'hay dos conexiones a la vez', (t) async {
    final d = SeCalla(t);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 4, 20);
    await d.hasta(() => d.peticiones >= 2, 25);
    await d.hasta(() => d.posicion.inSeconds >= 3 && d.aLaVez == 1, 20);
    await d.hasta(() => false, 8);
    // ignore: avoid_print
    print('CALLA con=${d.peticiones} max_a_la_vez=${d.maxALaVez}'
        ' silencios=${lineas('silencio').length}'
        ' internas=${lineas('reconexion_interna n=').length}'
        ' pos=${d.posicion.inMilliseconds} error=${d.error()}');
    expect(d.maxALaVez, 1);
    expect(d.peticiones, 2);
    expect(lineas('silencio'), hasLength(1));
    expect(lineas('reconexion_interna n='), isEmpty);
    expect(d.error(), isFalse);
    expect(d.posicion.inSeconds, greaterThanOrEqualTo(3));
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 120)));
}
