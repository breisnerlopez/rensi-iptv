import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState;
import 'package:rensi_iptv/repositories/prefs/bufer_prefs.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

// El colchón y el relevo local juntos: el proveedor cierra cada 8 s y el
// relevo empalma sin repetir la ráfaga, así que el colchón no se rellena
// solo. El directo sigue a 1,00×, sin avisos, recargas ni vueltas atrás.
void main() {
  preparaCortes();

  testWidgets('con el relevo: los cortes no avisan ni recargan, y el ritmo '
      'sigue a 1,00×', (t) async {
    await liveBufferSeconds.write(30);
    final d = Proveedor(t);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 2, 20);
    final mpv = d.sonido.motor!.platform as NativePlayer;
    Future<double> lee(String p) async => double.tryParse(
            await t.runAsync(() => mpv.getProperty(p)) ?? '') ??
        -1;
    await d.hasta(() => lineas('bufer tope=30').isNotEmpty, 20);
    final al = await lee('demuxer-cache-duration');
    var antes = d.posicion, atras = Duration.zero, minimo = al;
    final reloj = Stopwatch()..start();
    while (reloj.elapsed.inSeconds < 36) {
      await d.hasta(() => false, 1);
      final ahora = d.posicion;
      if (ahora < antes && antes - ahora > atras) atras = antes - ahora;
      antes = ahora;
      final c = await lee('demuxer-cache-duration');
      if (c >= 0 && c < minimo) minimo = c;
    }
    final fin = await lee('demuxer-cache-duration');
    // ignore: avoid_print
    print('BUFER+RELEVO con=${d.peticiones} max_a_la_vez=${d.maxALaVez} '
        'colchon ${al.toStringAsFixed(1)}→${fin.toStringAsFixed(1)} '
        '(mínimo ${minimo.toStringAsFixed(1)}) '
        'empalmes=${lineas('relevo empalme').length}\n'
        '${[...lineas('bufer tope'), ...lineas('aviso_conexion')].join('\n')}');
    expect(d.peticiones, greaterThanOrEqualTo(4));
    expect(d.maxALaVez, 1);
    expect(atras, Duration.zero);
    expect(lineas('fin_de_flujo'), isEmpty);
    expect(lineas('reapertura n='), isEmpty);
    expect(lineas('aviso_conexion'), isEmpty);
    expect(d.aviso(), isFalse);
    expect(lineas('ritmo '), isEmpty, reason: 'no hay control de ritmo');
    expect(await lee('speed'), closeTo(1, 0.001));
    // Cada corte se come su hueco, y a 1,00× no vuelve: el empalme ha de ser
    // lo bastante rápido para que en cinco cortes apenas se note.
    expect(minimo, greaterThan(al - 4));
    expect(fin, greaterThan(al - 4));
    expect(d.error(), isFalse);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 150)));
}
