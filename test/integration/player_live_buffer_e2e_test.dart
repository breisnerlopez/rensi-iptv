import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/prefs/bufer_prefs.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';

import 'live_cut_support.dart';
import 'live_burst_support.dart';
import 'player_e2e_support.dart';

// Con el libmpv de verdad: el directo va siempre a 1,00× con el colchón que
// deja la ráfaga, una entrega lenta que el colchón cubre no se ve ni se avisa, y el
// aviso sale cuando de verdad se acaba. (Cómo se repone una conexión que el
// servidor cierra no es cosa de esta prueba.)
void main() {
  preparaCortes();

  testWidgets('colchón del directo: a 1,00× siempre, cubre cortes y avisa '
      'solo al acabarse', (tester) async {
    await liveBufferSeconds.write(30);
    // La velocidad recordada de una película no es cosa del directo.
    await UserPreferences.setPlaybackSpeed(1.25);
    final d = ConRafaga(tester, rafaga: 26);
    addTearDown(d.proveedor.para);
    await d.abre();
    final reloj = Stopwatch()..start();
    await d.hasta(() => d.posicion.inSeconds >= 1, 20);
    debugPrint('BUFER imagen a los ${reloj.elapsedMilliseconds} ms');
    expect(reloj.elapsed.inSeconds, lessThan(8),
        reason: 'arranca con la ráfaga, sin esperar a llenar el colchón');

    // 1. A 1,00× siempre: el colchón es el que dejó la ráfaga, ni se gana ni
    // se toca el ritmo para ganarlo.
    await d.hasta(() => lineas('bufer tope=30').isNotEmpty, 20);
    expect(lineas('bufer tope=30').single, contains('ritmo=1.00'));
    final antes = await d.lee('demuxer-cache-duration');
    final p0 = d.posicion;
    final t0 = reloj.elapsed;
    var ritmos = <double>{};
    for (var i = 0; i < 15; i++) {
      await d.hasta(() => false, 2);
      ritmos.add(await d.lee('speed'));
    }
    final rato = (reloj.elapsed - t0).inMilliseconds / 1000;
    final visto = (d.posicion - p0).inMilliseconds / 1000;
    final despues = await d.lee('demuxer-cache-duration');
    debugPrint('BUFER de ${antes.toStringAsFixed(1)} a '
        '${despues.toStringAsFixed(1)} s en ${rato.toStringAsFixed(0)} s; '
        'ritmo medido ${(visto / rato).toStringAsFixed(3)} speed=$ritmos');
    expect(ritmos, {1.0}, reason: 'nadie toca `speed` en directo');
    expect(d.sonido.motor!.state.rate, 1.0,
        reason: 'un canal no hereda la velocidad de cine y series');
    expect(await UserPreferences.getPlaybackSpeed(), 1.25,
        reason: 'la de cine y series se conserva');
    expect(lineas('ritmo '), isEmpty, reason: 'no hay control de ritmo');
    expect(visto / rato, closeTo(1, 0.02));
    expect(despues, closeTo(antes, 1.5), reason: 'el de la ráfaga');
    expect(despues, greaterThan(20));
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
    await d.hasta(() => lineas('aviso_conexion').isNotEmpty || d.error(), 60);
    final aviso = lineas('aviso_conexion').first;
    debugPrint('BUFER $aviso');
    expect(aviso, contains('estado=si'));
    final quedaba = double.parse(
        RegExp(r'bufer=([\d.]+)').firstMatch(aviso)!.group(1)!);
    expect(quedaba, lessThanOrEqualTo(3), reason: 'el registro redondea');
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
      ...lineas('aviso_conexion'),
    ].join('\n')}');
    await disposePlayerCleanly(tester);
  }, timeout: const Timeout(Duration(seconds: 420)));
}
