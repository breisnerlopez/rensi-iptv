import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/video_decoder_session.dart';

import 'decoder_session_support.dart';

void main() {
  setUpDecoderSessionTest();
  tearDown(VideoDecoderSession.resetForTests);

  testWidgets('salir suelta el decodificador antes de acabar la transición',
      (tester) async {
    await playInWidget(tester, [clipItem('1')], deviceInfo: hisense);
    port.hangOnRelease = true;
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    // Un segundo destino debajo no hace falta: basta con que la ruta se vaya.
    navigator.pushReplacement(
        MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await tester.pump();
    expect(port.releaseCalls, 1, reason: 'la pantalla aún no se ha ido');
    await tester.pump(const Duration(seconds: 6));
    expect(VideoDecoderSession.processStuck, isTrue);

    // Con el decodificador atascado no se abre otro encima.
    final stuckPort = port;
    final restarts = <Object?>[];
    await playInWidget(tester, [clipItem('2')],
        deviceInfo: hisense, waitForPicture: false, restarts: restarts);
    await until(tester, () => screenHasError(tester));
    expect(identical(port, stuckPort), isTrue);
    expect(restarts, isEmpty, reason: 'no sabría volver a este título');
    final retry = find.text('Intentar de Nuevo').hitTestable();
    await until(tester, () => retry.evaluate().isNotEmpty);
    await tester.tap(retry);
    await until(tester, () => restarts.isNotEmpty);

    // La TV que recibe un envío no espera a que alguien pulse: vuelve a Inicio y
    // el móvil reconecta. Con tope, para no reiniciarse sin fin.
    restarts.clear();
    for (var i = 0; i < 3; i++) {
      await playInWidget(tester, [clipItem('cast$i')],
          deviceInfo: hisense,
          waitForPicture: false,
          restarts: restarts,
          castReceiver: true);
      await until(tester, () => screenHasError(tester) && restarts.length > i,
          seconds: 5);
    }
    expect(restarts, [null, null]);
    await finish(tester);
  }, timeout: const Timeout(Duration(seconds: 120)));
}
