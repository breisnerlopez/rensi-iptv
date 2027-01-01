import 'package:flutter_test/flutter_test.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

void main() {
  preparaCortes();

  // Visto en una TV: empalme exacto y, a continuación, el servidor tardó en
  // seguir. El latido se apagaba al empalmar: 5 s sin un byte, FFmpeg dio la
  // conexión por muerta y, al acabarse lo descargado, fin de flujo y recarga.
  testWidgets('tras reconectar, el proveedor manda la ráfaga y calla 7 s: el '
      'canal no se acaba ni se reabre (latido en cualquier silencio)',
      (t) async {
    final d = Proveedor(t, corte: 14, rafaga: 4, calla: 7);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 2, 30);
    var antes = d.posicion, atras = Duration.zero;
    final reloj = Stopwatch()..start();
    while (reloj.elapsed.inSeconds < 45) {
      await d.hasta(() => false, 1);
      final ahora = d.posicion;
      if (ahora < antes && antes - ahora > atras) atras = antes - ahora;
      antes = ahora;
    }
    // ignore: avoid_print
    print('CALLA con=${d.peticiones} silencios=${d.silencios}'
        ' max_a_la_vez=${d.maxALaVez}'
        ' pos=${d.posicion.inMilliseconds} atras_ms=${atras.inMilliseconds}'
        ' fines=${lineas('fin_de_flujo').length}'
        ' reaperturas=${lineas('reapertura n=').length}\n'
        '${lineas('relevo').join('\n')}');
    expect(d.silencios, greaterThanOrEqualTo(2));
    expect(d.maxALaVez, 1);
    expect(atras, Duration.zero);
    expect(lineas('fin_de_flujo'), isEmpty);
    expect(lineas('reapertura n='), isEmpty);
    expect(lineas('relevo fin'), isEmpty);
    expect(lineas('relevo empalme').length, greaterThanOrEqualTo(2));
    // Un proveedor que calla a ratos no se lleva una conexión cada pocos
    // segundos: el primer corte (a los 5 s) resulta no hacer falta, el umbral
    // sube y 7 s de silencio ya no cortan más en toda la sesión.
    expect(lineas('relevo silencio'), hasLength(1));
    expect(lineas('relevo silencio').single, contains('umbral=5000'));
    expect(lineas('relevo umbral'), hasLength(1));
    expect(lineas('relevo pausa'), isNotEmpty);
    expect(d.peticiones, lessThanOrEqualTo(5));
    expect(d.error(), isFalse);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 150)));
}
