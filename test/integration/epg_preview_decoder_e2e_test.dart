import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/screens/epg/epg_preview.dart';
import 'package:rensi_iptv/services/video_decoder_session.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart';

import 'decoder_session_support.dart';
import 'player_e2e_support.dart';

/// La vista previa de la guía elige el modo con las reglas del reproductor: el de
/// copia da imagen corrupta en los televisores MediaTek, sin ningún error.
void main() {
  setUpDecoderSessionTest();
  tearDown(VideoDecoderSession.resetForTests);

  testWidgets('en MediaTek va directa y no abre sobre un decodificador atascado',
      (tester) async {
    installPlayerPluginFakes(tester);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('info.breisner.rensi.iptv/pip'),
        (call) async => call.method == 'deviceInfo' ? hisense : null);
    final preview = MediaKitPreviewPlayer();
    var open = false;
    preview.open(clip).then((_) => open = true);
    await until(tester, () => open);
    expect(port.configuration.mode, VideoDecoderMode.direct);

    port.hangOnRelease = true;
    final first = port;
    var closed = false;
    preview.close().then((_) => closed = true);
    await until(tester, () => closed, seconds: 10);
    expect(closed, isTrue, reason: 'la guía no puede quedarse esperando');
    expect(VideoDecoderSession.processStuck, isTrue);

    Object? error;
    MediaKitPreviewPlayer().open(clip).catchError((Object e) => error = e);
    await until(tester, () => error != null, seconds: 10);
    expect(error, isStateError);
    expect(identical(port, first), isTrue, reason: 'ni siquiera crea otro');
    await tester.pump(const Duration(seconds: 10)); // temporizadores de media_kit
  }, timeout: const Timeout(Duration(seconds: 90)));
}
