import 'package:flutter_test/flutter_test.dart';

import '../support/escenario_directo.dart';

// Proveedor «a goteo»: entrega el canal a la cuarta parte de su velocidad y
// además a golpes, con pausas de 8 a 9 s entre uno y otro. No hay forma de
// verlo seguido; lo que se mide es CÓMO se para: cuántas veces y cuánto cada
// una. Es una medida para comparar (rama `fix/bufer-rehacer`): el resumen
// lleva `paradas`, `parada_total_s` y `parada_max_s`.
//
// Lo que sí se exige es el criterio de siempre: parada, pero diciéndolo; sin
// pantalla de error; una conexión cada vez; a 1,00×.
void main() {
  escenario(
      'goteo',
      'proveedor a 0,25× con pausas de 8–9 s, 3 min: cuántas veces se para '
          'la imagen y cuánto (medida para comparar); siempre diciéndolo, '
          'sin error y sin bajar de 1,00×', (t, r) async {
    final p = ProveedorSimulado(
        ritmo: 0.25, rafaga: 3);
    final d = CanalSimulado(t, p);
    await d.empieza(imagen: 0.5, espera: 40);
    // Las pausas empiezan a contar con la imagen ya puesta: la primera cae
    // siempre en el mismo punto (si no, según la pasada, rozaba o no los 5 s
    // de silencio con los que el relevo da la conexión por cortada).
    p.tirones = Tirones.regulares(desde: p.segundos);
    final m = await d.mira(dura(180, minutosLargo * 60.0));
    r.addAll({
      ...d.cuenta(),
      'rehacer': lineas('bufer rehacer').length,
      'entrega': '0,25× · ${p.tirones!.porMinuto} pausas/min de '
          '${p.tirones!.pausas.reduce((a, b) => a < b ? a : b).toStringAsFixed(1)}'
          '–${p.tirones!.maxima.toStringAsFixed(1)} s',
    });
    // FALLO CONOCIDO (tren/0102): la primera vez que se vacía el colchón la
    // imagen se queda parada a rehacerlo unos 11 s con solo la rueda de
    // carga; «Reintentando…» no sale hasta el segundo vaciado. El criterio
    // del dueño es que parada, lo diga.
    // Conocido no es sin techo: más de 18 s parada sin decirlo es otra cosa
    // (se han medido de 10,7 a 13,0 s; el margen es para la máquina cargada).
    expect(m.paradaSinAviso, lessThanOrEqualTo(18),
        reason: 'parada sin decirlo más de lo ya conocido (~11 s)');
    falloConocido(
        r,
        'primer vaciado con un proveedor a goteo: imagen parada ~11 s con '
            'solo la rueda de carga, sin «Reintentando…»',
        () => expect(m.paradaSinAviso, lessThanOrEqualTo(sinDecirlo),
            reason: 'parada, pero diciéndolo'));
    expect(d.error(), isFalse, reason: 'ir lento no es un rechazo');
    expect(p.maxALaVez, 1);
    expect(p.rechazadas, 0);
    expect(m.paradas, greaterThan(0),
        reason: 'a 0,25× la imagen se para: si no, la prueba no mide nada');
    expect(m.avance, greaterThan(m.segundos * 0.15),
        reason: 'lo que llega, se ve');
    d.siempreASuRitmo();
    await d.termina();
  }, soloLargoDesde: 3);
}
