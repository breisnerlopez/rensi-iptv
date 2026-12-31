// Tablas estado × tecla del reproductor en TV (960×540, dpr 2).
//
// Cada fila es un test: abre el reproductor, lo lleva al estado, pulsa la tecla,
// espera 400 ms (más que los retardos de salto y de canal, 350 ms) y compara la
// foto completa:
//
//   tecla | ¿la consume Flutter? | órdenes al motor | capas | foco | ▶ o ⏸
//
// Para ver o regenerar una tabla sin comparar:
//   flutter test --dart-define=CARACT_IMPRIME=true <archivo>
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/player/player_bench.dart';

const _imprime = bool.fromEnvironment('CARACT_IMPRIME');

/// Marca, en el nombre del test, de las filas que cambiarán a propósito con la
/// capa nueva de controles de TV. Para ejecutar solo las que deben seguir
/// intactas: `--name '^(?!.*\[controles\])'`.
const marcaControles = '[controles]';

/// Teclas que la capa nueva de controles puede desviar en modo TV.
const _desviables = {
  Tecla.arriba, Tecla.abajo, Tecla.izq, Tecla.der, Tecla.ok, Tecla.okLargo, //
  Tecla.atras, Tecla.menu, Tecla.guia, Tecla.canalMas, Tecla.canalMenos,
  Tecla.playPausa, Tecla.play, Tecla.pausa, Tecla.avance, Tecla.retroceso,
  Tecla.stop, Tecla.siguiente, Tecla.info,
};

/// [cambiaConControles]: en este estado la capa nueva recibirá las teclas del
/// mando. En los demás (listas, paneles, error…) la tabla debe seguir intacta.
void tabla(
  String estado,
  Future<void> Function(PlayerBench b) prepara,
  String filas, {
  bool cambiaConControles = false,
}) {
  final esperado = <Tecla, String>{};
  for (final linea in filas.trim().split('\n')) {
    final i = linea.indexOf('|');
    esperado[Tecla.values.byName(linea.substring(0, i).trim())] =
        linea.substring(i + 1).trim();
  }
  if (!_imprime) {
    test('$estado: la tabla cubre todas las teclas', () {
      expect(esperado.keys.toSet(), Tecla.values.toSet());
    });
  }
  for (final k in Tecla.values) {
    final marca =
        cambiaConControles && _desviables.contains(k) ? ' $marcaControles' : '';
    testReproductor('$estado + ${k.name}$marca', (b) async {
      await prepara(b);
      final consumida = await b.pulsa(k);
      await b.avanza(const Duration(milliseconds: 400));
      final real = '${consumida ? 'sí' : 'no'} | ${b.foto()}';
      if (_imprime) {
        // ignore: avoid_print
        print('@@$estado@${k.name.padRight(10)} | ${real.replaceAll('@', '~')}');
      } else {
        expect(real, esperado[k]);
      }
    });
  }
}
