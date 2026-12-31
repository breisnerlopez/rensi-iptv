import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart';

import 'decoder_session_support.dart';

void main() {
  setUpDecoderSessionTest();

  testWidgets('ningún modo sirve: pantalla de error, y "Reintentar" recupera',
      (tester) async {
    broken = VideoDecoderMode.values.toSet();
    await playInWidget(tester, [clipItem('1')],
        deviceInfo: amlogic, waitForPicture: false);
    await until(tester, () => screenHasError(tester));
    expect(applied, ['software']);
    expect(screenHasError(tester), isTrue);

    broken = {};
    // El panel de carga lo tapa hasta su siguiente refresco.
    final retry = find.text('Intentar de nuevo').hitTestable();
    await until(tester, () => retry.evaluate().isNotEmpty);
    await tester.tap(retry);
    await until(tester, () => position.inSeconds >= 2);
    expect(applied, ['software', 'hw_direct'], reason: 'vuelve al que toca');
    expect(position.inSeconds, greaterThanOrEqualTo(2));
    expect(screenHasError(tester), isFalse);
    await finish(tester);
  }, timeout: const Timeout(Duration(seconds: 120)));
}
