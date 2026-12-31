import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/video_decoder_service.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart';

void main() {
  test('la configuración sigue al modo en la misma instancia', () {
    final c = SwitchableVideoConfiguration(VideoDecoderMode.direct);
    // Lo que hace media_kit al crear el controlador.
    final used = c.copyWith(vo: c.vo ?? 'gpu', hwdec: c.hwdec ?? 'auto-safe');
    expect(identical(used, c), isTrue);
    expect((used.vo, used.hwdec), ('mediacodec_embed', 'mediacodec'));

    c.mode = VideoDecoderMode.software;
    expect((used.vo, used.hwdec), ('gpu', 'no'));

    c.mode = VideoDecoderMode.copy;
    expect((c.vo, c.effectiveHwdec), ('gpu', 'auto-safe'));
  });

  test('en copia respeta el hwdec que resuelve media_kit (emulador)', () {
    final c = SwitchableVideoConfiguration(VideoDecoderMode.copy);
    expect(c.hwdec, isNull);
    c.copyWith(vo: 'gpu', hwdec: 'no');
    expect(c.effectiveHwdec, 'no');
  });
}
