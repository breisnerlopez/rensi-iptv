import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart';

import 'decoder_session_support.dart';

void main() {
  setUpDecoderSessionTest();

  testWidgets('TV sin respuesta de deviceInfo: directo → software, nunca copia',
      (tester) async {
    broken = {VideoDecoderMode.direct};
    // playInWidget espera a que se vea: solo ocurre tras el respaldo.
    await playInWidget(tester, [clipItem('1')]);
    expect(applied, ['software']);
    expect(position, greaterThan(Duration.zero));
    expect(screenHasError(tester), isFalse);
    await finish(tester);
  }, timeout: const Timeout(Duration(seconds: 120)));
}
