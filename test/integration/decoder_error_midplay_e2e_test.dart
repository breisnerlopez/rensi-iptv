import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart';

import 'decoder_session_support.dart';

void main() {
  setUpDecoderSessionTest();

  testWidgets('la salida se rompe a mitad: respaldo y sigue donde iba',
      (tester) async {
    await playInWidget(tester, [clipItem('1')], deviceInfo: hisense);
    await until(tester, () => position.inSeconds >= 6);
    expect(applied, isEmpty, reason: 'el directo iba bien');

    // Los ajustes de red y caché del reproductor llegaron a mpv.
    final tuned = <String, String>{};
    for (final name in ['cache-on-disk', 'demuxer-readahead-secs', 'deinterlace']) {
      unawaited(port.property(name).then((v) => tuned[name] = v));
    }
    await until(tester, () => tuned.length == 3);
    expect(tuned['cache-on-disk'], 'no');
    expect(tuned['deinterlace'], 'yes');
    expect(double.parse(tuned['demuxer-readahead-secs']!), 10);

    broken = {VideoDecoderMode.direct};
    await tester.runAsync(port.mount);
    await until(tester,
        () => applied.contains('software') && position.inSeconds >= 8);

    // Un reintento en el mismo modo y después, software.
    expect(applied, ['hw_direct', 'software']);
    expect(reopened, everyElement(greaterThan(const Duration(seconds: 4))));
    expect(position.inSeconds, greaterThanOrEqualTo(8),
        reason: 'debe seguir reproduciendo');
    expect(screenHasError(tester), isFalse);
    await finish(tester);
  }, timeout: const Timeout(Duration(seconds: 120)));
}
