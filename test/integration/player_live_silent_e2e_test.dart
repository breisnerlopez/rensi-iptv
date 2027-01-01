import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/live_reconnect.dart';

import 'live_burst_support.dart';
import 'live_cut_support.dart';
import 'player_e2e_support.dart';

// Con el libmpv de verdad: el servidor deja de mandar SIN cerrar. Muchas
// cuentas son de una sola conexión: mientras dure, nunca puede haber dos
// abiertas. Al volver el servidor vuelve la imagen sin tocar nada.
void main() {
  preparaCortes();

  testWidgets('el servidor calla: nunca dos conexiones, y vuelve solo',
      (tester) async {
    // Para medir cómo era: --dart-define=RECONEXION=reconnect=1,…
    const antes = String.fromEnvironment('RECONEXION');
    if (antes.isNotEmpty) LiveReconnect.options = antes;
    final d = ConRafaga(tester, rafaga: 12);
    addTearDown(d.proveedor.para);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 3, 20);
    expect(d.proveedor.maxALaVez, 1);

    d.proveedor.ritmo = 0;
    final callado = d.posicion;
    // Pasado medio minuto: se acaba lo recibido y los reintentos van de uno en
    // uno.
    await d.hasta(() => d.error(), 45);
    debugPrint('CALLA visto ${(d.posicion - callado).inSeconds} s más; '
        '${d.proveedor.conexiones} conexiones, '
        'máximo a la vez ${d.proveedor.maxALaVez}');
    expect(d.error(), isFalse, reason: 'callar no es un rechazo');
    expect(d.proveedor.conexiones, greaterThan(1), reason: 'sigue probando');
    expect(d.proveedor.maxALaVez, 1, reason: 'nunca dos conexiones');

    d.proveedor
      ..ritmo = 1
      ..empuja(10);
    final vuelta = Stopwatch()..start();
    final parada = d.posicion;
    await d.hasta(
        () => (!d.aviso() && d.posicion > parada) || d.error(), 60);
    debugPrint('CALLA vuelve a los ${vuelta.elapsed.inSeconds} s');
    expect(d.error(), isFalse);
    expect(d.aviso(), isFalse);
    expect(vuelta.elapsed.inSeconds, lessThanOrEqualTo(22));
    expect(d.proveedor.maxALaVez, 1);
    await disposePlayerCleanly(tester);
  }, timeout: const Timeout(Duration(seconds: 300)));
}
