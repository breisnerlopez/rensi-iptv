import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/repositories/prefs/cine_prefs.dart';
import 'package:rensi_iptv/services/cinema/cinema_device.dart';
import 'package:rensi_iptv/services/cinema/cinema_session.dart';
import 'package:rensi_iptv/services/cinema/engine_features.dart';
import 'package:rensi_iptv/services/cinema/frame_rate.dart';
import 'package:rensi_iptv/services/mpv_properties.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/player/fake_player.dart';

const _tv = {'tipo': 'altavoz', 'nombre': '', 'canales': 2};
const _bar = {
  'tipo': 'arc',
  'nombre': 'Barra',
  'canales': 6,
  'codecs': ['eac3'],
  'iec61937': true,
};
Map<String, Object> _screen({bool seamless = true}) => {
      'activo': 1,
      'modos': [
        {
          'id': 1, 'ancho': 1920, 'alto': 1080, 'hz': 60.0, //
          'suaves': seamless ? [24.0] : <double>[],
        },
        {'id': 2, 'ancho': 1920, 'alto': 1080, 'hz': 24.0, 'suaves': <double>[]},
      ],
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late FakePlayer engine;
  late Player player;
  late Map<String, Object> out;
  late Map<String, Object>? screen;
  late bool hasNight;
  late List<(String, Object?)> native;
  late int warned;
  var title = 'lista/movie/1';

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({});
    CinemaDevice.debugReset();
    CinemaDevice.debugNative = true;
    FrameRateMatcher.hintAllowed = true;
    EngineFeatures.debugOverride =
        const EngineFeatures(passthrough: false, missing: {'hdmv_pgs_subtitle'});
    engine = FakePlayer();
    player = Player(platformPlayer: engine);
    MpvProperties.readOverride =
        (_, name) async => engine.propiedades[name] ?? '';
    out = _tv;
    screen = null;
    hasNight = true;
    native = [];
    warned = 0;
    title = 'lista/movie/1';
    messenger.setMockMethodCallHandler(CinemaDevice.channel, (call) async {
      native.add((call.method, call.arguments));
      return switch (call.method) {
        'salida' => out,
        'modos' => screen,
        'sesion' => 77,
        'noche' => hasNight,
        _ => null,
      };
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(CinemaDevice.channel, null);
    MpvProperties.readOverride = null;
    EngineFeatures.debugOverride = null;
    CinemaDevice.debugReset();
    debugDefaultTargetPlatformOverride = null;
  });

  Future<CinemaSession> open({bool live = false}) async {
    final s = CinemaSession(player,
        isLive: live, titleKey: () => title, onSurroundFailed: () => warned++);
    addTearDown(s.dispose);
    await s.prepare();
    return s;
  }

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

  test('de fábrica y en los altavoces no se toca el sonido', () async {
    await open();
    for (final name in ['ao', 'audio-channels', 'audio-spdif', 'af', 'audio-delay']) {
      expect(engine.propiedades.containsKey(name), isFalse, reason: name);
    }
  });

  test('con un equipo 5.1 salen varios canales, y al quitarlo vuelve el estéreo',
      () async {
    out = _bar;
    final s = await open();
    expect(engine.propiedades['ao'], 'audiotrack,opensles');
    expect(engine.propiedades['audio-channels'], '5.1,stereo');
    CinemaDevice.output.value = AudioOutput.fromMap(_tv);
    await s.audio.refresh();
    expect(engine.propiedades['ao'], 'opensles');
    expect(engine.propiedades['audio-channels'], 'auto-safe');
  });

  test('si no suena: estéreo, aviso y no se reintenta con ese equipo', () async {
    out = _bar;
    final s = await open();
    await s.audio.surroundFailed();
    expect(engine.propiedades['ao'], 'opensles');
    expect(warned, 1);
    s.dispose();
    engine.propiedades.remove('ao');
    await open();
    expect(engine.propiedades.containsKey('ao'), isFalse);
  });

  test('paso directo elegido pero sin motor que lo haga: nunca se pide', () async {
    await audioPassthroughPref.write('passthrough');
    out = _bar;
    await open();
    expect(engine.propiedades['audio-spdif'] ?? '', '');
  });

  test('cada equipo recuerda su retraso', () async {
    final s = await open();
    await s.audio.setDelay(150);
    expect(engine.propiedades['audio-delay'], '0.150');
    CinemaDevice.output.value = AudioOutput.fromMap(_bar);
    await s.audio.refresh();
    expect(engine.propiedades['audio-delay'], '0.000');
    CinemaDevice.output.value = AudioOutput.fromMap(_tv);
    await s.audio.refresh();
    expect(engine.propiedades['audio-delay'], '0.150');
  });

  test('modo noche: con el efecto del sistema, y si no lo hay, con el de Dolby',
      () async {
    final s = await open();
    await s.audio.setNight(true);
    expect(engine.propiedades['ao'], 'audiotrack,opensles');
    expect(engine.propiedades['audiotrack-session-id'], '77');
    await s.audio.setNight(false);
    expect(engine.propiedades['ao'], 'opensles');
    hasNight = false;
    await s.audio.setNight(true);
    expect(engine.propiedades['ad-lavc-ac3drc'], '1');
    expect(engine.propiedades['ao'], 'opensles');
  });

  test('el retraso de los subtítulos es de cada título', () async {
    final s = await open();
    await s.setSubtitleDelay(-400);
    expect(engine.propiedades['sub-delay'], '-0.400');
    s.dispose();
    title = 'lista/movie/2';
    final other = await open();
    expect(other.subtitleDelayMs.value, 0);
    other.dispose();
    title = 'lista/movie/1';
    expect((await open()).subtitleDelayMs.value, -400);
  });

  test('mpv solo pinta los subtítulos de imagen', () async {
    await open();
    await engine.setSubtitleTrack(
        SubtitleTrack('2', null, 'spa', codec: 'dvb_subtitle'));
    await settle();
    expect(engine.propiedades['sub-visibility'], 'yes');
    await engine
        .setSubtitleTrack(SubtitleTrack('3', null, 'spa', codec: 'subrip'));
    await settle();
    expect(engine.propiedades['sub-visibility'], 'no');
  });

  group('frecuencia de la pantalla', () {
    Future<List<Object?>> modesFor(
        {String mode = 'seamless', String scope = 'all', bool live = false}) async {
      await afrModePref.write(mode);
      await afrScopePref.write(scope);
      engine.propiedades['container-fps'] = '24.000';
      final s = await open(live: live);
      engine.videoParamsController
          .add(const VideoParams(w: 1920, h: 1080, dw: 1920, dh: 1080));
      await settle();
      s.dispose();
      return [
        for (final (m, a) in native)
          if (m == 'pon_modo') a,
      ];
    }

    test('sin parpadeo si la TV puede, y al salir se devuelve', () async {
      screen = _screen();
      expect(await modesFor(), [2, 0]);
    });
    test('si habría parpadeo, solo con «Siempre»', () async {
      screen = _screen(seamless: false);
      expect(await modesFor(), isEmpty);
      expect(await modesFor(mode: 'always'), [2, 0]);
    });
    test('apagado, o fuera de su ámbito, no se toca nada', () async {
      screen = _screen();
      expect(await modesFor(mode: 'off'), isEmpty);
      expect(FrameRateMatcher.hintAllowed, isFalse);
      expect(await modesFor(scope: 'vod', live: true), isEmpty);
    });
  });
}
