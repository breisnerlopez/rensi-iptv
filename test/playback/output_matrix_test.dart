// La tabla «Decodificador × salida en TV MediaTek» de docs/PLANO-VIDEO.md: si
// cambia una decisión, cambia también la tabla.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/video_surface_strategy.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart';

void main() {
  const mediaTek =
      DeviceVideoFacts(isTelevision: true, socManufacturer: 'Mediatek');
  const other =
      DeviceVideoFacts(isTelevision: true, socManufacturer: 'Amlogic');

  /// Lo que hacen `openOnPlane` y `VideoDecoderSession` con cada par de ajustes.
  String output(DeviceVideoFacts facts, VideoSurfaceMode surface, String decoder,
      {String codec = ''}) {
    final known = isMediaTekTv(facts);
    final strategy = resolveVideoSurface(
      mode: surface,
      isTelevision: true,
      fullscreen: true,
      planeAvailable: true,
      decoderMode: decoder,
      autoUsesPlane: known,
      mpvPaintsOnPlane: known,
    );
    if (strategy == VideoSurfaceStrategy.hardwarePlane) {
      final e = PlaneEngine.of(decoder);
      return 'plano, `${e.vo}` + `${e.hwdec}`';
    }
    final mode = chooseDecoder(
            facts: facts, preference: decoder, codec: codec, forTexture: true)
        .mode;
    return 'textura, ${switch (mode) {
      VideoDecoderMode.direct => '`mediacodec_embed` + `mediacodec`',
      VideoDecoderMode.copy => '`gpu` + `auto-safe`',
      VideoDecoderMode.software => '`gpu` + `no`',
    }}';
  }

  test('cada fila de la tabla es lo que hace la app', () {
    final doc = File('docs/PLANO-VIDEO.md').readAsStringSync();
    for (final surface in VideoSurfaceMode.values) {
      for (final decoder in videoDecoderPreferences) {
        expect(
            doc,
            contains('| `${surface.name}` | `$decoder` | '
                '${output(mediaTek, surface, decoder)} |'),
            reason: '${surface.name} + $decoder');
      }
    }
  });

  test('en MediaTek mpv nunca pinta en una textura', () {
    for (final surface in VideoSurfaceMode.values) {
      for (final decoder in videoDecoderPreferences) {
        for (final codec in ['', 'h264', 'hevc', 'vc1']) {
          expect(output(mediaTek, surface, decoder, codec: codec),
              isNot(contains('textura, `gpu`')),
              reason: '${surface.name} + $decoder + $codec');
        }
      }
    }
    // Ni de respaldo.
    expect(
        DecoderFallbackPlan(VideoDecoderMode.direct,
                skipCopy: true, skipSoftware: !mpvPaintsOnTexture(mediaTek))
            .next(),
        isNull);
  });

  test('en otros chips no cambia nada', () {
    expect(output(other, VideoSurfaceMode.auto, 'auto'),
        'textura, `mediacodec_embed` + `mediacodec`');
    expect(output(other, VideoSurfaceMode.auto, 'software'),
        'textura, `gpu` + `no`');
    expect(output(other, VideoSurfaceMode.auto, 'hw_copy'),
        'textura, `gpu` + `auto-safe`');
    expect(output(other, VideoSurfaceMode.plano, 'software'),
        'textura, `gpu` + `no`');
  });
}
