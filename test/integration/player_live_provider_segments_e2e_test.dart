import 'package:flutter_test/flutter_test.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

void main() {
  preparaCortes();

  // Una reemisión por segmentos: 10 s de contenido de golpe cada 10 s, y
  // entre medias nada, tampoco para una conexión nueva. El corte por silencio
  // no arregla nada ahí, y lo nuevo llega mucho después de reconectar.
  testWidgets('proveedor por segmentos (pausas de ~10 s cada 10 s): aprende '
      'la pausa, no corta en cada una y el canal no se acaba', (t) async {
    final d = Proveedor(t, corte: 300, rafaga: 13)..segmentos = 10;
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 2, 30);
    var antes = d.posicion, atras = Duration.zero;
    final reloj = Stopwatch()..start();
    while (reloj.elapsed.inSeconds < 44) {
      await d.hasta(() => false, 1);
      final ahora = d.posicion;
      if (ahora < antes && antes - ahora > atras) atras = antes - ahora;
      antes = ahora;
    }
    // ignore: avoid_print
    print('SEGMENTOS con=${d.peticiones} max_a_la_vez=${d.maxALaVez}'
        ' pos=${d.posicion.inMilliseconds} atras_ms=${atras.inMilliseconds}'
        ' fines=${lineas('fin_de_flujo').length}\n'
        '${lineas('relevo silencio').join('\n')}\n'
        '${lineas('relevo umbral').join('\n')}\n'
        '${lineas('relevo pausa').join('\n')}');
    expect(d.peticiones, lessThanOrEqualTo(4));
    expect(lineas('relevo silencio').length, lessThanOrEqualTo(2));
    expect(lineas('relevo umbral').last, contains('ms=12000'));
    expect(lineas('relevo pausa'), isNotEmpty, reason: 'las demás, sin corte');
    expect(d.maxALaVez, 1);
    expect(lineas('fin_de_flujo'), isEmpty);
    expect(lineas('reapertura n='), isEmpty);
    expect(lineas('relevo fin'), isEmpty);
    expect(atras, Duration.zero);
    expect(d.posicion.inSeconds, greaterThan(35));
    expect(d.error(), isFalse);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 150)));
}
