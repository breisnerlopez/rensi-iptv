import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/prefs/bufer_prefs.dart';

import 'live_burst_support.dart';
import 'live_cut_support.dart';
import 'player_e2e_support.dart';

// Un proveedor a tirones (calla 3,5 s o 7 s cada 10 s y después manda de golpe
// lo atrasado) con una ráfaga inicial corta. A 1,00× el colchón no crece solo:
// tras el primer vaciado se rehace DE UNA VEZ un colchón que aguante la pausa
// más larga vista, y ya no hay más vaciados.
void main() {
  preparaCortes();

  testWidgets('proveedor a tirones: tras el primer vaciado se rehace un colchón '
      'que aguanta, y en 3 min no hay ninguno más', (t) async {
    // Sin precarga, para quedarse con el colchón corto de la ráfaga.
    await liveStartSeconds.write(0);
    final d = ConRafaga(t, rafaga: 5);
    addTearDown(d.proveedor.para);
    d.proveedor.tirones = const [3.5, 7];
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 1, 20);
    expect(d.error(), isFalse);

    // El tirón de 7 s no cabe en los ~5 s de la ráfaga: se vacía.
    var cargando = false;
    await d.hasta(() {
      cargando |= find.textContaining('Cargando').evaluate().isNotEmpty ||
          find.textContaining('Preparando').evaluate().isNotEmpty ||
          find.textContaining('Se perdió').evaluate().isNotEmpty;
      return lineas('bufer rehacer').isNotEmpty &&
          d.sonido.motor!.state.buffering == false &&
          lineas('bufer rehacer').isNotEmpty;
    }, 40);
    expect(lineas('bufer rehacer'), isNotEmpty);
    final primero = lineas('bufer rehacer').first;
    debugPrint('RELLENO $primero');
    // Rehecho: lo que dura la pausa larga y algo más.
    await d.hasta(() => false, 6);
    final rehecho = await d.lee('demuxer-cache-duration');
    final espera = await d.lee('cache-pause-wait');

    // Tres minutos más de tirones: ni un vaciado.
    final vaciados = lineas('bufer rehacer espera_s').length;
    var minimo = rehecho, paradas = 0, quieto = 0;
    var antes = d.posicion;
    final reloj = Stopwatch()..start();
    while (reloj.elapsed.inSeconds < 180) {
      await d.hasta(() => false, 1);
      final ahora = d.posicion;
      quieto = ahora - antes < const Duration(milliseconds: 300) ? quieto + 1 : 0;
      if (quieto == 1) paradas++;
      antes = ahora;
      final c = await d.lee('demuxer-cache-duration');
      if (c >= 0 && c < minimo) minimo = c;
    }
    debugPrint('RELLENO rehecho=${rehecho.toStringAsFixed(1)} s '
        'espera=${espera.toStringAsFixed(1)} minimo=${minimo.toStringAsFixed(1)} '
        'paradas=$paradas cargando_visible=$cargando\n${[
      ...lineas('bufer rehacer'),
      ...lineas('aviso_conexion'),
    ].join('\n')}');
    expect(espera, inInclusiveRange(9, 10), reason: '1,3 × la pausa de 7 s');
    expect(rehecho, greaterThan(7.5));
    expect(lineas('bufer rehacer espera_s'), hasLength(vaciados),
        reason: 'ni un vaciado más');
    expect(vaciados, lessThanOrEqualTo(2));
    expect(paradas, 0);
    expect(minimo, greaterThan(0.5));
    expect(await d.lee('speed'), 1.0);
    expect(d.error(), isFalse);
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 330)));
}
