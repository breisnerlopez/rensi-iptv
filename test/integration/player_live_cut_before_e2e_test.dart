import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/live_reconnect.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

void main() {
  preparaCortes();

  testWidgets('como era antes (sin reponer la conexión): cada cierre es un fin '
      'de flujo y una recarga entera', (t) async {
    LiveReconnect.options = '';
    final d = SeCorta(t);
    await d.abre();
    await ve(d, 20);
    final recargas = [
      for (final l in lineas('recarga ms='))
        int.parse(RegExp(r'ms=(\d+)').firstMatch(l)![1]!),
    ];
    debugPrint('ANTES con=${d.peticiones} fines='
        '${lineas('fin_de_flujo').length} recargas_ms=$recargas');
    expect(lineas('fin_de_flujo'), isNotEmpty);
    expect(lineas('reconexion_interna'), isEmpty);
    // Que la prueba no acabe con una recarga a medias: su apertura dejaría un
    // temporizador pendiente al cerrar.
    await d.hasta(
        () => lineas('recarga ms=').length >= lineas('reapertura').length, 15);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 120)));
}
