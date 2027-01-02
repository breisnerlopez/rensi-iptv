import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

// Con un libmpv sin muxers (Android) solo graba el relevo local: un canal que
// no pasa por él no ofrece «Grabar».
void main() {
  preparaCortes();

  testWidgets('una dirección `.ts` que resulta ser HLS: el relevo la manda directa: «Grabar» no se ofrece', (t) async {
    DvrService.canMuxOverride = false;
    addTearDown(() => DvrService.canMuxOverride = null);
    final d = CanalHls(t, ruta: 'c.ts', conLongitud: true);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 3, 45);
    expect(d.posicion.inSeconds, greaterThanOrEqualTo(3));
    final state = t.state(find.byType(PlayerWidget)) as dynamic;
    expect(state.debugCanRecord, isFalse);
    expect(find.byTooltip('Grabar'), findsNothing);
    // Y si aun así se pidiera, no queda grabando.
    await t.runAsync(() => state.debugToggleRecording() as Future<void>);
    await t.pump();
    expect(DvrService.instance.isRecording, isFalse);
    expect(d.error(), isFalse);
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 120)));
}
