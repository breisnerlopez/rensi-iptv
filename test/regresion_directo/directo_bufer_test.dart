import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/prefs/bufer_prefs.dart';

import '../support/escenario_directo.dart';

// El búfer de fábrica (60 s) es un TOPE, no un objetivo: el directo se ve
// siempre a 1,00× y el colchón es el que deja la ráfaga del proveedor. Nunca
// se va a 0,96× para ganarlo (se notaba: fotogramas repetidos a tirones).
void main() {
  escenario(
      'bufer',
      'búfer de 60 s de fábrica con la ráfaga mayor medida (19 s): el canal '
          'va SIEMPRE a 1,00× (nunca 0,96), el colchón se queda en lo que '
          'dejó la ráfaga, ni crece ni se gasta, y no hay avisos',
      (t, r) async {
    expect(await liveBufferSeconds.readOrNull(), isNull, reason: 'de fábrica');
    final p = ProveedorSimulado(rafaga: 19);
    final d = CanalSimulado(t, p);
    await d.empieza();
    final a = await d.mira(3);
    expect(lineas('bufer tope='), isNotEmpty);
    expect(lineas('bufer tope=').first,
        allOf(contains('tope=60'), contains('ritmo=1.00')));
    final c0 = await d.numero('demuxer-cache-duration');
    final b = await d.mira(dura(7));
    final c1 = await d.numero('demuxer-cache-duration');
    r.addAll({
      ...d.cuenta(),
      'colchon': '${c0.toStringAsFixed(1)} → ${c1.toStringAsFixed(1)} s',
    });
    d.cumple(a);
    d.cumple(b);
    expect(await d.numero('speed'), closeTo(1.0, 0.001));
    expect(lineas('ritmo '), isEmpty, reason: 'el ritmo no se toca nunca');
    expect(c0, inInclusiveRange(12, 20), reason: 'lo que dejó la ráfaga');
    // En largo, 1,5 s: los clips no acumulan nada por vuelta (el sonido
    // dura lo que el vídeo), así que lo que se mueva es de la app.
    expect((c1 - c0).abs(), lessThan(largo ? 1.5 : 2.5),
        reason: 'a 1,00× el colchón ni crece ni se gasta');
    expect(b.avance, greaterThan(b.segundos * 0.95), reason: 'a su velocidad');
    expect(a.avisos + b.avisos, 0);
    expect(b.parada, lessThanOrEqualTo(sinMotivo));
    expect(p.conexiones, 1);
    await d.termina();
  });
}
