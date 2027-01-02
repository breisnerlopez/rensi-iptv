import 'package:flutter_test/flutter_test.dart';

import '../support/escenario_directo.dart';

// Lo normal en el proveedor medido: 302 al flujo, ráfaga del pasado y entrega
// a tirones. Nada de eso es una avería y no debe notarse.
void main() {
  escenario(
      'tirones',
      '302 → TS continuo, ráfaga de 14 s y entrega a tirones (12 pausas/min, '
          'mediana 3,5 s, máx 7 s): la imagen avanza sin pararse, no se '
          'recarga ni se avisa, y el vigilante de silencio corta como mucho '
          'una vez antes de aprender', (t, r) async {
    final p = ProveedorSimulado(
        rafaga: 14,
        // La pausa más larga, a los 4 s de que el reproductor llegue al
        // proveedor (el reloj del simulador arranca con la primera petición):
        // la prueba corta también la ve, y entera, tarde lo que tarde en abrir.
        tirones: Tirones(maxima: largo ? 7.7 : 7.0, maximaEn: 4));
    final d = CanalSimulado(t, p);
    await d.empieza();
    final m = await d.mira(dura(13));
    final silencios = lineas('relevo silencio');
    r.addAll({
      ...d.cuenta(),
      'pausas_vistas': lineas('relevo pausa').length,
      'umbral': lineas('relevo umbral').lastOrNull?.split(' umbral ').last,
    });

    d.cumple(m);
    expect(m.parada, lessThanOrEqualTo(sinMotivo),
        reason: 'la imagen no se para');
    expect(m.avance, greaterThan(m.segundos * 0.9), reason: 'avanza');
    expect(m.avisos, 0, reason: 'un tirón no es una avería: sin aviso');
    expect(p.saltos, p.conexiones, reason: 'cada conexión pasa por el 302');
    // La pausa de 7 s pasa del umbral de fábrica (5 s): un corte, que resulta
    // no hacer falta, y el umbral sube. Ni uno más.
    expect(silencios, isNotEmpty, reason: 'el vigilante actúa');
    expect(lineas('relevo umbral'), isNotEmpty, reason: 'y aprende');
    expect(silencios.length, lessThanOrEqualTo(largo ? 6 : 1));
    expect(p.conexiones, lessThanOrEqualTo(largo ? 7 : 2));
    expect(lineas('relevo pausa'), isNotEmpty);
    // El corte de más se cose sin repetir lo ya visto.
    expect(d.cosido.hueco, 0);
    expect(d.empalmes, p.conexiones - 1);
    await d.termina();
  });
}
