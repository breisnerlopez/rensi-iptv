// ignore_for_file: invalid_use_of_protected_member
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/repositories/prefs/cine_prefs.dart';
import 'package:rensi_iptv/services/cinema/cinema_device.dart';
import 'package:rensi_iptv/services/cinema/cinema_session.dart';
import 'package:rensi_iptv/services/cinema/engine_features.dart';
import 'package:rensi_iptv/services/mpv_properties.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/player/fake_player.dart';
import '../../helpers/television.dart';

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

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({});
    CinemaDevice.debugReset();
    CinemaDevice.debugNative = true;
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

  test('de fábrica tampoco cambia nada con un equipo 5.1 ni en una TV con modos',
      () async {
    await pretendTelevision(true);
    addTearDown(() => pretendTelevision(false));
    out = _bar;
    screen = _screen();
    engine.propiedades['container-fps'] = '24.000';
    await open();
    engine.videoParamsController
        .add(const VideoParams(w: 1920, h: 1080, dw: 1920, dh: 1080));
    await settle();
    for (final name in ['ao', 'audio-channels', 'audio-spdif', 'af', 'audio-delay', 'sub-delay', 'sub-visibility']) {
      expect(engine.propiedades.containsKey(name), isFalse, reason: name);
    }
    expect(native.map((c) => c.$1), isNot(contains('pon_modo')));
  });

  test('con un equipo 5.1 salen varios canales, y al quitarlo vuelve el estéreo',
      () async {
    await audioPassthroughPref.write('auto');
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
    await audioPassthroughPref.write('auto');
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

  test('en directo se reabre el canal, sin quitar y poner la pista', () async {
    await audioPassthroughPref.write('auto');
    out = _bar;
    var reopened = 0;
    final s = CinemaSession(player,
        isLive: true, titleKey: () => 't', reopenLive: () => reopened++);
    addTearDown(s.dispose);
    await s.prepare();
    await s.audio.surroundFailed();
    expect(reopened, 1);
    expect(engine.propiedades.containsKey('aid'), isFalse);
  });

  test('paso directo elegido pero sin motor que lo haga: nunca se pide', () async {
    await audioPassthroughPref.write('passthrough');
    out = _bar;
    await open();
    expect(engine.propiedades['audio-spdif'] ?? '', '');
  });

  group('vigilancia', () {
    const media = Tracks(audio: [
      AudioTrack('1', null, 'spa'),
      AudioTrack('2', null, 'eng'),
    ]);
    late bool sounds;
    late bool filterWorks;
    late double pts;

    setUp(() {
      sounds = filterWorks = true;
      pts = 0;
      MpvProperties.readOverride = (_, name) async {
        final p = engine.propiedades;
        final broken = !filterWorks && (p['af'] ?? '').isNotEmpty;
        return switch (name) {
          'aid' => broken || p['aid'] == 'no' ? 'no' : '1',
          'current-ao' => broken ? '' : p['ao'] ?? 'opensles',
          'audio-pts' => broken ? '' : '${sounds ? pts += 2 : pts}',
          _ => p[name] ?? '',
        };
      };
    });

    var reopenedLive = 0;
    var recording = false;
    Future<CinemaSession> playing(WidgetTester t, {bool live = false}) async {
      reopenedLive = 0;
      recording = false;
      final s = CinemaSession(player,
          isLive: live,
          reopenLive: () => reopenedLive++,
          isRecording: () => recording,
          titleKey: () => title,
          onSurroundFailed: () => warned++,
          onDialogueFailed: () => warned += 100);
      await s.prepare();
      engine.state = engine.state.copyWith(
          playing: true,
          tracks: media,
          duration: const Duration(hours: 2),
          position: const Duration(seconds: 5),
          playlist: Playlist([Media('a.mkv'), Media('b.mkv')]));
      return s;
    }

    Future<void> wait(WidgetTester t, int seconds) async {
      for (var i = 0; i < seconds * 2; i++) {
        await t.pump(const Duration(milliseconds: 500));
      }
    }

    void end(CinemaSession s) {
      s.dispose();
      debugDefaultTargetPlatformOverride = null;
    }

    testWidgets('sin sonido vuelve a estéreo una vez, sin bucle', (t) async {
      await audioPassthroughPref.write('auto');
      out = _bar;
      sounds = false;
      final s = await playing(t);
      await wait(t, 120);
      expect(engine.propiedades['ao'], 'opensles');
      expect(warned, 1);
      end(s);
    });

    testWidgets('el título siguiente también se vigila, desde el principio',
        (t) async {
      await audioPassthroughPref.write('auto');
      out = _bar;
      final s = await playing(t);
      await wait(t, 40);
      sounds = false;
      engine.state = engine.state.copyWith(
          playlist: Playlist(engine.state.playlist.medias, index: 1));
      engine.playlistController.add(engine.state.playlist);
      await wait(t, 12);
      expect(warned, 1);
      expect(engine.propiedades['ao'], 'opensles');
      expect(await audioSurroundFailedPref.read(), isNotEmpty);
      end(s);
    });

    testWidgets('si calla a mitad, estéreo sin condenar al equipo; al final de '
        'la película no se toca', (t) async {
      await audioPassthroughPref.write('auto');
      out = _bar;
      final s = await playing(t);
      await wait(t, 30);
      sounds = false;
      engine.state =
          engine.state.copyWith(position: const Duration(minutes: 119));
      await wait(t, 60);
      expect(warned, 0);
      engine.state =
          engine.state.copyWith(position: const Duration(minutes: 30));
      await wait(t, 60);
      expect(warned, 1);
      expect(await audioSurroundFailedPref.read(), isEmpty);
      end(s);
    });

    testWidgets('en un canal, tras cambiar de pista en caliente, un silencio '
        'no es culpa del equipo durante 90 s de reloj; después, sí', (t) async {
      await audioPassthroughPref.write('auto');
      out = _bar;
      final s = await playing(t, live: true);
      await wait(t, 30); // ya sonaba: desde aquí se mira cada 10 s
      s.audio.userSwitchedTrackHot();
      sounds = false;
      await wait(t, 80); // mpv calla lo que tenía adelantado
      expect(warned, 0);
      expect(reopenedLive, 0);
      expect(engine.propiedades['ao'], 'audiotrack,opensles');
      expect(await audioSurroundFailedPref.read(), isEmpty);
      // Sigue mudo pasado el margen: esto sí es que no suena. Por reloj, no por
      // lecturas: a los 90 s + las tres lecturas de siempre, no minutos después.
      await wait(t, 10 + 10);
      expect(warned, 1);
      expect(reopenedLive, 1);
      end(s);
    });

    testWidgets('sin cambio en caliente (canal reabierto, o vuelta de «Sin '
        'audio») no hay margen: un fallo real se arregla en segundos',
        (t) async {
      await audioPassthroughPref.write('auto');
      out = _bar;
      sounds = false;
      final s = await playing(t, live: true);
      await wait(t, 8);
      expect(warned, 1);
      expect(reopenedLive, 1);
      expect(engine.propiedades['ao'], 'opensles');
      end(s);
    });

    testWidgets('grabando un canal, ni el modo noche ni un «no suena» lo '
        'reabren ni quitan la pista', (t) async {
      await audioPassthroughPref.write('auto');
      out = _bar;
      final s = await playing(t, live: true);
      recording = true;
      await s.audio.setNight(true);
      await s.audio.setDialogue(1);
      await s.audio.surroundFailed();
      expect(reopenedLive, 0);
      expect(engine.propiedades.containsKey('aid'), isFalse);
      recording = false;
      await s.audio.setNight(false);
      expect(reopenedLive, 1);
      expect(engine.propiedades.containsKey('aid'), isFalse);
      end(s);
    });

    testWidgets('un filtro de diálogos que no arranca se quita y vuelve el sonido',
        (t) async {
      await audioDialoguePref.write(2);
      filterWorks = false;
      final s = await playing(t);
      expect(engine.propiedades['af'], isNotEmpty);
      await wait(t, 2);
      expect(engine.propiedades['af'], '');
      expect(engine.propiedades['aid'], isNot('no'), reason: 'pista reabierta');
      expect(warned, 100);
      // El centro sigue subiendo en la mezcla, y ya no se vuelve a pedir.
      expect(engine.propiedades['audio-swresample-o'], contains('center'));
      await s.audio.setDialogue(1);
      expect(engine.propiedades['af'], '');
      end(s);
    });

    testWidgets('en una radio mpv cierra el archivo: se quita el filtro y se reabre',
        (t) async {
      await audioDialoguePref.write(1);
      filterWorks = false;
      final s = await playing(t);
      engine.state = engine.state.copyWith(tracks: const Tracks());
      expect(s.audio.absorbs('Failed to open x'), isFalse);
      expect(s.audio.absorbs('Audio filter initialized failed!'), isTrue);
      await wait(t, 1);
      expect(engine.propiedades['af'], '');
      expect(engine.ordenes.where((o) => o.startsWith('open')), hasLength(1));
      expect(warned, 100);
      end(s);
    });

    testWidgets('con el filtro bien, o el sonido apagado a mano, no se toca nada',
        (t) async {
      await audioDialoguePref.write(1);
      final s = await playing(t);
      await wait(t, 5);
      expect(engine.propiedades['af'], isNotEmpty);
      filterWorks = false;
      await engine.setAudioTrack(AudioTrack.no());
      await wait(t, 5);
      expect(engine.propiedades['af'], isNotEmpty);
      expect(warned, 0);
      end(s);
    });

    test('sin el filtro en el motor, ni se pide', () async {
      EngineFeatures.debugOverride = const EngineFeatures(
          passthrough: false, equalizer: false, missing: {});
      await audioDialoguePref.write(2);
      await open();
      expect(engine.propiedades['af'] ?? '', '');
    });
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
    setUp(() => pretendTelevision(true));
    tearDown(() => pretendTelevision(false));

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
    test('en un móvil, ni con «Siempre»', () async {
      await pretendTelevision(false);
      screen = _screen();
      expect(await modesFor(mode: 'always'), isEmpty);
    });
    test('apagado, o fuera de su ámbito, no se toca nada', () async {
      screen = _screen();
      expect(await modesFor(mode: 'off'), isEmpty);
      expect(await modesFor(scope: 'vod', live: true), isEmpty);
    });
  });
}
