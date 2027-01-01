import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

void main() {
  preparaCortes();

  testWidgets('el servidor cierra la conexión cada 6 s: el canal sigue en el '
      'mismo flujo, sin fin ni recarga, y con una conexión a la vez', (t) async {
    final d = SeCorta(t);
    await d.abre();
    final minima = await ve(d, 20);
    debugPrint('CORTES con=${d.peticiones} minima=${minima.inMilliseconds}'
        ' pos=${d.posicion.inMilliseconds}'
        ' internas=${lineas('reconexion_interna').length}'
        ' fines=${lineas('fin_de_flujo').length}');
    expect(d.peticiones, greaterThanOrEqualTo(3));
    expect(d.maxALaVez, 1);
    expect(lineas('fin_de_flujo'), isEmpty);
    expect(lineas('reapertura'), isEmpty);
    expect(lineas('reconexion_interna'), isNotEmpty);
    expect(minima, greaterThanOrEqualTo(const Duration(seconds: 5)));
    expect(d.posicion, greaterThan(const Duration(seconds: 20)));
    expect(d.error(), isFalse);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 120)));
}
