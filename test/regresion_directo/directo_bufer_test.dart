import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/prefs/bufer_prefs.dart';

import '../support/escenario_directo.dart';

// El colchón de fábrica (60 s). La ráfaga del proveedor deja 10–19 s; lo demás
// se gana viendo el canal a 0,96× hasta llegar, y entonces se vuelve a 1,00×.
//
// Desde 19 s son unos 17 min a 0,96×: en la suite normal se comprueba que se
// empieza a ganar bien; la vuelta a 1,00× al llegar, en modo largo (y, con una
// ráfaga hecha a medida, en integration/player_live_buffer_rewind_e2e_test).
void main() {
  escenario(
      'bufer',
      'búfer de 60 s de fábrica con la ráfaga mayor medida (19 s): se pone a '
          '0,96× una sola vez, el colchón crece sin avisos ni vueltas atrás; '
          'en modo largo se llena y vuelve a 1,00×', (t, r) async {
    expect(await liveBufferSeconds.readOrNull(), isNull, reason: 'de fábrica');
    // En modo largo, una ráfaga que deja llegar a 60 s dentro del escenario.
    final p = ProveedorSimulado(rafaga: largo ? 56 : 19);
    final d = CanalSimulado(t, p);
    await d.empieza();
    final a = await d.mira(14, listo: () => lineas('ritmo 0.96').isNotEmpty);
    expect(lineas('bufer objetivo='), isNotEmpty);
    expect(lineas('bufer objetivo=').first, contains('objetivo=60 efectivo=60'));
    expect(lineas('ritmo 0.96'), hasLength(1), reason: 'empieza a ganar');
    expect(lineas('ritmo 0.96').single, contains('motivo=ganar'));
    final c0 = await d.numero('demuxer-cache-duration');
    final b = await d.mira(largo ? 30 : 11);
    final c1 = await d.numero('demuxer-cache-duration');
    expect(await d.numero('speed'), closeTo(0.96, 0.001));
    expect(c1, greaterThan(c0 + b.segundos * 0.04 * 0.4),
        reason: 'el colchón crece (≈0,04 s por segundo)');
    expect(c1, lessThan(c0 + b.segundos * 0.04 * 2 + 0.5),
        reason: 'y no de golpe: nadie ha recargado ni saltado');
    expect(lineas('ritmo'), hasLength(1), reason: 'sin bailar');
    d.cumple(a);
    d.cumple(b);
    expect(a.avisos + b.avisos, 0);
    r['colchon'] = '${c0.toStringAsFixed(1)} → ${c1.toStringAsFixed(1)} s';

    if (largo) {
      // Se llena: vuelta a 1,00× por haber llegado, y ahí se queda.
      final lleno =
          await d.mira(300, listo: () => lineas('ritmo 1.00').isNotEmpty);
      d.cumple(lleno);
      expect(lineas('ritmo 1.00'), hasLength(1));
      expect(lineas('ritmo 1.00').single, contains('motivo=objetivo'));
      expect(await d.numero('demuxer-cache-duration'),
          greaterThanOrEqualTo(59.5));
      var minimo = 60.0;
      final resto = await d.mira(dura(0) - d.total.segundos, cada: (_) {});
      for (final l in lineas('bufer nivel=')) {
        final v = double.tryParse(
            RegExp(r'nivel=([\d.]+)').firstMatch(l)?[1] ?? '');
        if (v != null && v > 50 && v < minimo) minimo = v;
      }
      d.cumple(resto);
      expect(resto.avisos, 0);
      expect(await d.numero('speed'), closeTo(1.0, 0.001));
      expect(lineas('ritmo').length, lessThanOrEqualTo(3),
          reason: 'lleno, no anda cambiando de ritmo');
      expect(await d.numero('demuxer-cache-duration'), greaterThan(56),
          reason: 'y lleno se queda');
      r['ritmos'] = lineas('ritmo').map((l) => l.split(' ritmo ').last).join(' | ');
    }
    r.addAll(d.cuenta());
    await d.termina();
  });
}
