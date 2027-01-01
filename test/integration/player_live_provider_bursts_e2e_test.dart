import 'package:flutter_test/flutter_test.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

void main() {
  preparaCortes();

  // Visto en una TV con un proveedor de verdad: entrega a ráfagas, con pausas
  // de varios segundos que son normales. Cortar en cada una eran 8 conexiones
  // por minuto.
  testWidgets('proveedor a ráfagas (3 s entrega, 3 s calla): ni un corte por '
      'silencio, una sola conexión y el canal no se acaba', (t) async {
    final d = Proveedor(t, corte: 300, rafaga: 8)..pulso = 3;
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 2, 30);
    var antes = d.posicion, atras = Duration.zero;
    final reloj = Stopwatch()..start();
    // El clip del banco dura 60 s: no da para los 2 min.
    while (reloj.elapsed.inSeconds < 45) {
      await d.hasta(() => false, 1);
      final ahora = d.posicion;
      if (ahora < antes && antes - ahora > atras) atras = antes - ahora;
      antes = ahora;
    }
    // ignore: avoid_print
    print('RAFAGAS con=${d.peticiones} max_a_la_vez=${d.maxALaVez}'
        ' pos=${d.posicion.inMilliseconds} atras_ms=${atras.inMilliseconds}'
        ' pausas=${lineas('relevo pausa').length}'
        ' silencios=${lineas('relevo silencio').length}'
        ' fines=${lineas('fin_de_flujo').length}\n'
        '${lineas('relevo pausa').take(3).join('\n')}');
    expect(d.peticiones, 1);
    expect(lineas('relevo silencio'), isEmpty);
    expect(lineas('relevo corte'), isEmpty);
    expect(lineas('relevo pausa').length, greaterThanOrEqualTo(5));
    expect(lineas('fin_de_flujo'), isEmpty);
    expect(lineas('reapertura n='), isEmpty);
    expect(atras, Duration.zero);
    expect(d.posicion.inSeconds, greaterThan(35));
    expect(d.error(), isFalse);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 150)));
}
