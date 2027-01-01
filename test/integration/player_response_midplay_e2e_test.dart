import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

const _dice = 'El proveedor no está sirviendo este contenido ahora '
    '(respuesta 200, página web).';

/// Todo lo que se lee en pantalla.
String _pantalla() => [
      for (final e in find.byType(Text).evaluate())
        (e.widget as Text).data ?? (e.widget as Text).textSpan?.toPlainText(),
    ].whereType<String>().join('\n');

void main() {
  preparaCortes();

  // Con el canal ya viéndose, el proveedor pasa a contestar 200 con una
  // página: no basta «Se perdió la conexión»; hay que decir qué contesta.
  testWidgets('el proveedor pasa a contestar una página A MITAD de canal: el '
      'aviso de pérdida dice qué contesta, se sigue reintentando (nunca dos '
      'conexiones a la vez, pocas peticiones) y al volver el canal vuelve la '
      'imagen y se va el aviso', (t) async {
    final d = Proveedor(t, corte: 300, rafaga: 6);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 3, 30);
    expect(d.aviso(), isFalse);
    final antes = d.peticiones;
    d.pagina = '<html><head><title>Cuenta suspendida</title></head><body>'
        '<h1>Cuenta suspendida</h1></body></html>';
    final reloj = Stopwatch()..start();
    await d.hasta(() => _pantalla().contains(_dice) || d.error(), 60);
    final alAviso = reloj.elapsed.inSeconds;
    // ignore: avoid_print
    print('HTML_A_MITAD aviso_s=$alAviso peticiones=${d.peticiones - antes}\n'
        '${_pantalla()}');
    expect(d.error(), isFalse, reason: 'una página no es un rechazo');
    expect(_pantalla(), contains(_dice));
    expect(_pantalla(), contains('Cuenta suspendida'));
    expect(d.aviso(), isTrue, reason: '«Se perdió la conexión. Reintentando…»');
    expect(find.textContaining(_dice).hitTestable(), findsOneWidget,
        reason: 'visible, no tapado');
    expect(find.text('Intentar de nuevo'), findsOneWidget);

    // Medio minuto de página (el clip del banco dura 60 s): el mensaje sigue
    // delante y se sigue probando.
    var sinMensaje = 0;
    await d.hasta(() {
      if (!_pantalla().contains(_dice)) sinMensaje++;
      return reloj.elapsed.inSeconds >= 28;
    }, 40);
    final peticiones = d.peticiones - antes;
    // ignore: avoid_print
    print('HTML_A_MITAD peticiones_28s=$peticiones sin_mensaje=$sinMensaje'
        ' max_a_la_vez=${d.maxALaVez}'
        ' reaperturas=${lineas('reapertura n=').length}\n'
        '${lineas('respuesta').join('\n')}');
    expect(d.error(), isFalse);
    expect(_pantalla(), contains(_dice));
    expect(peticiones, greaterThanOrEqualTo(2), reason: 'sigue reintentando');
    expect(d.maxALaVez, 1, reason: 'nunca dos conexiones a la vez');

    // Vuelve el canal: vuelve la imagen sola y el aviso se va.
    final parada = d.posicion;
    d.pagina = null;
    await d.hasta(
        () =>
            (!d.aviso() && d.posicion > parada + const Duration(seconds: 2)) ||
            d.error(),
        60);
    expect(d.error(), isFalse);
    expect(d.aviso(), isFalse, reason: 'vuelve sola');
    expect(_pantalla(), isNot(contains('El proveedor')));
    expect(find.text('Intentar de nuevo'), findsNothing);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 400)));
}
