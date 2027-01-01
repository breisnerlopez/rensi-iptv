import 'package:flutter_test/flutter_test.dart';

import 'live_cut_support.dart';
import 'response_support.dart';

/// Directo por el relevo: quien ve la respuesta es el relevo, sin pedir nada
/// más al proveedor.
void main() {
  preparaCortes();
  for (final caso in Caso.values) {
    testWidgets('el proveedor contesta ${caso.name} en vez del canal: se dice '
        'qué pasa, queda apuntado sin datos privados y se sigue reintentando '
        '(salvo rechazo)', (t) async {
      await compruebaRespuesta(t, caso, directo: true);
    }, timeout: const Timeout(Duration(seconds: 400)));
  }
}
