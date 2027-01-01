import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/prefs/bufer_prefs.dart';

import 'live_cut_support.dart';
import 'live_burst_support.dart';
import 'player_e2e_support.dart';

// Con el libmpv de verdad: el colchón se gana viendo el canal un poco más
// despacio, una entrega lenta que el colchón cubre no se ve ni se avisa, y el
// aviso sale cuando de verdad se acaba. (Cómo se repone una conexión que el
// servidor cierra no es cosa de esta prueba.)
void main() {
  preparaCortes();

  testWidgets('colchón del directo: se gana sin parar, cubre cortes y avisa '
      'solo al acabarse', (tester) async {
    await liveBufferSeconds.write(15);
    final d = ConRafaga(tester, rafaga: 10.5);
    addTearDown(d.proveedor.para);
    await d.abre();
    final reloj = Stopwatch()..start();
    await d.hasta(() => d.posicion.inSeconds >= 1, 20);
    debugPrint('BUFER imagen a los ${reloj.elapsedMilliseconds} ms');
    expect(reloj.elapsed.inSeconds, lessThan(8),
        reason: 'arranca con la ráfaga, sin esperar a llenar el colchón');

    // 1. Por debajo del objetivo: más despacio, y el colchón crece.
    await d.hasta(() => lineas('ritmo 0.96').isNotEmpty, 20);
    expect(lineas('bufer objetivo=15'), hasLength(1));
    expect(lineas('ritmo 0.96'), hasLength(1));
    expect(await d.lee('speed'), closeTo(0.96, 0.001));
    final antes = await d.lee('demuxer-cache-duration');
    final p0 = d.posicion;
    final t0 = reloj.elapsed;
    await d.hasta(() => lineas('ritmo 1.00').isNotEmpty, 200);
    final ganando = (reloj.elapsed - t0).inMilliseconds / 1000;
    final visto = (d.posicion - p0).inMilliseconds / 1000;
    final despues = await d.lee('demuxer-cache-duration');
    debugPrint('BUFER de ${antes.toStringAsFixed(1)} a '
        '${despues.toStringAsFixed(1)} s en ${ganando.toStringAsFixed(0)} s; '
        'ritmo medido ${(visto / ganando).toStringAsFixed(3)}');
    expect(lineas('ritmo 1.00').single, contains('motivo=objetivo'));
    expect(despues, greaterThanOrEqualTo(14.5));
    expect(visto / ganando, closeTo(0.96, 0.02));
    expect(await d.lee('speed'), closeTo(1, 0.001));
    // Con la textura de las pruebas el motor no siempre da el contador (−1).
    expect(await d.lee('frame-drop-count'), lessThanOrEqualTo(0));
    expect(d.aviso(), isFalse);

    // 2. Entrega lenta: el colchón baja, la imagen sigue y no hay aviso.
    d.proveedor.ritmo = 0.3;
    final lento = d.posicion;
    await d.hasta(() => d.aviso(), 10);
    expect(d.aviso(), isFalse, reason: 'el colchón lo cubre');
    expect(d.posicion, greaterThan(lento + const Duration(seconds: 8)));
    expect(await d.lee('demuxer-cache-duration'), lessThan(despues - 4));
    expect(lineas('aviso_conexion'), isEmpty);

    // 3. Calla del todo: el aviso llega cuando quedan menos de 3 s.
    d.proveedor.ritmo = 0;
    await d.hasta(() => lineas('aviso_conexion').isNotEmpty || d.error(), 40);
    final aviso = lineas('aviso_conexion').first;
    debugPrint('BUFER $aviso');
    expect(aviso, contains('estado=si'));
    final quedaba = double.parse(
        RegExp(r'bufer=([\d.]+)').firstMatch(aviso)!.group(1)!);
    expect(quedaba, lessThan(3));
    await d.hasta(() => d.aviso() || d.error(), 10);
    expect(d.aviso(), isTrue);
    expect(d.error(), isFalse);

    // 4. Vuelve: se quita solo, sin pantalla de error.
    d.proveedor
      ..ritmo = 1
      ..empuja(10);
    await d.hasta(() => !d.aviso() || d.error(), 60);
    expect(d.error(), isFalse);
    expect(d.aviso(), isFalse);
    final volvio = d.posicion;
    await d.hasta(() => d.posicion > volvio + const Duration(seconds: 3), 15);
    expect(d.posicion, greaterThan(volvio + const Duration(seconds: 3)));
    expect(d.proveedor.maxALaVez, lessThanOrEqualTo(2));
    debugPrint('BUFER registro:\n${[
      ...lineas('bufer'),
      ...lineas('ritmo'),
      ...lineas('aviso_conexion'),
    ].join('\n')}');
    await disposePlayerCleanly(tester);
  }, timeout: const Timeout(Duration(seconds: 420)));
}
