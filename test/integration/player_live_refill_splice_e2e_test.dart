import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/prefs/bufer_prefs.dart';

import 'live_burst_support.dart';
import 'live_cut_support.dart';
import 'player_e2e_support.dart';

// El caso medido en la TV: el proveedor corta con ~4 s de colchón y el empalme
// del relevo tarda 5 s. El colchón se vacía UNA vez; se rehace uno que cubre
// un empalme así, y los cortes siguientes (uno cada 20 s) ya no se ven.
void main() {
  preparaCortes();

  testWidgets('empalmes de 5 s con 4 s de colchón: un vaciado, se rehace, y los '
      'cortes siguientes no paran la imagen', (t) async {
    // Sin precarga, para quedarse con el colchón corto de la ráfaga.
    await liveStartSeconds.write(0);
    final d = ConRafaga(t, rafaga: 4);
    addTearDown(d.proveedor.para);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 2, 20);
    final inicial = await d.lee('demuxer-cache-duration');

    d.proveedor.tira(mudo: 5);
    await d.hasta(() => lineas('bufer rehacer espera_s').isNotEmpty, 15);
    expect(lineas('bufer rehacer espera_s'), hasLength(1));
    // Hasta que vuelve a verse.
    final parado = d.posicion;
    await d.hasta(() => d.posicion > parado + const Duration(seconds: 3), 20);
    final rehecho = await d.lee('demuxer-cache-duration');
    final espera = await d.lee('cache-pause-wait');

    var minimo = rehecho, paradas = 0, quieto = 0, cortes = 0;
    var antes = d.posicion;
    final reloj = Stopwatch()..start();
    while (reloj.elapsed.inSeconds < 100) {
      if (reloj.elapsed.inSeconds >= 10 + cortes * 20) {
        cortes++;
        d.proveedor.tira(mudo: 5);
      }
      await d.hasta(() => false, 1);
      final ahora = d.posicion;
      quieto = ahora - antes < const Duration(milliseconds: 300) ? quieto + 1 : 0;
      if (quieto == 1) paradas++;
      antes = ahora;
      final c = await d.lee('demuxer-cache-duration');
      if (c >= 0 && c < minimo) minimo = c;
    }
    debugPrint('RELLENO+EMPALME inicial=${inicial.toStringAsFixed(1)} '
        'rehecho=${rehecho.toStringAsFixed(1)} espera=$espera '
        'minimo=${minimo.toStringAsFixed(1)} paradas=$paradas '
        'cortes_despues=$cortes conexiones=${d.proveedor.conexiones}\n${[
      ...lineas('bufer rehacer'),
      ...lineas('aviso_conexion'),
      ...lineas('reapertura n='),
    ].join('\n')}');
    expect(cortes, 5);
    expect(espera, greaterThanOrEqualTo(6.5), reason: '1,3 × el empalme');
    expect(lineas('bufer rehacer espera_s'), hasLength(1),
        reason: 'ni un vaciado más');
    expect(paradas, 0);
    expect(minimo, greaterThan(0.3));
    expect(lineas('reapertura n='), isEmpty);
    expect(await d.lee('speed'), 1.0);
    expect(d.error(), isFalse);
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 260)));
}
