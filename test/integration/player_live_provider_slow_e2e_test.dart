import 'package:flutter_test/flutter_test.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

void main() {
  preparaCortes();

  // Visto en una TV: la ráfaga tardó 5–6 s en llegar, en ese rato al
  // reproductor no le entraba nada, FFmpeg dio la conexión por muerta (5 s sin
  // datos) y, al acabarse lo descargado, fin de flujo y recarga.
  testWidgets('la ráfaga ya vista tarda más de 5 s en llegar: el canal no se '
      'acaba (latido mientras se descarta)', (t) async {
    final d = Proveedor(t, corte: 15, rafaga: 12, ritmo: 2.2);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 2, 30);
    var antes = d.posicion, atras = Duration.zero;
    final reloj = Stopwatch()..start();
    while (reloj.elapsed.inSeconds < 40) {
      await d.hasta(() => false, 1);
      final ahora = d.posicion;
      if (ahora < antes && antes - ahora > atras) atras = antes - ahora;
      antes = ahora;
    }
    final empalmes = lineas('relevo empalme');
    // ignore: avoid_print
    print('LENTA con=${d.peticiones} max_a_la_vez=${d.maxALaVez}'
        ' pos=${d.posicion.inMilliseconds} atras_ms=${atras.inMilliseconds}'
        ' fines=${lineas('fin_de_flujo').length}'
        ' reaperturas=${lineas('reapertura n=').length}\n'
        '${lineas('relevo').join('\n')}');
    expect(d.peticiones, greaterThanOrEqualTo(3));
    expect(d.maxALaVez, 1);
    expect(atras, Duration.zero);
    expect(lineas('fin_de_flujo'), isEmpty);
    expect(lineas('reapertura n='), isEmpty);
    expect(empalmes.length, greaterThanOrEqualTo(2));
    expect(d.error(), isFalse);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 150)));
}
