import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';

import 'live_cut_support.dart';
import 'response_support.dart';

/// Cine: mpv abre directo; con el error en pantalla y el motor parado, una
/// sola pregunta al proveedor para decir qué contesta.
void main() {
  preparaCortes();
  setUp(() => LiveRelay.forced = false);
  for (final caso in Caso.values) {
    testWidgets('cine: el proveedor contesta ${caso.name} en vez de la '
        'película: mensaje claro, apuntado y sin datos privados', (t) async {
      await compruebaRespuesta(t, caso, directo: false);
    }, timeout: const Timeout(Duration(seconds: 400)));
  }
}
