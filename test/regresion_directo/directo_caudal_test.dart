import 'package:flutter_test/flutter_test.dart';

import '../support/escenario_directo.dart';

// Un canal de mucho caudal que cambia de formato a mitad de emisión (de 720p
// a 1080 entrelazado, como al entrar la publicidad o cambiar de programa).
void main() {
  escenario(
      'caudal',
      'caudal alto (16 Mbps) y cambio de resolución a mitad (720p → 1080 '
          'entrelazado): la imagen sigue, sin recargar el canal ni abrir otra '
          'conexión, y el relevo avisa del cambio de formato', (t, r) async {
    // El cambio cae 8 s después de donde empieza a verse: la ráfaga arranca
    // 10 s antes del directo, que cuando llega el reproductor va por el
    // segundo 60 (el reloj del simulador arranca con la primera petición).
    final p = ProveedorSimulado(
        programa: Programa.cambiaA1080i(largo ? 90 : 58, mbps: 16), rafaga: 10);
    final d = CanalSimulado(t, p);
    await d.empieza(imagen: 1);
    final antes = await d.texto('video-dec-params/h');
    final m = await d.mira(dura(13),
        listo: largo
            ? null
            : () => lineas('campos').length >= 2 && d.posicion.inSeconds >= 12);
    final despues = await d.texto('video-dec-params/h');
    final mbps = p.bytes * 8 / p.segundos / 1e6;
    r.addAll({
      ...d.cuenta(),
      'mbps_servidos': (mbps * 10).round() / 10,
      'alto': '$antes → $despues',
      'campos': lineas('campos').map((l) => l.split(' campos ').last).join(' | '),
    });

    d.cumple(m);
    expect(mbps, greaterThan(14), reason: 'caudal alto de verdad en la red');
    expect(antes, '720');
    expect(despues, '1080', reason: 'el motor sigue con el formato nuevo');
    expect(m.parada, lessThanOrEqualTo(2), reason: 'sin quedarse parada');
    expect(m.avance, greaterThan(m.segundos * 0.85));
    expect(m.avisos, 0);
    expect(p.conexiones, 1, reason: 'sin reconectar');
    final campos = lineas('campos');
    expect(campos, hasLength(2));
    expect(campos.first, allOf(contains('entrelazado=0'), contains('alto=720')));
    expect(campos.last, allOf(contains('entrelazado=1'), contains('alto=1088')));
    expect(campos.last, contains('primero=0'), reason: 'cambio a mitad');
    await d.termina();
  });
}
