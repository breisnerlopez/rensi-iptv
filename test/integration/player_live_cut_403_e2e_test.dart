import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

void main() {
  preparaCortes();

  testWidgets('si al cerrar el servidor pasa a contestar 403, no se insiste en '
      'bucle', (t) async {
    final d = SeCorta(t, luego: HttpStatus.forbidden);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 3, 20);
    await d.hasta(() => d.error(), 60);
    final alParar = d.peticiones;
    debugPrint('403 con=$alParar error=${d.error()}'
        ' internas=${lineas('reconexion_interna').length}');
    expect(d.error(), isTrue);
    expect(alParar, lessThanOrEqualTo(12));
    await d.hasta(() => false, 8);
    expect(d.peticiones, alParar, reason: 'parado, ya no pide más');
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 150)));
}
