import 'package:flutter_test/flutter_test.dart';

import '../support/escenario_directo.dart';

// Un proveedor que no da abasto: entrega más despacio de lo que se ve. El
// colchón se gasta y no hay forma de ganarlo; aun así el canal va a 1,00×
// (nunca más despacio), y cuando se vacía se para UNA vez a rehacerlo,
// diciéndolo, y sigue solo.
void main() {
  escenario(
      'lento',
      'proveedor que entrega a 0,6× del tiempo real con 3 s de ráfaga: el '
          'canal no baja de 1,00×, al vaciarse el colchón se para a rehacerlo '
          'sin quedarse congelado en silencio, sigue solo, y no se recarga ni '
          'se abren más conexiones', (t, r) async {
    final p = ProveedorSimulado(rafaga: 3, ritmo: 0.6);
    final d = CanalSimulado(t, p);
    await d.empieza(imagen: 0.5);
    final m = await d.mira(dura(13));
    r.addAll({
      ...d.cuenta(),
      'vaciados': lineas('bufer_vacio').length,
    });
    d.siempreASuRitmo(m);
    d.seVe(m);
    expect(m.parada, greaterThan(1),
        reason: 'no llega lo que se ve: acaba parándose (la prueba lo ve)');
    expect(m.paradaSinAviso, lessThanOrEqualTo(sinDecirlo),
        reason: 'parada a rehacer colchón, no congelada sin más');
    expect(m.avance, inInclusiveRange(m.segundos * 0.35, m.segundos * 0.8),
        reason: 'sigue sola, a lo que da el proveedor');
    expect(m.atras, lessThanOrEqualTo(0.5));
    expect(d.error(), isFalse);
    expect(d.recargas, 0, reason: 'ir lento no es un corte: sin recargar');
    expect(p.maxALaVez, 1);
    expect(p.conexiones, lessThanOrEqualTo(largo ? 7 : 2),
        reason: 'entrega, aunque despacio: no hay por qué reconectar');
    expect(p.maxPorMinuto, lessThanOrEqualTo(7));
    await d.termina();
  });
}
