import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import '../support/escenario_directo.dart';

// El criterio del dueño, entero: nunca congelado sin más. Si no llegan datos
// se reconecta solo; si no se puede, se dice en pantalla y se sigue
// reintentando; y cuando vuelven los datos, vuelve la imagen sin tocar nada.
void main() {
  escenario(
      'paron',
      'parones silenciosos (conexión abierta sin datos): si solo calla la '
          'conexión, se reconecta sola sin que se note; si calla el proveedor '
          'entero, «Reintentando…» sale cuando toca (nunca antes de 8 s), se '
          'reintenta con pocas conexiones y al volver los datos vuelve la '
          'imagen sola', (t, r) async {
    final p = ProveedorSimulado(rafaga: 10);
    final d = CanalSimulado(t, p);
    await d.empieza();
    final azar = Random(5);
    final reloj = Stopwatch()..start();
    final total = dura(1);
    var vueltas = 0;
    do {
      vueltas++;
      // 1. Solo calla ESTA conexión: a los 5 s se da por cortada, se abre
      //    otra y se empalma. Ni aviso ni recarga: el colchón lo cubre.
      await d.mira(largo ? 20 : 1);
      final antes = p.conexiones;
      p.enmudece(largo ? 10.0 + azar.nextInt(50) : 12);
      final a = await d.mira(9, listo: () => p.conexiones > antes);
      final b = await d.mira(2.5);
      d.cumple(a);
      d.cumple(b);
      expect(p.conexiones, antes + 1, reason: 'reconecta solo, una vez');
      expect(a.avisos + b.avisos, 0, reason: 'no llega a notarse');
      expect(a.parada + b.parada, lessThanOrEqualTo(1.5));

      // 2. Calla el proveedor entero: tampoco recibe la conexión nueva.
      final callado = largo ? 14.0 + azar.nextInt(46) : 17.0;
      final alCallar = p.segundos;
      p.mudo = true;
      final primeros = await d.mira(7.5);
      expect(primeros.avisos, 0,
          reason: '«Reintentando…» no sale antes de 8 s sin datos');
      final mudo = await d.mira(callado - 7.5);
      final llegadas = p.llegadasDesde(alCallar);
      expect(mudo.parada, greaterThan(2),
          reason: 'sin datos la imagen acaba parándose (la prueba lo ve)');
      expect(mudo.paradaSinAviso, lessThanOrEqualTo(3),
          reason: 'parada, pero diciéndolo');
      expect(d.reintentando(), isTrue, reason: 'y lo sigue diciendo');
      expect(d.error(), isFalse, reason: 'callar no es un rechazo');
      expect(p.maxALaVez, 1);
      expect(llegadas, inInclusiveRange(1, 2 + (callado / 10).ceil()),
          reason: 'sigue reintentando, con pocas conexiones');

      // 3. Vuelven los datos: vuelve la imagen, sola.
      p.mudo = false;
      final parada = d.posicion;
      final vuelve = await d.mira(20,
          listo: () =>
              !d.reintentando() &&
              d.posicion > parada + const Duration(seconds: 2));
      r['vuelve_en_s'] = vuelve.segundos.round();
      r['llegadas_en_el_paron'] = llegadas;
      expect(d.reintentando(), isFalse, reason: 'el aviso se quita solo');
      expect(d.posicion, greaterThan(parada + const Duration(seconds: 2)),
          reason: 'la imagen vuelve sola');
      expect(d.error(), isFalse);
      expect(vuelve.segundos, lessThan(15));
      if (callado < 24) {
        // El relevo aguanta 25 s antes de rendirse: esto lo resuelve él.
        expect(d.recargas, 0, reason: 'sin recarga completa innecesaria');
      }
    } while (reloj.elapsedMilliseconds < total * 1000);
    final m = await d.mira(2);
    r.addAll({...d.cuenta(), 'vueltas': vueltas});
    d.cumple(m, sinRecarga: false);
    expect(p.maxPorMinuto, lessThanOrEqualTo(7));
    await d.termina();
  });
}
