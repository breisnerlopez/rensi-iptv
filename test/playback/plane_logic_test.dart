import 'dart:ui';

import 'package:flutter/painting.dart' show BoxFit;
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/plane_fallback.dart';
import 'package:rensi_iptv/playback/plane_geometry.dart';
import 'package:rensi_iptv/playback/video_surface_strategy.dart';

void main() {
  const window = Size(1920, 1080);

  group('planeRect', () {
    test('720p 16:9 llena la pantalla', () {
      expect(planeRect(window: window, video: const Size(1280, 720)),
          const Rect.fromLTWH(0, 0, 1920, 1080));
    });

    test('cine 2.39 deja bandas arriba y abajo, centrado', () {
      final r = planeRect(window: window, video: const Size(1722, 720));
      expect(r.width, 1920);
      expect(r.left, 0);
      expect(r.width / r.height, closeTo(1722 / 720, 0.01));
      expect(r.center.dy, closeTo(540, 1));
    });

    test('4:3 deja bandas a los lados', () {
      expect(planeRect(window: window, video: const Size(720, 540)),
          const Rect.fromLTWH(240, 0, 1440, 1080));
    });

    test('cover recorta fuera de la ventana', () {
      final r = planeRect(
          window: window, video: const Size(720, 540), fit: BoxFit.cover);
      expect(r.width, 1920);
      expect(r.height, 1440);
      expect(r.top, -180);
    });

    test('fill deforma hasta llenar', () {
      expect(
          planeRect(
              window: window, video: const Size(720, 540), fit: BoxFit.fill),
          const Rect.fromLTWH(0, 0, 1920, 1080));
    });

    test('sin tamaño de vídeo todavía: toda la ventana', () {
      expect(planeRect(window: window, video: Size.zero),
          const Rect.fromLTWH(0, 0, 1920, 1080));
    });

    test('sobrebarrido: margen por los cuatro lados', () {
      expect(
          planeRect(
              window: window, video: const Size(1920, 1080), overscan: 0.05),
          const Rect.fromLTWH(96, 54, 1728, 972));
    });

    test('siempre enteros y pares', () {
      for (final fit in BoxFit.values) {
        for (final v in const [Size(1722, 720), Size(853, 480), Size(33, 17)]) {
          final r = planeRect(window: window, video: v, fit: fit);
          for (final n in [r.left, r.top, r.width, r.height]) {
            expect(n % 2, 0, reason: '$fit $v → $r');
          }
        }
      }
    });
  });

  group('resolveVideoSurface', () {
    VideoSurfaceStrategy pick({
      VideoSurfaceMode mode = VideoSurfaceMode.plano,
      bool tv = true,
      bool full = true,
      bool available = true,
      String decoder = 'auto',
      bool needsTexture = false,
      bool autoUsesPlane = false,
      bool softwareOnPlane = false,
    }) =>
        resolveVideoSurface(
          mode: mode,
          isTelevision: tv,
          fullscreen: full,
          planeAvailable: available,
          decoderMode: decoder,
          titleNeedsTexture: needsTexture,
          autoUsesPlane: autoUsesPlane,
          softwareOnPlane: softwareOnPlane,
        );

    test('automática: textura salvo que el aparato diga otra cosa', () {
      expect(VideoSurfaceMode.parse(null), VideoSurfaceMode.auto);
      expect(pick(mode: VideoSurfaceMode.auto), VideoSurfaceStrategy.texture);
    });

    test('plano solo con todo a favor', () {
      expect(pick(), VideoSurfaceStrategy.hardwarePlane);
      expect(pick(mode: VideoSurfaceMode.auto, autoUsesPlane: true),
          VideoSurfaceStrategy.hardwarePlane);
      for (final s in [
        pick(tv: false),
        pick(full: false),
        pick(available: false),
        pick(decoder: 'software'),
        pick(needsTexture: true),
        pick(mode: VideoSurfaceMode.textura, autoUsesPlane: true),
      ]) {
        expect(s, VideoSurfaceStrategy.texture);
      }
    });

    test('por software en el plano, solo donde se sabe que se ve', () {
      expect(pick(decoder: 'software', softwareOnPlane: true),
          VideoSurfaceStrategy.hardwarePlane);
      for (final s in [
        pick(decoder: 'hw_copy', softwareOnPlane: true),
        pick(
            mode: VideoSurfaceMode.textura,
            decoder: 'software',
            softwareOnPlane: true),
      ]) {
        expect(s, VideoSurfaceStrategy.texture);
      }
    });

    test('un valor desconocido en la copia cae a auto', () {
      expect(VideoSurfaceMode.parse('otra'), VideoSurfaceMode.auto);
    });
  });

  group('planeFallbackFor', () {
    PlaneFallbackReason? of({
      bool attached = true,
      int tracks = 1,
      String vid = '1',
      String hwdec = 'mediacodec',
      int rotate = 0,
      String? sub,
      bool codecError = false,
    }) =>
        planeFallbackFor(PlaneSnapshot(
          attached: attached,
          videoTracks: tracks,
          vid: vid,
          hwdecCurrent: hwdec,
          rotate: rotate,
          subtitleCodec: sub,
          codecErrorWithoutFrame: codecError,
        ));

    test('todo bien, o aún sin datos', () {
      expect(of(), isNull);
      expect(of(hwdec: ''), isNull);
      expect(of(sub: 'subrip'), isNull);
    });

    test('con la superficie suelta, vid=no no es un fallo', () {
      expect(of(attached: false, vid: 'no'), isNull);
    });

    test('un canal de radio (sin vídeo) no pide respaldo', () {
      expect(of(tracks: 0, vid: 'no'), isNull);
    });

    test('códec que el hardware no admite', () {
      expect(of(vid: 'no'), PlaneFallbackReason.codecUnsupported);
      expect(of(hwdec: 'no'), PlaneFallbackReason.codecUnsupported);
    });

    test('códec no admitido en un título sin audio: mpv ya cerró el archivo', () {
      expect(of(tracks: 0, vid: 'auto', hwdec: '', codecError: true),
          PlaneFallbackReason.codecUnsupported);
      expect(of(attached: false, tracks: 0, codecError: true), isNull);
    });

    test('vídeo girado', () {
      expect(of(rotate: 90), PlaneFallbackReason.rotated);
    });

    test('subtítulos de imagen', () {
      for (final c in ['hdmv_pgs_subtitle', 'dvd_subtitle', 'dvb_subtitle']) {
        expect(of(sub: c), PlaneFallbackReason.imageSubtitles);
      }
    });
  });
}
