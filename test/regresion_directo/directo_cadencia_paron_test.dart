import 'package:flutter_test/flutter_test.dart';

import '../support/escenario_directo.dart';

// Con el remedio de la cadencia puesto (ver directo_cadencia_test.dart), el
// proveedor calla dos veces seguidas: el relevo reconecta y empalma, el
// reparto de imágenes se vuelve a anclar cuando el empalme llega a la
// pantalla, y el canal no se queda parado ni pierde el remedio.
void main() {
  escenario(
      'cadencia_paron',
      '1080p a 29,97 re-temporizado y el proveedor calla dos veces seguidas: '
          'reconecta solo, vuelve a anclar en el empalme, el remedio sigue '
          'puesto, la cadencia sigue regular y la imagen no se queda parada',
      (t, r) async {
    final p = ProveedorSimulado(
        programa: Programa.p1080a2997(marcasRepetidas: 4.6), rafaga: 14);
    final d = CanalSimulado(t, p, tvConPlano: true, pistaTarda: 1.4);
    await d.empieza();
    await d.mira(30, listo: () => d.remedio().length >= 2);
    expect(d.remedio(), [
      'cadencia remedio=retemporiza camino=plano fps=29.97',
      'cadencia reancla=inicio resultado=ok',
    ]);

    final reloj = Stopwatch()..start();
    var vueltas = 0;
    do {
      vueltas++;
      final anclas = d.remedio().where((l) => l.contains('=empalme')).length;
      final antes = p.conexiones;
      // Calla la conexión (abierta, sin datos) lo justo para que el relevo la
      // dé por cortada (5 s de fábrica), vuelve, y calla otra vez.
      p.enmudece(6);
      final uno = await d.mira(10, listo: () => p.conexiones > antes);
      // (El umbral aprende: tras un corte que no hacía falta sube, y en las
      // vueltas siguientes 6 s de silencio ya no son motivo para cortar.)
      if (vueltas == 1) {
        expect(p.conexiones, antes + 1, reason: 'reconecta solo');
      }
      d.cumple(uno, porMinuto: 12);
      d.cumple(await d.mira(3), porMinuto: 12);
      // El segundo, más largo: tras el primer corte el umbral de silencio
      // sube (a 8 s, y hasta 12), y tiene que volver a cortar de verdad.
      final medio = p.conexiones;
      p.enmudece(largo ? 16 : 13);
      final dos = await d.mira(16, listo: () => p.conexiones > medio);
      d.cumple(dos, porMinuto: 12);
      d.cumple(await d.mira(2), porMinuto: 12);
      r['conexiones_en_dos_parones'] = p.conexiones - antes;
      if (vueltas == 1) {
        expect(p.conexiones - antes, 2,
            reason: 'dos parones, dos reconexiones (una cada vez)');
      }
      expect(p.conexiones - antes, lessThanOrEqualTo(2));
      if (p.conexiones == antes) {
        // Ni cortó ni empalmó: no hay nada que volver a anclar.
        (await d.cadencia(10)).regular();
        continue;
      }
      // El empalme llega a la pantalla y se vuelve a anclar: la cadencia se
      // mide A TRAVÉS de ese re-anclaje (antes, durante y 4 s después). Un
      // re-anclaje que deje el remedio quitado más de la cuenta cae aquí.
      // (El del primer empalme puede haber pasado ya durante el segundo
      // parón: se espera al siguiente, que acaba de empalmar.)
      int empalmes() =>
          d.remedio().where((l) => l.contains('=empalme')).length;
      final ya = empalmes();
      final c = await d.cadencia(vueltas == 1 ? 50 : 25,
          hasta: () => empalmes() > ya, despues: largo ? 10 : 4);
      r['cadencia_a_traves_del_empalme'] = '$c';
      final nuevas = d
          .remedio()
          .where((l) => l.contains('=empalme'))
          .skip(anclas)
          .toList();
      expect(nuevas, isNotEmpty, reason: 'vuelve a anclar en el empalme');
      expect(nuevas.length, lessThanOrEqualTo(p.conexiones - antes));
      for (final l in nuevas) {
        expect(l, startsWith('cadencia reancla=empalme resultado=ok'),
            reason: 'y queda puesto');
      }
      if (vueltas == 1) {
        expect(c.anclas, greaterThanOrEqualTo(1),
            reason: 'la medida ha visto pasar el re-anclaje: $c');
      }
      expect(c.vistos, greaterThan(60), reason: '$c');
      c.regular();
      // Sigue puesto (la conmutación dura 200 ms).
      d.cumple(await d.mira(1.5), porMinuto: 12);
      expect(await d.texto('correct-pts'), 'no');
    } while (largo && reloj.elapsed.inSeconds < dura(0));

    final m = await d.mira(2);
    d.cumple(m, porMinuto: 12);
    expect(d.remedio().where((l) => l.contains('remedio=nada')), isEmpty,
        reason: 'el remedio no se quita por dos parones');
    expect(d.recargas, 0, reason: 'sin recarga completa del canal');
    expect(d.plano.where((x) => x == 'abrir'), hasLength(1));
    r.addAll({
      ...d.cuenta(),
      'vueltas': vueltas,
      'anclas': d.remedio().where((l) => l.contains('reancla=')).join(' | '),
    });
    await d.termina();
  });
}
