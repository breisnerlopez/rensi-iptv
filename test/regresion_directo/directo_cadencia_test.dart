import 'package:flutter_test/flutter_test.dart';

import '../support/escenario_directo.dart';

// El fallo visto en la TV: una señal progresiva de 1080 líneas a 29,97 cuyo
// decodificador devuelve la marca de tiempo repetida en una imagen de cada
// 4,6. Directo al plano, una de cada tantas se pisa (unas 23 por segundo, a
// tirones). El remedio (re-temporizar: `lib/playback/live_cadence.dart`) tiene
// que ponerse SOLO, y la cadencia tiene que quedar regular.
//
// Qué es de verdad aquí y qué no: el reproductor, el relevo y el decodificador
// (por software) son los de la app; la TV se simula (aparato MediaTek y lado
// nativo del plano, con salida nula) y el defecto del decodificador se pone en
// el flujo del proveedor simulado (`Programa.p1080a2997(marcasRepetidas:)`).
// La imagen en el panel de una TV de verdad no se ve desde aquí: su puerta de
// salida está en docs/dev/REGRESION-DIRECTO.md.
void main() {
  escenario(
      'cadencia',
      '1080p a 29,97 con marcas de tiempo repetidas (1 de cada 4,6): el '
          'remedio se pone solo aunque la cabecera llegue 1,4 s antes de que '
          'el reproductor tenga la pista, sin reabrir ni remontar, y la '
          'cadencia medida queda regular', (t, r) async {
    final p = ProveedorSimulado(
        programa: Programa.p1080a2997(marcasRepetidas: 4.6), rafaga: 10);
    final d = CanalSimulado(t, p, tvConPlano: true, pistaTarda: 1.4);
    await d.empieza();
    final campos = lineas('campos ');
    expect(campos, hasLength(1));
    expect(
        campos.single,
        allOf(contains('entrelazado=0'), contains('alto=1088'),
            contains('fps=29.97'), contains('primero=1')),
        reason: 'la cabecera del relevo dice la cadencia');

    // Se pone solo. (Necesita dos segundos de marcha seguida.)
    final espera = await d.mira(30, listo: () => d.remedio().length >= 2);
    r['remedio_a_los_s'] = espera.segundos.round();
    expect(d.remedio(), [
      'cadencia remedio=retemporiza camino=plano fps=29.97',
      'cadencia reancla=inicio resultado=ok',
    ]);
    expect(d.sinPista, greaterThan(0),
        reason: 'la cabecera llegó antes de que el reproductor supiera la '
            'cadencia de la pista: se esperó, no se desistió');
    expect(await d.texto('correct-pts'), 'no');
    expect(d.plano.where((m) => m == 'abrir'), hasLength(1),
        reason: 'sin remontar la salida');
    expect(p.conexiones, 1, reason: 'sin otra conexión con el proveedor');
    expect(d.recargas, 0);

    // Y la cadencia queda regular, todo el rato (en largo, con las anclas de
    // cada minuto por medio).
    final reloj = Stopwatch()..start();
    var vistos = 0, huecos = 0, apartados = 0, huecosApartados = 0;
    do {
      final c = await d.cadencia(largo ? 20 : 5);
      vistos += c.vistos;
      huecos += c.huecos;
      apartados += c.apartados;
      huecosApartados += c.huecosApartados;
      expect(c.vistos, greaterThan(largo ? 100 : 40),
          reason: 'la medida alcanza a ver pasar las imágenes: $c');
      c.regular();
      d.cumple(await d.mira(largo ? 10 : 3));
      expect(d.remedio().where((l) => l.contains('remedio=nada')), isEmpty,
          reason: 'el remedio no se quita');
    } while (largo && reloj.elapsed.inSeconds < dura(0));
    r['pasos_vistos'] = vistos;
    r['huecos_con_remedio'] = huecos;
    r['pasos_apartados'] = apartados;
    r['huecos_apartados'] = huecosApartados;
    expect(apartados, lessThanOrEqualTo((vistos + apartados) * 0.1 + 41),
        reason: 'la parte apartada por re-anclajes, acotada');
    expect(huecos, lessThanOrEqualTo(2 + (vistos * 0.003).floor()),
        reason: 'en total, fuera de los re-anclajes: 0,3 % como mucho');
    if (largo && minutosLargo >= 2) {
      expect(d.remedio().where((l) => l.contains('reancla=periodo')),
          isNotEmpty,
          reason: 'se vuelve a anclar cada minuto');
    }
    r['anclas'] = d.remedio().where((l) => l.contains('reancla=')).length;
    expect(await d.texto('correct-pts'), 'no');

    // Contraprueba del instrumento: quitando el remedio a mano, la MISMA
    // medida ve el fallo. Si esto no fallara, lo de arriba no probaría nada.
    await t.runAsync(() => d.mpv
        .setProperty('correct-pts', 'yes', waitForInitialization: false));
    await d.mira(0.5);
    final sin = await d.cadencia(3);
    r['huecos_sin_remedio'] = '${sin.huecos} de ${sin.vistos}';
    expect(sin.irregular, greaterThan(0.12),
        reason: 'sin remedio, una imagen de cada 4,6 se pisa: $sin');

    r.addAll(d.cuenta());
    expect(d.error(), isFalse);
    await d.termina();
  });
}
