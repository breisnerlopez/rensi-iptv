// Tablas estado × tecla del reproductor en TV (960×540, dpr 2).
//
// Cada fila es un test: abre el reproductor, lo lleva al estado, pulsa la tecla,
// espera 400 ms (más que el retardo de canal, 350 ms; menos que el de salto, 700) y compara la
// foto completa:
//
//   tecla | ¿la consume Flutter? | órdenes al motor | capas | foco | ▶ o ⏸
//
// Para ver o regenerar una tabla sin comparar:
//   flutter test --dart-define=CARACT_IMPRIME=true <archivo>
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/player/player_bench.dart';

const _imprime = bool.fromEnvironment('CARACT_IMPRIME');

void tabla(
  String estado,
  Future<void> Function(PlayerBench b) prepara,
  String filas,
) {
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
    testReproductor('$estado + ${k.name}', (b) async {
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
