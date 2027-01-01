import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

void main() {
  preparaCortes();

  // Criterio del dueño: nunca se queda la imagen congelada sin más. Si no
  // llegan datos se reconecta solo; si no se puede, se dice en pantalla y se
  // SIGUE reintentando, sin que haya que cambiar de canal.
  testWidgets('el canal se muere 30 s (conexiones abiertas y mudas): sale '
      '«Reintentando…» enseguida, se sigue reintentando con pocas conexiones '
      'y nunca dos a la vez, y al volver los datos vuelve la imagen sola; si '
      'el proveedor acaba rechazando, el error', (t) async {
    final d = Proveedor(t, corte: 300, rafaga: 6);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 3, 30);
    final antes = d.peticiones;
    d.muerto = true;
    final reloj = Stopwatch()..start();
    await d.hasta(() => d.aviso() || d.error(), 40);
    final alAviso = reloj.elapsed.inSeconds;
    expect(d.aviso(), isTrue, reason: '«Se perdió la conexión. Reintentando…»');
    expect(d.error(), isFalse, reason: 'callar no es un rechazo');
    // Con el colchón de fábrica el aviso puede salir antes (quedan menos de
    // 3 s y se vacía) de que el relevo dé los 8 s sin datos por una espera.
    await d.hasta(() => lineas('relevo espera').isNotEmpty, 10);
    expect(lineas('relevo espera'), isNotEmpty);
    // 8 s sin datos; la imagen aguanta lo que quedara de colchón (6 s).
    expect(alAviso, lessThanOrEqualTo(12));
    await d.hasta(() => reloj.elapsed.inSeconds >= 30, 40);
    final muerto = d.peticiones - antes;
    final parada = d.posicion;
    // ignore: avoid_print
    print('MUERTO aviso_s=$alAviso con_en_30s=$muerto'
        ' max_a_la_vez=${d.maxALaVez}'
        ' reaperturas=${lineas('reapertura n=').length}\n'
        '${lineas('relevo silencio').join('\n')}\n'
        '${lineas('relevo fin').join('\n')}');
    expect(d.error(), isFalse);
    expect(d.aviso(), isTrue, reason: 'sigue diciéndolo');
    expect(d.maxALaVez, 1);
    expect(muerto, lessThanOrEqualTo(6));
    expect(lineas('relevo fin'), isNotEmpty, reason: 'el relevo se rindió…');
    expect(lineas('reapertura n='), isNotEmpty, reason: '…y siguió la app');

    // Vuelven los datos: vuelve la imagen, sola.
    d.muerto = false;
    await d.hasta(
        () => (!d.aviso() && d.posicion > parada + const Duration(seconds: 2)) ||
            d.error(),
        25);
    // ignore: avoid_print
    print('VUELVE a_los_s=${reloj.elapsed.inSeconds - 30}'
        ' pos=${d.posicion.inMilliseconds} parada=${parada.inMilliseconds}');
    expect(d.error(), isFalse);
    expect(d.aviso(), isFalse, reason: 'vuelve sola');
    expect(d.posicion, greaterThan(parada));
    expect(d.maxALaVez, 1);

    // Y al final el proveedor dice que no: eso sí para.
    d.estado = HttpStatus.forbidden;
    await d.hasta(() => d.error(), 120);
    expect(d.error(), isTrue);
    expect(d.maxALaVez, 1);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 300)));
}
