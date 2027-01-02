import 'package:flutter_test/flutter_test.dart';

import '../support/escenario_directo.dart';

// Contraprueba del instrumento. Toda la batería se apoya en `seVe()` («la
// imagen avanza» es la imagen, vista pasar). Aquí se rompe la imagen a
// propósito, con el canal y el sonido siguiendo tan normales, y `seVe()` TIENE
// que fallar. Si un día deja de fallar, el resto de la batería ya no prueba
// que haya imagen.
void main() {
  escenario(
      'contraprueba',
      'la medida de «se ve» falla cuando debe: con una imagen por segundo '
          '(el sonido y la posición siguen) y con el vídeo apagado y el '
          'sonido siguiendo; y vuelve a pasar al arreglarlo', (t, r) async {
    final p = ProveedorSimulado(rafaga: 12);
    final d = CanalSimulado(t, p);
    await d.empieza();
    Future<void> pon(String nombre, String valor) =>
        t.runAsync(() => d.mpv.setProperty(nombre, valor));

    // Tras deshacer la rotura el motor tarda un poco en volver a su paso (y
    // más con la máquina cargada): lo que se exige es que VUELVA a pasar.
    Future<void> vuelveAPasar() async {
      late Medida m;
      for (var i = 0; i < 5; i++) {
        m = await d.mira(3);
        // (Al deshacerla el motor tira de golpe las imágenes que tenía a
        // medias: se espera a un rato limpio.)
        if (m.avance >= 2 &&
            m.imagen >= 0.8 &&
            m.conVideo &&
            m.descartes <= m.avance * m.fps * 0.1) {
          break;
        }
      }
      d.seVe(m);
      expect(m.avance, greaterThanOrEqualTo(2));
    }

    final bien = await d.mira(4);
    // (Solo el instrumento: lo demás de `cumple` lo exigen los otros.)
    d.seVe(bien);
    expect(d.error(), isFalse);
    r['bien'] = '${bien.cuadros} imágenes, ${bien.imagen.toStringAsFixed(2)}';
    expect(bien.imagen, inInclusiveRange(0.9, 1.1),
        reason: 'sano, pasan todas: ni una de más ni una de menos');

    // 1. Una imagen por segundo. La posición avanza igual.
    await pon('vf', 'fps=1');
    await d.mira(1.5);
    final lenta = await d.mira(6);
    r['una_por_segundo'] =
        '${lenta.cuadros} imágenes, avanza ${lenta.avance.toStringAsFixed(1)} s';
    expect(lenta.avance, greaterThan(4), reason: 'la posición sigue');
    expect(d.error(), isFalse);
    expect(() => d.seVe(lenta), throwsA(isA<TestFailure>()),
        reason: 'una imagen por segundo NO es «se ve»');
    expect(() => d.cumple(lenta), throwsA(isA<TestFailure>()));

    // Arreglado, vuelve a pasar.
    await pon('vf', '');
    await vuelveAPasar();

    // 2. Vídeo apagado, el sonido sigue.
    await pon('vid', 'no');
    await d.mira(1);
    final sin = await d.mira(5);
    r['sin_video'] =
        '${sin.cuadros} imágenes, avanza ${sin.avance.toStringAsFixed(1)} s';
    expect(sin.avance, greaterThan(3), reason: 'el sonido sigue');
    expect(() => d.seVe(sin), throwsA(isA<TestFailure>()),
        reason: 'sin imagen y con sonido NO es «se ve»');

    await pon('vid', 'auto');
    await vuelveAPasar();
    r.addAll(p.resumen());
    await d.termina();
  });
}
