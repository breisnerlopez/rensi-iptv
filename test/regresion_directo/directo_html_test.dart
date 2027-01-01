import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import '../support/escenario_directo.dart';

// El proveedor deja de servir el canal y contesta una página (`200 text/html`)
// durante un rato, con el canal ya viéndose; luego vuelve.
//
// El mismo caso AL ABRIR el canal (con su mensaje claro) lo cubre
// integration/player_response_relay_e2e_test.dart.
void main() {
  const claro = 'El proveedor no está sirviendo este contenido ahora '
      '(respuesta 200, página web).';

  escenario(
      'html',
      'con el canal viéndose, el proveedor contesta 200 text/html un rato y '
          'luego vuelve: se dice en pantalla, se sigue reintentando con una '
          'conexión cada vez, no queda ni un dato privado en pantalla ni en '
          'el registro, y al volver el canal vuelve la imagen sola',
      (t, r) async {
    final p = ProveedorSimulado(rafaga: 10);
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
      expect(caida.paradaSinAviso, lessThanOrEqualTo(3),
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
      r['mensaje_claro_visto'] = d.pantalla().contains(claro);
      if (vueltas == 1 && !largo) {
        falloConocido(
            r,
            'a mitad de emisión la pantalla solo dice «Se perdió la conexión. '
            'Reintentando… (intento N)»: el mensaje claro de qué contesta el '
            'proveedor (que sí sale al ABRIR un canal así) no llega a '
            'pintarse, aunque la respuesta está capturada. Medido 200 s.',
            () => expect(d.pantalla(), contains(claro)));
      }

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
      expect(d.pantalla(), isNot(contains('no está sirviendo')),
          reason: 'lo que contestó antes ya no se enseña');
      d.sinDatosPrivados();
    } while (reloj.elapsedMilliseconds < total * 1000);
    r.addAll({...d.cuenta(), 'vueltas': vueltas});
    expect(p.maxALaVez, 1);
    expect(p.rechazadas, 0);
    expect(p.maxPorMinuto, lessThanOrEqualTo(12),
        reason: 'peticiones por minuto acotadas también con el canal caído');
    await d.termina();
  });
}
