import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

void main() {
  preparaCortes();

  testWidgets('el canal se muere (conexiones abiertas y mudas): pocas '
      'conexiones, nunca dos a la vez, sale «Reintentando…»; y si el '
      'proveedor acaba rechazando, el error', (t) async {
    final d = Proveedor(t, corte: 300, rafaga: 6);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 3, 30);
    final antes = d.peticiones;
    d.muerto = true;
    final reloj = Stopwatch()..start();
    await d.hasta(() => d.aviso() || d.error(), 60);
    final alAviso = reloj.elapsed.inSeconds;
    expect(d.aviso(), isTrue, reason: '«Se perdió la conexión. Reintentando…»');
    expect(lineas('relevo espera'), isNotEmpty);
    expect(alAviso, lessThanOrEqualTo(16),
        reason: 'a los 8 s sin datos, más lo que quede de colchón');
    expect(d.error(), isFalse, reason: 'callar no es un rechazo');
    await d.hasta(() => reloj.elapsed.inSeconds >= 60, 70);
    final enUnMinuto = d.peticiones - antes;
    // ignore: avoid_print
    print('MUERTO aviso_s=$alAviso con_en_60s=$enUnMinuto'
        ' max_a_la_vez=${d.maxALaVez}'
        ' silencios=${lineas('relevo silencio').length}'
        ' fines=${lineas('relevo fin').length}\n'
        '${lineas('relevo silencio').join('\n')}\n'
        '${lineas('relevo fin').join('\n')}');
    expect(d.error(), isFalse);
    expect(d.maxALaVez, 1);
    expect(enUnMinuto, lessThanOrEqualTo(20));
    expect(lineas('relevo silencio'), isNotEmpty);

    // Y al final el proveedor dice que no: eso sí para.
    d.estado = HttpStatus.forbidden;
    await d.hasta(() => d.error(), 90);
    expect(d.error(), isTrue);
    expect(d.maxALaVez, 1);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 300)));
}
