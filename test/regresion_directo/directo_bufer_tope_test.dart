import 'package:flutter_test/flutter_test.dart';

import '../support/escenario_directo.dart';

// El tope del ritmo lento. Con un proveedor que entrega más despacio de lo que
// se ve, ir a 0,96× no hace crecer el colchón: tras 10 min así sin ganar nada
// se deja (motivo `sin_progreso`) y ya no se vuelve a ir despacio en ese canal.
//
// Son 10 minutos de reloj y no se pueden comprimir: acelerar el reloj de la
// app hace vencer las lecturas del motor (tienen 1 s de plazo) y el vigilante
// cree que el canal se reabre. Por eso este escenario solo corre en modo largo
// (12 min o más). La decisión en sí, con reloj simulado, la cubre
// test/playback/live_buffer_test.dart.
void main() {
  escenario(
      'bufer_tope',
      'proveedor que entrega a 0,96× del tiempo real, con 1,5 s de ráfaga: '
          'se intenta ganar colchón a 0,96×, no se gana, y a los 10 min se '
          'vuelve a 1,00× con motivo sin_progreso y ya no se baja más',
      (t, r) async {
    final p = ProveedorSimulado(rafaga: 1.5, ritmo: 0.96);
    final d = CanalSimulado(t, p);
    await d.empieza(imagen: 0.5);
    // Con tan poco colchón el arranque baila un momento; después, despacio.
    await d.mira(10);
    expect(lineas('ritmo').last, contains('ritmo 0.96'),
        reason: 'con el colchón por los suelos intenta ganarlo');
    bool rendido(String l) => l.contains('motivo=sin_progreso');
    final m =
        await d.mira(680, listo: () => lineas('ritmo 1.00').any(rendido));
    final bajadas = lineas('ritmo 0.96').length;
    r.addAll({
      ...d.cuenta(),
      'ritmos': lineas('ritmo').map((l) => l.split(' ritmo ').last).join(' | '),
      'objetivo': lineas('bufer objetivo=').last.split(' bufer ').last,
    });
    expect(lineas('ritmo 1.00').where(rendido), hasLength(1),
        reason: 'deja de ir despacio: sin_progreso');
    expect(lineas('ritmo').last, contains('motivo=sin_progreso'));
    expect(m.segundos, greaterThan(560), reason: 'a los 10 min, no antes');
    expect(lineas('bufer objetivo=').last, isNot(contains('efectivo=60')),
        reason: 'el objetivo se queda en lo alcanzado');
    // Y no vuelve a bajar en este canal.
    final luego = await d.mira(dura(0) - d.total.segundos - 5);
    expect(lineas('ritmo 0.96'), hasLength(bajadas), reason: 'ni una bajada más');
    expect(lineas('ritmo').last, contains('motivo=sin_progreso'));
    expect(await d.numero('speed'), closeTo(1.0, 0.001));
    expect(m.atras + luego.atras, lessThanOrEqualTo(0.5));
    expect(p.maxALaVez, 1);
    expect(p.conexiones, 1, reason: 'sin reconectar');
    expect(d.recargas, 0);
    expect(d.error(), isFalse);
    r['parada_sin_aviso_max_s'] = d.total.paradaSinAviso;
    await d.termina();
  }, soloLargoDesde: 12);
}
