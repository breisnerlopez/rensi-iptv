import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import '../support/escenario_directo.dart';

// El proveedor cierra la conexión cada poco y la siguiente vuelve a mandar la
// ráfaga: contenido ya visto. El relevo lo cose.
//
// El simulador alterna cierre limpio (FIN) y RST, pero el relevo NO los
// distingue: su cliente HTTP da los dos por un final normal cuando la
// respuesta no lleva longitud. Aquí se prueba, pues, «el proveedor cierra»; la
// diferencia entre uno y otro solo la vería mpv hablando directo (sin relevo).
void main() {
  escenario(
      'cortes',
      'canal 1080 entrelazado al que el proveedor cierra la conexión cada '
          'poco, y cuya reanudación repite 12 s ya enviados: se empalma '
          'sin repetir ni perder, sin recargar, sin aviso y con una conexión '
          'cada vez', (t, r) async {
    final p = ProveedorSimulado(programa: Programa.i1080(), rafaga: 12);
    final d = CanalSimulado(t, p);
    await d.empieza();
    final azar = Random(3);
    final reloj = Stopwatch()..start();
    final total = dura(12);
    var cortes = 0;
    while (reloj.elapsedMilliseconds < total * 1000) {
      final m = await d.mira(largo ? 20.0 + azar.nextInt(40) : 4);
      d.cumple(m);
      p.corta(rst: cortes.isOdd);
      cortes++;
    }
    final m = await d.mira(3.5);
    final cosido = d.cosido;
    r.addAll({
      ...d.cuenta(),
      'cortes': cortes,
      'empalmes_exactos': cosido.exactos,
      'descartado_ms': cosido.descartado,
      'hueco_ms': cosido.hueco,
      'desentrelaza': await d.texto('deinterlace'),
    });

    d.cumple(m);
    expect(d.total.parada, lessThanOrEqualTo(sinMotivo));
    expect(d.total.avance, greaterThan(d.total.segundos * 0.9));
    expect(d.total.avisos, 0, reason: 'el colchón cubre los cortes');
    expect((p.cortesLimpios, p.cortesRst), (cortes - cortes ~/ 2, cortes ~/ 2));
    expect(p.conexiones, cortes + 1, reason: 'una por corte, ni una más');
    expect(d.empalmes, cortes);
    // Empalme: nada perdido y, de lo repetido, todo descartado. Como lo que
    // repite es byte a byte lo mismo, se encuentra el punto exacto.
    expect(cosido.hueco, 0, reason: 'no se pierde nada');
    expect(cosido.exactos, cortes);
    expect(cosido.descartado / cortes, inInclusiveRange(7000, 13000),
        reason: 'se descarta lo repetido (la ráfaga de 12 s)');
    expect(lineas('relevo discontinuidad'), isEmpty);
    // Entrelazado: el relevo lo dice una vez (no en cada conexión), y el
    // motor decodifica 1080 líneas y las desentrelaza.
    final campos = lineas('campos');
    expect(campos, hasLength(1));
    expect(campos.single, contains('entrelazado=1'));
    expect(campos.single, contains('alto=1088'));
    expect(await d.texto('video-dec-params/h'), '1080');
    expect(await d.texto('deinterlace'), 'yes');
    await d.termina();
  });
}
