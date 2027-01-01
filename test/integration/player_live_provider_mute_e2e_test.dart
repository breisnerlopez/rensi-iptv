import 'package:flutter_test/flutter_test.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

void main() {
  preparaCortes();

  // Visto en una TV con un proveedor de verdad: la conexión seguía abierta
  // pero dejó de llegar nada. El relevo esperaba sin hacer nada, el colchón se
  // gastó entero y el canal acabó en fin de flujo, recarga y negro.
  testWidgets('a mitad de canal el proveedor enmudece 20 s con la conexión '
      'abierta: el relevo la da por cortada, abre otra y empalma', (t) async {
    // Y la conexión nueva tarda 6 s en dar su primer byte: eso no es otro
    // silencio (el vigilante no se arma hasta que llega el primer tramo).
    final d = Proveedor(t, corte: 60, rafaga: 10)
      ..enmudece = 6
      ..primerByte = 6;
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 2, 30);
    var antes = d.posicion, atras = Duration.zero;
    final reloj = Stopwatch()..start();
    while (reloj.elapsed.inSeconds < 35) {
      await d.hasta(() => false, 1);
      final ahora = d.posicion;
      if (ahora < antes && antes - ahora > atras) atras = antes - ahora;
      antes = ahora;
    }
    // ignore: avoid_print
    print('MUDA con=${d.peticiones} silencios=${d.silencios}'
        ' max_a_la_vez=${d.maxALaVez}'
        ' pos=${d.posicion.inMilliseconds} atras_ms=${atras.inMilliseconds}'
        ' fines=${lineas('fin_de_flujo').length}'
        ' reaperturas=${lineas('reapertura n=').length}\n'
        '${lineas('relevo').join('\n')}');
    expect(d.silencios, 1);
    expect(lineas('relevo silencio'), hasLength(1));
    expect(lineas('relevo corte motivo=silencio'), hasLength(1));
    expect(lineas('relevo empalme'), hasLength(1));
    expect(d.peticiones, 2);
    expect(d.maxALaVez, 1);
    expect(atras, Duration.zero);
    expect(lineas('fin_de_flujo'), isEmpty);
    expect(lineas('reapertura n='), isEmpty);
    expect(lineas('relevo fin'), isEmpty);
    expect(d.posicion.inSeconds, greaterThan(15));
    expect(d.error(), isFalse);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 150)));
}
