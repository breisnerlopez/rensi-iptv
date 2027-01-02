import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/event_bus.dart';

import '../support/escenario_directo.dart';

// Zapear deprisa con una cuenta que admite pocas conexiones: antes de abrir un
// canal se suelta el anterior, y no queda nada abierto por el camino.
void main() {
  escenario(
      'zapeo',
'zapeo rápido (15 cambios seguidos y 4 con estancia) con límite de 3 '
          'conexiones en un proveedor que retiene la plaza 2 s al cerrar: '
          'nunca hay dos conexiones a la vez, '
          'ninguna rechazada, el último canal se ve y no quedan conexiones '
          'ni servidores locales sueltos', (t, r) async {
    final p = ProveedorSimulado(rafaga: 10, maxConexiones: 3, retienePlaza: 2);
    final d = CanalSimulado(t, p, canales: 5);
    final enchufesAntes = enchufesAbiertos();
    await d.empieza();
    final relevo = Uri.parse(await d.texto('path')).port;
    final conUno = enchufesAbiertos();
    final azar = Random(15);
    final reloj = Stopwatch()..start();
    final total = dura(1);
    var cambios = 0, canal = 0, conEstancia = 0;
    do {
      for (var i = 0; i < 15; i++) {
        canal = (canal + 1 + azar.nextInt(3)) % 5;
        EventBus().emit('player_content_item_index_changed', canal);
        cambios++;
        // En la TV, entre 2 y 4 s; aquí, con el tiempo comprimido.
        await d.mira(largo ? 2 + 2 * azar.nextDouble() : 0.3 + 0.4 * azar.nextDouble());
        expect(p.maxALaVez, lessThanOrEqualTo(1),
            reason: 'dos conexiones a la vez en el cambio $cambios');
      }
      // Las aperturas van en cola, una detrás de otra: hasta que no entra
      // ninguna más, la ráfaga de cambios no ha terminado.
      for (var n = -1, v = 0; v < 12 && n != lineas('apertura n=').length; v++) {
        n = lineas('apertura n=').length;
        await d.mira(2.5);
      }
      r['cola_de_aperturas_s'] = d.total.segundos.round();
      // Se queda en el último: tiene que verse.
      final quieto = d.posicion;
      await d.mira(20,
          listo: () =>
              d.posicion > const Duration(seconds: 2) && d.posicion != quieto);
      expect(d.posicion, greaterThan(const Duration(seconds: 2)),
          reason: 'tras zapear, el canal en el que se queda se ve');
      // Ya con imagen (las aperturas van en cola y la ráfaga de cambios tarda
      // en vaciarse), unos cambios con estancia: el canal anterior está
      // abierto y entregando cuando se pide el siguiente, que es donde dos
      // conexiones podrían solaparse.
      for (var i = 0; i < 4; i++) {
        final antes = p.conexiones;
        canal = (canal + 1 + azar.nextInt(3)) % 5;
        EventBus().emit('player_content_item_index_changed', canal);
        cambios++;
        conEstancia++;
        // Hasta que el canal nuevo está abierto, y 2 s más entregando.
        await d.mira(12, listo: () => p.conexiones > antes);
        expect(p.conexiones, antes + 1,
            reason: 'con estancia, cada cambio abre su canal');
        await d.mira(largo ? 4 : 2);
        expect(p.maxALaVez, lessThanOrEqualTo(1),
            reason: 'dos conexiones a la vez en el cambio $cambios (estancia)');
        expect(p.conexiones, antes + 1, reason: 'y solo una');
      }
      final m = await d.mira(2);
      expect(m.avance, greaterThan(1.2), reason: 'y avanza');
      d.seVe(m);
      expect(d.error(), isFalse);
      expect(p.aLaVez, 1, reason: 'una conexión: la del canal que se ve');
    } while (reloj.elapsedMilliseconds < total * 1000);
    final conElUltimo = enchufesAbiertos();
    final relevoAlFinal = Uri.parse(await d.texto('path')).port;
    r.addAll({
      ...d.cuenta(),
      'cambios': cambios,
      'cambios_con_estancia': conEstancia,
      'canales_abiertos': p.porCanal.length,
      'enchufes': '$enchufesAntes → $conUno (un canal) → $conElUltimo (tras zapear)',
    });

    expect(p.maxALaVez, 1, reason: 'nunca dos conexiones a la vez');
    expect(p.rechazadas, 0, reason: 'ni una rechazada por el límite');
    expect(p.conexiones, greaterThanOrEqualTo(conEstancia + 1));
    expect(p.maxPlazas, lessThanOrEqualTo(3));
    r['plazas_max'] = p.maxPlazas;
    expect(p.conexiones, lessThanOrEqualTo(cambios + 1),
        reason: 'como mucho una conexión por canal pisado');
    expect(relevoAlFinal, relevo,
        reason: 'el servidor local del relevo es el mismo, no uno por canal');
    if (conUno >= 0) {
      expect(conElUltimo, lessThanOrEqualTo(conUno + 2),
          reason: 'zapear no deja enchufes abiertos (servidores o conexiones)');
    }
    await d.termina();
    if (conUno >= 0) {
      // Un canal abierto son 4 enchufes en este proceso (reproductor ↔ relevo
      // y relevo ↔ proveedor, los dos extremos de cada una). Cerrado, quedan
      // solo los que escuchan: el proveedor simulado y el relevo.
      await d.hasta(() => enchufesAbiertos() <= conUno - 4, 5);
      r['enchufes'] = '${r['enchufes']} → ${enchufesAbiertos()} (cerrado)';
      expect(enchufesAbiertos(), lessThanOrEqualTo(conUno - 4),
          reason: 'al cerrar no quedan conexiones sueltas');
    }
  });
}
