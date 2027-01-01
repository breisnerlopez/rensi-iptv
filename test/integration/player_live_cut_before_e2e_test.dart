import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

void main() {
  preparaCortes();

  testWidgets('como era antes (sin el relevo): cada cierre es un fin '
      'de flujo y una recarga entera', (t) async {
    LiveRelay.forced = false;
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
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 120)));
}
