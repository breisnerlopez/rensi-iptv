import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/prefs/bufer_prefs.dart';
import 'package:rensi_iptv/repositories/prefs/retroceso_prefs.dart';

import 'live_burst_support.dart';
import 'live_cut_support.dart';
import 'player_e2e_support.dart';

// El ajuste «Búfer» es un tope: en directo puro el colchón es el de la ráfaga,
// y al pausar crece (se sigue recibiendo) hasta ese tope y ahí se queda. Al
// seguir, se ve con ese retraso y ese colchón, a 1,00×.
void main() {
  preparaCortes();

  testWidgets('al pausar, lo guardado por delante crece hasta el tope del '
      'búfer (30 s) y no más', (t) async {
    await liveShiftLevel.write(0); // sin retroceso: manda el tope del búfer
    await liveBufferSeconds.write(30);
    await liveStartSeconds.write(0); // sin precarga: solo la ráfaga
    final d = ConRafaga(t, rafaga: 6);
    addTearDown(d.proveedor.para);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 2, 20);
    final antes = await d.lee('demuxer-cache-duration');
    expect(antes, lessThan(7));

    await t.runAsync(() => d.sonido.motor!.pause());
    final niveles = <double>[];
    for (var i = 0; i < 8; i++) {
      await d.hasta(() => false, 5);
      niveles.add(await d.lee('demuxer-cache-duration'));
    }
    expect(lineas('aviso_conexion'), isEmpty, reason: 'una pausa no es un corte');
    await t.runAsync(() => d.sonido.motor!.play());
    final p0 = d.posicion;
    await d.hasta(() => d.posicion > p0 + const Duration(seconds: 8), 20);
    final despues = await d.lee('demuxer-cache-duration');
    debugPrint('PAUSA colchon antes=${antes.toStringAsFixed(1)} en pausa='
        '${niveles.map((n) => n.toStringAsFixed(0)).join(',')} '
        'al seguir=${despues.toStringAsFixed(1)}\n'
        '${lineas('bufer rehacer').join('\n')}');
    expect(niveles[2], greaterThan(antes + 10), reason: 'crece en pausa');
    // El tope: 30 s y el margen de lectura (5 s).
    expect(niveles.last, inInclusiveRange(29, 36.5));
    expect(niveles.last, closeTo(niveles[6], 1), reason: 'y ahí se queda');
    expect(d.posicion, greaterThan(p0 + const Duration(seconds: 8)));
    expect(despues, inInclusiveRange(28, 36.5), reason: 'se conserva al seguir');
    expect(await d.lee('speed'), 1.0);
    expect(lineas('bufer rehacer'), isEmpty);
    expect(d.error(), isFalse);
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 150)));
}
