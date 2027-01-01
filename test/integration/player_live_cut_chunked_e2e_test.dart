import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

void main() {
  preparaCortes();

  testWidgets('cierre limpio de un cuerpo a trozos (chunked): con el relevo '
      'tampoco es un fin de flujo', (t) async {
    final d = SeCorta(t, aTrozos: true);
    await d.abre();
    final minima = await ve(d, 16);
    debugPrint('TROZOS con=${d.peticiones} fines='
        '${lineas('fin_de_flujo').length}'
        ' empalmes=${lineas('relevo empalme').length}');
    expect(d.peticiones, greaterThanOrEqualTo(3));
    expect(lineas('fin_de_flujo'), isEmpty);
    expect(lineas('relevo empalme'), isNotEmpty);
    expect(minima, greaterThanOrEqualTo(const Duration(seconds: 5)));
    expect(d.maxALaVez, 1);
    expect(d.error(), isFalse);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 120)));
}
