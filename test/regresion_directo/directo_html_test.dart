import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import '../support/escenario_directo.dart';

// El proveedor deja de servir el canal y contesta una página (`200 text/html`)
// durante un rato, con el canal ya viéndose; luego vuelve.
//
// El mismo caso AL ABRIR el canal lo cubre
// integration/player_response_relay_e2e_test.dart.
void main() {
  const claro = 'El proveedor no está sirviendo este contenido ahora '
      '(respuesta 200, página web).';

  escenario(
      'html',
      'con el canal viéndose, el proveedor contesta 200 text/html un rato y '
          'luego vuelve: se dice en pantalla QUÉ contesta, se reintenta con una '
          'conexión cada vez, no queda ni un dato privado en pantalla ni en '
          'el registro, y al volver el canal vuelve la imagen sola',
      (t, r) async {
    final p = ProveedorSimulado(rafaga: largo ? 10 : 6);
    final d = CanalSimulado(t, p);
    await d.empieza();
    final azar = Random(9);
    final reloj = Stopwatch()..start();
    final total = dura(1);
    var vueltas = 0;
    do {
      vueltas++;
      await d.mira(largo ? 45 : 1.5);
      final antes = p.paginas;
      final alEmpezar = p.segundos;
      p.pagina = true;
      p.corta();
      // Hasta que el relevo se rinde, la app reabre y ve dos veces la página.
      final caida = await d.mira(largo ? 30.0 + azar.nextInt(90) : 40,
          listo: largo ? null : () => p.paginas >= antes + 5);
      expect(p.paginas, greaterThanOrEqualTo(antes + 5),
          reason: 'sigue reintentando');
      expect(caida.paradaSinAviso, lessThanOrEqualTo(sinDecirlo),
          reason: 'parada, pero diciéndolo');
      expect(d.reintentando(), isTrue, reason: '«Reintentando…» en pantalla');
      expect(d.error(), isFalse, reason: 'una página no es un rechazo: sigue');
      expect(p.maxALaVez, 1, reason: 'nunca dos conexiones a la vez');
      r['peticiones_con_pagina'] = '${p.llegadasDesde(alEmpezar)} en '
          '${(p.segundos - alEmpezar).round()} s';
      expect(lineas('respuesta estado=200'), isNotEmpty,
          reason: 'lo que contestó el proveedor queda apuntado');
      expect(lineas('respuesta estado=200').last,
          allOf(contains('tipo=text/html'), contains('clase=web')));
      d.sinDatosPrivados();
      // Y se dice QUÉ contesta el proveedor, no solo que se perdió.
      await d.mira(30, listo: () => d.pantalla().contains(claro));
      r['mensaje_claro_a_los_s'] = (p.segundos - alEmpezar).round();
      expect(d.pantalla(), contains(claro));
      expect(d.pantalla(), contains('Servicio no disponible'),
          reason: 'lo que dice el proveedor, ya enmascarado');
      expect(find.textContaining(claro).hitTestable(), findsOneWidget,
          reason: 'visible, no tapado');
      expect(find.text('Intentar de nuevo'), findsOneWidget);
      expect(d.error(), isFalse);
      d.sinDatosPrivados();

      // Vuelve el canal: vuelve la imagen, sola.
      p.pagina = false;
      final vuelve = await d.mira(largo ? 70 : 45,
          listo: () => !d.reintentando() && d.posicion.inSeconds >= 3);
      r['vuelve_en_s'] = vuelve.segundos.round();
      expect(d.reintentando(), isFalse, reason: 'el aviso se quita solo');
      expect(d.posicion.inSeconds, greaterThanOrEqualTo(3),
          reason: 'la imagen vuelve sola');
      expect(d.error(), isFalse);
      final bien = await d.mira(2.5);
      expect(bien.avance, greaterThan(1.5));
      d.seVe(bien);
      expect(d.pantalla(), isNot(contains('El proveedor')),
          reason: 'lo que contestó antes ya no se enseña');
      expect(find.text('Intentar de nuevo'), findsNothing);
      d.sinDatosPrivados();
    } while (reloj.elapsedMilliseconds < total * 1000);
    r.addAll({...d.cuenta(), 'vueltas': vueltas});
    expect(p.maxALaVez, 1);
    expect(p.rechazadas, 0);
    d.siempreASuRitmo();
    expect(p.maxPorMinuto, lessThanOrEqualTo(12),
        reason: 'peticiones por minuto acotadas también con el canal caído');
    await d.termina();
  });
}
