import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';

import 'live_cut_support.dart';
import 'response_support.dart';

/// Directo SIN relevo (como una lista HLS): mpv abre directo y, al fallar, la
/// app hace una sola pregunta al proveedor.
void main() {
  preparaCortes();
  setUp(() => LiveRelay.forced = false);
  for (final caso in Caso.values) {
    testWidgets('sin relevo, el proveedor contesta ${caso.name}: se dice qué '
        'pasa, sin datos privados, y se sigue reintentando (salvo rechazo)',
        (t) async {
      await compruebaRespuesta(t, caso, directo: true);
    }, timeout: const Timeout(Duration(seconds: 400)));
  }
}
