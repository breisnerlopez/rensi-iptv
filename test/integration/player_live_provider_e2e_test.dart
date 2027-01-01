import 'package:flutter_test/flutter_test.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

void main() {
  preparaCortes();

  testWidgets('como el proveedor de verdad (ráfaga de 10 s ya emitidos en cada '
      'conexión, y cierre cada 8 s): la imagen nunca vuelve atrás ni se '
      'repite, el canal no se acaba y hay una conexión a la vez', (t) async {
    final d = Proveedor(t);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 2, 20);
    var antes = d.posicion, atras = Duration.zero, parada = 0, maxParada = 0;
    final reloj = Stopwatch()..start();
    while (reloj.elapsed.inSeconds < 30) {
      await d.hasta(() => false, 1);
      final ahora = d.posicion;
      if (ahora < antes && antes - ahora > atras) atras = antes - ahora;
      parada = ahora == antes ? parada + 1 : 0;
      if (parada > maxParada) maxParada = parada;
      antes = ahora;
    }
    final empalmes = lineas('relevo empalme');
    // ignore: avoid_print
    print('PROVEEDOR con=${d.peticiones} max_a_la_vez=${d.maxALaVez}'
        ' pos=${d.posicion.inMilliseconds} atras_ms=${atras.inMilliseconds}'
        ' parada_max_s=$maxParada fines=${lineas('fin_de_flujo').length}'
        ' reaperturas=${lineas('reapertura n=').length}\n'
        '${empalmes.join('\n')}');
    expect(d.peticiones, greaterThanOrEqualTo(4));
    expect(d.maxALaVez, 1);
    expect(atras, Duration.zero);
    expect(maxParada, lessThanOrEqualTo(1));
    expect(lineas('fin_de_flujo'), isEmpty);
    expect(lineas('reapertura n='), isEmpty);
    // El último corte puede estar aún empalmando.
    expect(empalmes.length, greaterThanOrEqualTo(d.peticiones - 2));
    expect(d.posicion, greaterThan(const Duration(seconds: 28)));
    expect(d.error(), isFalse);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 120)));
}
