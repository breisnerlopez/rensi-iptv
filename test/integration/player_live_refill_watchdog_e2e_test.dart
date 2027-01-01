import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/prefs/bufer_prefs.dart';

import 'live_burst_support.dart';
import 'live_cut_support.dart';
import 'player_e2e_support.dart';

// Una pausa larga del proveedor (13 s) que no manda lo atrasado al volver: la
// imagen está parada esos 13 s y los ~10 s de rehacer el colchón. Son más de
// los 20 s del vigilante de recarga, pero el canal está sano: no se recarga.
void main() {
  preparaCortes();

  testWidgets('rehacer el colchón tras una pausa larga no dispara la recarga '
      'de los 20 s', (t) async {
    await liveStartSeconds.write(0);
    final d = ConRafaga(t, rafaga: 3);
    addTearDown(d.proveedor.para);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 1, 20);
    d.proveedor.ritmo = 0;
    await d.hasta(() => lineas('bufer rehacer espera_s').isNotEmpty, 10);
    await d.hasta(() => false, 11);
    d.proveedor.ritmo = 1; // vuelve a tiempo real, sin mandar lo atrasado
    final parado = d.posicion;
    final reloj = Stopwatch()..start();
    await d.hasta(() => d.posicion > parado + const Duration(seconds: 2), 30);
    final tardo = reloj.elapsed.inMilliseconds / 1000;
    await d.hasta(() => false, 6);
    final colchon = await d.lee('demuxer-cache-duration');
    debugPrint('RELLENO+VIGILANTE vuelve a verse a los '
        '${tardo.toStringAsFixed(1)} s de volver la emisión, colchon='
        '${colchon.toStringAsFixed(1)}\n${[
      ...lineas('bufer rehacer'),
      ...lineas('reapertura'),
      ...lineas('aviso_conexion'),
    ].join('\n')}');
    expect(d.posicion, greaterThan(parado + const Duration(seconds: 2)));
    expect(lineas('reapertura n='), isEmpty, reason: 'el canal estaba sano');
    expect(lineas('fin_de_flujo'), isEmpty);
    expect(colchon, greaterThan(8), reason: 'rehecho de una vez');
    expect(tardo, lessThan(14), reason: 'lo pedido (10 s) y poco más');
    expect(d.error(), isFalse);
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 150)));
}
