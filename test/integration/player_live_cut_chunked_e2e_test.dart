import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

void main() {
  preparaCortes();

  testWidgets('cierre limpio de un cuerpo a trozos (chunked): todavía es un fin '
      'de flujo, y la recarga queda medida en el registro', (t) async {
    final d = SeCorta(t, aTrozos: true);
    await d.abre();
    await ve(d, 16);
    final recargas = [
      for (final l in lineas('recarga ms='))
        int.parse(RegExp(r'ms=(\d+)').firstMatch(l)![1]!),
    ];
    debugPrint('TROZOS con=${d.peticiones} fines='
        '${lineas('fin_de_flujo').length} recargas_ms=$recargas'
        ' internas=${lineas('reconexion_interna').length}');
    expect(lineas('fin_de_flujo'), isNotEmpty);
    expect(recargas, isNotEmpty);
    expect(d.maxALaVez, 1);
    expect(d.error(), isFalse);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 120)));
}
