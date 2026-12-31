import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart';

void main() {
  group('resolveAutoDecoder', () {
    const cases = <String, (DeviceVideoFacts, VideoDecoderMode)>{
      'Hisense U7ESG (MT9689) sin datos de SoC': (
        DeviceVideoFacts(
            isTelevision: true, hardware: 'mt5896', platform: 'merak'),
        VideoDecoderMode.direct
      ),
      'solo la plataforma merak': (
        DeviceVideoFacts(isTelevision: true, platform: 'Merak'),
        VideoDecoderMode.direct
      ),
      'TV que solo declara el fabricante del SoC': (
        DeviceVideoFacts(isTelevision: true, socManufacturer: 'MediaTek'),
        VideoDecoderMode.direct
      ),
      'TV con chip en mayúsculas en board': (
        DeviceVideoFacts(isTelevision: true, board: 'MT8695'),
        VideoDecoderMode.direct
      ),
      'caja Amlogic': (
        DeviceVideoFacts(
            isTelevision: true,
            hardware: 'amlogic',
            board: 'oneday',
            platform: 'gxl',
            socManufacturer: 'Amlogic'),
        VideoDecoderMode.copy
      ),
      'TV cuyo nombre empieza por mt pero no es un chip': (
        DeviceVideoFacts(isTelevision: true, board: 'mtv-box'),
        VideoDecoderMode.copy
      ),
      'teléfono Snapdragon': (
        DeviceVideoFacts(
            hardware: 'qcom', platform: 'kalama', socManufacturer: 'QTI'),
        VideoDecoderMode.copy
      ),
      'teléfono MediaTek': (
        DeviceVideoFacts(
            hardware: 'mt6877', platform: 'mt6877', socManufacturer: 'Mediatek'),
        VideoDecoderMode.copy
      ),
    };
    cases.forEach((name, c) {
      test(name, () => expect(resolveAutoDecoder(c.$1), c.$2));
    });
    test('sin datos del equipo', () {
      expect(resolveAutoDecoder(null), VideoDecoderMode.copy);
    });
  });

  test('fromMap tolera campos ausentes o de otro tipo', () {
    final f = DeviceVideoFacts.fromMap({
      'isTelevision': true,
      'hardware': 'mt5896',
      'platform': null,
      'abis': ['armeabi-v7a'],
    });
    expect(f.platform, '');
    expect(f.abis, ['armeabi-v7a']);
    expect(isCopyBackBroken(f), isTrue);
  });

  group('DecoderFallbackPlan', () {
    List<VideoDecoderMode> run(DecoderFallbackPlan p) {
      final out = [p.current];
      for (var m = p.next(); m != null; m = p.next()) {
        out.add(m);
      }
      return out;
    }

    test('directo → copia → software, y se acaba', () {
      final p = DecoderFallbackPlan(VideoDecoderMode.direct);
      expect(p.hasFallenBack, isFalse);
      expect(run(p), VideoDecoderMode.values);
      expect(p.hasFallenBack, isTrue);
      expect(p.next(), isNull);
      expect(p.current, VideoDecoderMode.software);
    });
    test('empieza por el modo resuelto y no repite ninguno', () {
      expect(run(DecoderFallbackPlan(VideoDecoderMode.copy)), [
        VideoDecoderMode.copy,
        VideoDecoderMode.direct,
        VideoDecoderMode.software,
      ]);
    });
    test('no pasa por la copia donde se sabe que pinta basura', () {
      expect(
          run(DecoderFallbackPlan(VideoDecoderMode.direct, copyBroken: true)),
          [VideoDecoderMode.direct, VideoDecoderMode.software]);
    });
  });

  group('DecoderHealthMonitor', () {
    late DecoderHealthMonitor m;
    setUp(() => m = DecoderHealthMonitor());

    /// Un muestreo por segundo; [advance] = segundos que avanza la posición.
    DecoderVerdict feed(int seconds,
        {int from = 0,
        bool video = false,
        int advance = 1,
        bool playing = true,
        bool track = true,
        double buffer = 8}) {
      var v = m.verdict;
      for (var i = 0; i <= seconds; i++) {
        v = m.add(DecoderSample(
          at: Duration(seconds: from + i),
          position: Duration(seconds: 100 + (from + i) * advance),
          playing: playing,
          hasVideoTrack: track,
          width: video ? 1920 : 0,
          height: video ? 1080 : 0,
          bufferedSecs: buffer,
        ));
      }
      return v;
    }

    test('video con avance → funciona', () {
      expect(feed(3, video: true), DecoderVerdict.working);
    });
    test('audio avanzando sin video → falla a los 5 s, no antes', () {
      expect(feed(4), DecoderVerdict.pending);
      expect(feed(1, from: 5), DecoderVerdict.failed);
    });
    test('radio (sin pista de video) nunca falla', () {
      expect(feed(60, track: false), DecoderVerdict.pending);
    });
    test('en pausa no cuenta', () {
      expect(feed(60, playing: false, advance: 0), DecoderVerdict.pending);
    });
    test('caché llena y posición congelada sin video → falla', () {
      expect(feed(9, advance: 0), DecoderVerdict.pending);
      expect(feed(1, from: 10, advance: 0), DecoderVerdict.failed);
    });
    test('sin datos en caché no se culpa al decodificador', () {
      expect(feed(60, advance: 0, buffer: 0), DecoderVerdict.pending);
    });
    test('un seek no cuenta como audio avanzando', () {
      expect(feed(20, advance: 300, buffer: 0), DecoderVerdict.pending);
    });
    test('error explícito: falla tras el margen aunque no haya pista', () {
      m.noteDecoderError();
      expect(feed(2, track: false, advance: 0), DecoderVerdict.pending);
      expect(feed(0, from: 3, track: false, advance: 0),
          DecoderVerdict.failed);
    });
    test('error del que mpv se recupera solo: funciona', () {
      m.noteDecoderError();
      expect(feed(3, video: true), DecoderVerdict.working);
    });
    test('segundo plano: el tiempo sin Surface no se acumula', () {
      feed(4);
      m.interrupt();
      expect(feed(4, from: 100), DecoderVerdict.pending);
    });
    test('reset vuelve a vigilar', () {
      feed(5);
      expect(m.verdict, DecoderVerdict.failed);
      m.reset();
      expect(feed(3, video: true, from: 50), DecoderVerdict.working);
    });
  });

  test('isVideoDecoderError', () {
    expect(isVideoDecoderError('Could not open codec.'), isTrue);
    expect(
        isVideoDecoderError('Cannot convert decoder/filter output to any '
            'format supported by the output.'),
        isTrue);
    expect(isVideoDecoderError('Failed to open http://x/movie/1.mkv'), isFalse);
    expect(isVideoDecoderError('Failed to recognize file format.'), isFalse);
  });
}
