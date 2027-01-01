import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rensi_iptv/playback/live_relay/live_relay.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

void main() {
  preparaCortes();

  testWidgets('tras un corte, una recarga que no trae vídeo («Failed to '
      'recognize file format») no saca la pantalla de error: vuelve sola',
      (t) async {
    // Sin el relevo (apagado, o un canal que no pasa por él): la recarga es
    // cosa del reproductor.
    LiveRelay.forced = false;
    final d = SeCorta(t, aTrozos: true, basura: 2);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 3, 20);
    // Corte a los 6 s, dos recargas con basura y, a la tercera, el canal.
    await d.hasta(() => d.peticiones >= 4 && d.posicion.inSeconds >= 2, 60);
    await d.hasta(() => false, 2);
    debugPrint('BASURA con=${d.peticiones} error=${d.error()}'
        ' pos=${d.posicion.inMilliseconds}');
    expect(d.peticiones, greaterThanOrEqualTo(4));
    expect(d.error(), isFalse);
    expect(d.posicion, greaterThan(const Duration(seconds: 1)));
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 150)));
}
