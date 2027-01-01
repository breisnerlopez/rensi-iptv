import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import '../support/escenario_directo.dart';

// Con el canal viéndose, el proveedor pasa a contestar con un error: 5xx (se
// ha caído) o 404 (está reiniciando el canal). No son rechazos: se dice, se
// sigue probando y al volver, vuelve. Un 403 sí es un rechazo: pantalla de
// error y se deja de pedir (en la suite normal eso lo cubre
// integration/player_live_cut_403_e2e_test.dart; aquí, en modo largo).
void main() {
  escenario(
      'estados',
      'con el canal viéndose el proveedor contesta 503 y después 404: sale '
          '«Reintentando…» sin pantalla de error, se sigue probando con una '
          'conexión cada vez, sin datos privados a la vista, y al volver el '
          'canal vuelve la imagen sola', (t, r) async {
    final p = ProveedorSimulado(rafaga: largo ? 10 : 6);
    final d = CanalSimulado(t, p);
    await d.empieza();
    final azar = Random(11);
    final reloj = Stopwatch()..start();
    final total = dura(1);
    var vueltas = 0;
    do {
      vueltas++;
      await d.mira(largo ? 45 : 1.5);
      final antes = p.estados, antes404 = p.porEstado[404] ?? 0;
      p.estado = const [503, 500, 502][vueltas % 3];
      p.corta();
      final caido = await d.mira(largo ? 15.0 + azar.nextInt(30) : 4);
      p.estado = 404;
      final falta = await d.mira(largo ? 15.0 + azar.nextInt(30) : 40,
          listo: largo
              ? null
              : () =>
                  d.reintentando() && (p.porEstado[404] ?? 0) > antes404 + 1);
      expect(d.reintentando(), isTrue, reason: '«Reintentando…» en pantalla');
      expect(d.error(), isFalse, reason: 'ni 5xx ni 404 son un rechazo');
      expect(caido.paradaSinAviso, lessThanOrEqualTo(sinDecirlo));
      expect(falta.paradaSinAviso, lessThanOrEqualTo(sinDecirlo),
          reason: 'parada, pero diciéndolo');
      expect(p.estados, greaterThanOrEqualTo(antes + 3),
          reason: 'sigue reintentando');
      expect((p.porEstado[404] ?? 0) > antes404, isTrue);
      expect(p.maxALaVez, 1, reason: 'nunca dos conexiones a la vez');
      d.sinDatosPrivados();

      p.estado = null;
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
    } while (reloj.elapsedMilliseconds < total * 1000);
    r.addAll({
      ...d.cuenta(),
      'vueltas': vueltas,
      'por_estado': p.porEstado.entries.map((e) => '${e.key}×${e.value}').join(' '),
    });
    expect(p.maxALaVez, 1);
    expect(p.maxPorMinuto, lessThanOrEqualTo(12),
        reason: 'peticiones por minuto acotadas también con el canal caído');

    if (largo) {
      // Y al final el proveedor dice que no: eso sí para.
      p.estado = 403;
      p.corta();
      await d.mira(150, listo: d.error);
      expect(d.error(), isTrue, reason: 'un rechazo acaba en pantalla de error');
      expect(d.pantalla(), contains('El proveedor rechaza la conexión'));
      final alParar = p.estados;
      await d.mira(12);
      expect(p.estados, alParar, reason: 'parado: ya no pide más');
      expect(p.maxALaVez, 1);
      d.sinDatosPrivados();
    }
    await d.termina();
  });
}
