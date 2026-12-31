import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart';

void main() {
  const hisense = DeviceVideoFacts(
      isTelevision: true, hardware: 'mt5896', platform: 'merak', decoders: [
    VideoCodecInfo('c2.mtk.avc.decoder', 'video/avc', hardware: true),
    VideoCodecInfo('c2.mtk.hevc.decoder', 'video/hevc', hardware: true),
    VideoCodecInfo('c2.android.av1.decoder', 'video/av01', hardware: false),
  ]);
  const amlogic = DeviceVideoFacts(
      isTelevision: true, hardware: 'amlogic', socManufacturer: 'Amlogic');
  const phone = DeviceVideoFacts(hardware: 'qcom', platform: 'kalama');
  const direct = VideoDecoderMode.direct;
  const copy = VideoDecoderMode.copy;
  const software = VideoDecoderMode.software;

  group('automático por equipo', () {
    const cases = <String, (DeviceVideoFacts?, VideoDecoderMode, String)>{
      'Hisense MT5896': (hisense, direct, 'tv_mediatek'),
      'solo la plataforma merak': (
        DeviceVideoFacts(isTelevision: true, platform: 'Merak'),
        direct,
        'tv_mediatek'
      ),
      'solo el fabricante del SoC': (
        DeviceVideoFacts(isTelevision: true, socManufacturer: 'MediaTek'),
        direct,
        'tv_mediatek'
      ),
      'solo el nombre de sus decodificadores': (
        DeviceVideoFacts(isTelevision: true, decoders: [
          VideoCodecInfo('OMX.MTK.VIDEO.DECODER.AVC', 'video/avc',
              hardware: true)
        ]),
        direct,
        'tv_mediatek'
      ),
      'TV Amlogic': (amlogic, direct, 'tv'),
      'nombre que empieza por mt sin ser un chip': (
        DeviceVideoFacts(isTelevision: true, board: 'mtv-box'),
        direct,
        'tv'
      ),
      'emulador de TV': (
        DeviceVideoFacts(isTelevision: true, hardware: 'ranchu'),
        software,
        'emulador'
      ),
      'teléfono Snapdragon': (phone, copy, 'movil'),
      'teléfono MediaTek': (
        DeviceVideoFacts(hardware: 'mt6877', socManufacturer: 'Mediatek'),
        copy,
        'movil'
      ),
      'TV de la que no se sabe nada': (
        DeviceVideoFacts(isTelevision: true),
        direct,
        'tv_mediatek'
      ),
      'sin datos': (null, copy, 'movil'),
    };
    cases.forEach((name, c) {
      test(name, () {
        final r = chooseDecoder(facts: c.$1);
        expect((r.mode, r.reason), (c.$2, c.$3));
      });
    });
  });

  group('por códec', () {
    const cases = <String, (DeviceVideoFacts, String, String, VideoDecoderMode)>{
      'H.264 en la TV': (hisense, 'h264', 'High', direct),
      'H.264 de 10 bits en la TV': (hisense, 'h264', 'High 10', software),
      'HEVC Main 10 en la TV': (hisense, 'hevc', 'Main 10', direct),
      'HEVC 4:2:2 en la TV': (hisense, 'hevc', 'Rext', software),
      'AV1 sin hardware en esta TV': (hisense, 'av1', '', software),
      'VC-1: no hay camino de hardware': (hisense, 'vc1', '', software),
      'códec desconocido aún': (hisense, '', '', direct),
      'TV sin lista de códecs': (amlogic, 'av1', '', direct),
      'VC-1 en TV sin lista de códecs': (amlogic, 'vc1', '', software),
      // En copia mpv ya cae solo a software.
      'VC-1 en el teléfono': (phone, 'vc1', '', copy),
    };
    cases.forEach((name, c) {
      test(name, () {
        expect(
            chooseDecoder(facts: c.$1, codec: c.$2, profile: c.$3).mode, c.$4);
      });
    });
  });

  group('preferencia y memoria', () {
    VideoDecoderMode choose(DeviceVideoFacts facts,
            {String pref = 'auto',
            String device = '',
            String codec = 'h264',
            VideoDecoderMode? learned}) =>
        chooseDecoder(
                facts: facts,
                preference: pref,
                preferenceDevice: device,
                codec: codec,
                learned: learned)
            .mode;

    test('lo elegido a mano manda sobre lo aprendido', () {
      expect(choose(hisense, pref: 'software'), software);
      expect(choose(hisense, pref: 'hw_direct', learned: software), direct);
      expect(choose(phone, pref: 'hw_direct'), direct);
      expect(choose(amlogic, pref: 'hw_copy'), copy);
    });
    test('hw_copy en TV MediaTek solo si se eligió en ella', () {
      expect(choose(hisense, pref: 'hw_copy', device: hisense.deviceId), copy);
      expect(choose(hisense, pref: 'hw_copy', device: phone.deviceId), direct);
      expect(choose(hisense, pref: 'hw_copy'), direct);
      expect(choose(const DeviceVideoFacts(isTelevision: true), pref: 'hw_copy'),
          direct);
    });
    test('lo elegido en otro equipo cuenta como automático', () {
      expect(choose(phone, pref: 'hw_direct', device: hisense.deviceId), copy);
      expect(choose(phone, pref: 'software', device: hisense.deviceId), copy);
      expect(choose(hisense, pref: 'software', device: phone.deviceId), direct);
      expect(choose(phone, pref: 'hw_direct', device: phone.deviceId), direct);
    });
    test('la elección sobrevive a actualizar el sistema', () {
      const before = DeviceVideoFacts(hardware: 'qcom', sdk: 30);
      const after = DeviceVideoFacts(hardware: 'qcom', sdk: 31);
      expect(after.deviceId, before.deviceId);
      expect(after.fingerprint, isNot(before.fingerprint));
    });
    test('directo a mano con un códec imposible → software', () {
      expect(choose(hisense, pref: 'hw_direct', codec: 'vc1'), software);
    });
    test('automático usa lo aprendido', () {
      expect(choose(hisense, learned: software), software);
      expect(choose(phone, learned: direct), direct);
    });
    test('nunca aprende la copia donde pinta basura', () {
      expect(choose(hisense, learned: copy), direct);
    });
    test('un valor desconocido equivale a automático', () {
      expect(choose(hisense, pref: 'quantum'), direct);
    });
  });

  group('DecoderMemory', () {
    void fail(DecoderMemory m, String title,
            {bool codecWide = true, bool byUser = false}) =>
        m.learn(software,
            title: title,
            codec: 'h264',
            codecWide: codecWide,
            byUser: byUser);

    test('un fallo solo afecta a ese título', () {
      final m = DecoderMemory();
      fail(m, '1');
      expect(m.modeFor(title: '1', codec: 'h264'), software);
      expect(m.modeFor(title: '2', codec: 'h264'), isNull);
    });
    test('el mismo título otra vez no cuenta doble; otro título sí', () {
      final m = DecoderMemory();
      fail(m, '1');
      fail(m, '1');
      expect(m.modeFor(title: '2', codec: 'h264'), isNull);
      fail(m, '2');
      expect(m.modeFor(title: '3', codec: 'h264'), software);
      expect(m.modeFor(title: '3', codec: 'hevc'), isNull);
    });
    test('un formato raro (10 bits) no condena al códec', () {
      final m = DecoderMemory();
      fail(m, '1', codecWide: false);
      fail(m, '2', codecWide: false);
      expect(m.modeFor(title: '3', codec: 'h264'), isNull);
    });
    test('en vivo (sin título) queda en sospecha', () {
      final m = DecoderMemory();
      fail(m, '');
      fail(m, '');
      expect(m.modeFor(title: '', codec: 'h264'), isNull);
    });
    test('si el modo normal funciona se retira la sospecha', () {
      final m = DecoderMemory();
      fail(m, '1');
      expect(m.absolve('h264'), isTrue);
      expect(m.absolve('h264'), isFalse);
      fail(m, '2');
      expect(m.modeFor(title: '3', codec: 'h264'), isNull);
    });
    test('lo que dice el usuario vale a la primera', () {
      final m = DecoderMemory();
      fail(m, '1', byUser: true);
      expect(m.modeFor(title: '9', codec: 'h264'), software);
      expect(m.absolve('h264'), isFalse);
    });
    test('a los 14 días se vuelve a probar; lo que dijo el usuario se queda', () {
      var day = 1000;
      final m = DecoderMemory(null, () => day);
      fail(m, '1');
      fail(m, '2');
      day += 13;
      expect(m.modeFor(title: '1', codec: 'h264'), software);
      day += 1;
      expect(m.modeFor(title: '1', codec: 'h264'), isNull);
      expect(DecoderMemory(m.entries, () => day).entries, isEmpty);
      fail(m, '1', byUser: true);
      day += 500;
      expect(m.modeFor(title: '9', codec: 'h264'), software);
    });
    test('un reloj que retrocede no deja recuerdos eternos', () {
      var day = 1000;
      final m = DecoderMemory(null, () => day);
      fail(m, '1');
      day = 10;
      expect(m.modeFor(title: '1', codec: ''), isNull);
    });
    test('guarda como mucho 100 títulos, los últimos', () {
      final m = DecoderMemory();
      for (var i = 0; i < 130; i++) {
        fail(m, '$i', codecWide: false);
      }
      expect(m.entries.length, 100);
      expect(m.modeFor(title: '0', codec: ''), isNull);
      expect(m.modeFor(title: '129', codec: ''), software);
    });
  });

  test('isCommonPixelFormat', () {
    expect(isCommonPixelFormat('h264', 'yuv420p'), isTrue);
    expect(isCommonPixelFormat('h264', 'yuv420p10'), isFalse);
    expect(isCommonPixelFormat('hevc', 'yuv420p10'), isTrue);
    expect(isCommonPixelFormat('hevc', 'yuv422p10'), isFalse);
    expect(isCommonPixelFormat('h264', ''), isFalse);
  });

  test('fromMap tolera campos ausentes o de otro tipo', () {
    final f = DeviceVideoFacts.fromMap({
      'isTelevision': true,
      'hardware': 'mt5896',
      'platform': null,
      'abis': ['armeabi-v7a'],
      'sdk': '31',
      'decoders': ['c2.mtk.avc.decoder|video/avc|1', 'mal', 7],
    });
    expect(f.sdk, 0);
    expect(f.decoders.single.name, 'c2.mtk.avc.decoder');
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
          run(DecoderFallbackPlan(VideoDecoderMode.direct, skipCopy: true)),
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
    test('audio avanzando sin video → falla a los 8 s, no antes', () {
      expect(feed(7), DecoderVerdict.pending);
      expect(feed(1, from: 8), DecoderVerdict.failed);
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
    test('error sin datos en caché o en pausa: no corre el margen', () {
      m.noteDecoderError();
      expect(feed(30, advance: 0, buffer: 0), DecoderVerdict.pending);
      expect(feed(30, from: 31, advance: 0, playing: false),
          DecoderVerdict.pending);
      expect(feed(4, from: 62, advance: 0, buffer: 2), DecoderVerdict.failed);
    });
    test('imagen congelada con caché llena → falla', () {
      expect(feed(9, video: true, advance: 0), DecoderVerdict.pending);
      expect(feed(1, from: 10, video: true, advance: 0), DecoderVerdict.failed);
    });
    test('error del que mpv se recupera solo: funciona', () {
      m.noteDecoderError();
      expect(feed(3, video: true), DecoderVerdict.working);
    });
    test('segundo plano: el tiempo sin Surface no se acumula', () {
      feed(7);
      m.interrupt();
      expect(feed(7, from: 100), DecoderVerdict.pending);
    });
    test('reset vuelve a vigilar', () {
      feed(8);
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
