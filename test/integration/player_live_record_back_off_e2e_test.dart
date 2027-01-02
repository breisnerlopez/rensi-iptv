import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';
import 'record_back_support.dart';

// «Grabar desde hace N min» de punta a punta: el ajuste encendido, el
// reproductor y el relevo de verdad. Tras un minuto viendo el canal, «Grabar»
// pregunta desde cuándo; eligiendo lo ya visto, la grabación dura ese minuto
// más lo que se grabe, con UNA conexión al proveedor.
void main() {
  preparaCortes();
  final dvr = DvrService.instance;

  testWidgets('con el ajuste apagado (de fábrica) no se escribe nada de lo ya '
      'visto y «Grabar» no pregunta', (t) async {
    await prepara(t, {});
    final d = Proveedor(t, corte: 120, rafaga: 6);
    await d.abre();
    dynamic state() => t.state(find.byType(PlayerWidget)) as dynamic;
    await d.hasta(() => d.posicion.inSeconds >= 4, 25);
    expect(Directory('${dir.path}/cache').existsSync(), isFalse);
    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await t.pump();
    expect(find.text('¿Desde cuándo grabar?'), findsNothing);
    expect(dvr.isRecording, isTrue);
    await d.hasta(() => false, 2);
    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await d.hasta(() => !dvr.saving.value, 20);
    await t.pump();
    expect(Directory('${dir.path}/cache').existsSync(), isFalse);
    expect(d.maxALaVez, 1);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 150)));
}
