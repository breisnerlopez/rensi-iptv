// El plano de vídeo enganchado en el PlayerWidget REAL, con el motor falso y el
// lado nativo simulado.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState, Playlist;
import 'package:media_kit_video/media_kit_video.dart' show Video;
import 'package:meta/meta.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/diagnostics/live_events.dart';
import 'package:rensi_iptv/playback/interlaced_copy.dart';
import 'package:rensi_iptv/playback/live_cadence.dart';
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';
import 'package:rensi_iptv/playback/mpv_plane_controller.dart';
import 'package:rensi_iptv/playback/plane_hookup.dart';
import 'package:rensi_iptv/playback/plane_view.dart';
import 'package:rensi_iptv/qa/qa_bridge.dart';
import 'package:rensi_iptv/qa/qa_player_probe.dart';
import 'package:rensi_iptv/services/cinema/engine_features.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/mpv_properties.dart';
import 'package:rensi_iptv/services/player_state.dart' as rensi;
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/video_decoder_service.dart';
import 'package:rensi_iptv/services/video_decoder_session.dart';
import 'package:rensi_iptv/utils/audio_handler.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:rensi_iptv/widgets/player/controls/player_links.dart';
import 'package:wakelock_plus/wakelock_plus.dart' as wl;

import '../helpers/player/fake_player.dart';
import '../helpers/player/player_bench.dart' show canales, episodios, pelicula;
import '../integration/harness.dart';
import '../integration/player_e2e_support.dart' show FakeWakelock;

const _handle = 7;

/// Motor falso con lo que el plano usa de mpv.
class _Engine extends FakePlayer {
  final commands = <String>[];
  bool _closed = false;

  @override
  bool get disposed => _closed;
  /// Solo el plano recibe un handle: `VideoController` y `MpvProperties` lo
  /// usarían con la libmpv de verdad (sin él se quedan esperando, como en
  /// `FakePlayer`).
  @override
  Future<int> get handle => '${StackTrace.current}'.contains('MpvPlaneController')
      ? Future.value(_handle)
      : Completer<int>().future;

  @override
  Future<void> command(List<String> command,
          {bool waitForInitialization = true}) async =>
      commands.add(command.join(' '));

  @override
  // ignore: must_call_super
  Future<void> dispose({bool synchronized = true}) async {
    _closed = true;
    for (final f in release) {
      await f();
    }
    ordenes.add('dispose');
  }
}

class _Audio extends MyAudioHandler {
  _Audio(this.engine);
  final _Engine engine;
  @override
  void setPlayer(Player? player) {
    player?.platform = engine;
    super.setPlayer(player);
  }
}

/// `testWidgets` sin el aviso interno que media_kit da al crear sus controles en
/// modo depuración (ver `player_bench.dart`).
@isTest
void testPlane(String name, Future<void> Function(WidgetTester t) body) =>
    testWidgets(name, (t) async {
      final original = FlutterError.onError;
      FlutterError.onError = (d) {
        if (d.exceptionAsString().contains('MaterialVideoControlsTheme')) return;
        original?.call(d);
      };
      try {
        await body(t);
      } finally {
        FlutterError.onError = original;
      }
    });

void main() {
  late _Engine engine;
  late List<MethodCall> native;
  late Map<String, String> props;
  var answers = true;

  // Lo que se ve en la superficie: cambia en cada lectura, salvo con [frozen].
  var frozen = false;
  var sampleCode = 0;
  var samples = 0;

  List<String> names() => [for (final c in native) c.method];

  setUpAll(MediaKit.ensureInitialized);
  // El libmpv que lleva la app en Android no trae `pgssub`; el de escritorio, sí.
  setUp(() => EngineFeatures.debugOverride = const EngineFeatures(
      passthrough: false, missing: {'hdmv_pgs_subtitle'}));
  tearDown(() => EngineFeatures.debugOverride = null);
  tearDown(tearDownHarness);
  tearDown(VideoDecoderSession.resetForTests);
  tearDown(MpvPlaneController.resetForTests);
  tearDown(resetPlaneHookupForTests);
  tearDown(VideoDecoderService.resetForTests);

  Future<void> settle(WidgetTester t, [int ms = 600]) async {
    for (var i = 0; i < ms ~/ 50; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> open(WidgetTester t,
      {String surface = 'plano',
      bool tv = true,
      ContentItem? item,
      List<ContentItem>? queue,
      Map<String, Object> extra = const {},
      Map<String, Object>? facts,
      bool available = true,
      int settleMs = 6000}) async {
    await setUpHarness(prefs: {
      'ok_hint_shown_count': 4,
      if (surface.isNotEmpty) 'video_surface': surface,
      ...extra,
    }, tv: tv);
    engine = _Engine();
    native = [];
    answers = true;
    frozen = false;
    sampleCode = samples = 0;
    props = {
      'vo-configured': 'yes',
      'video-params/w': '1280',
      'vid': '1',
      'hwdec-current': 'mediacodec',
    };
    wl.wakelockPlusPlatformInstance = FakeWakelock();
    GetIt.instance.registerSingleton<MyAudioHandler>(_Audio(engine));
    AppState.currentPlaylist = Playlist(
        id: 'm', name: 'M', type: PlaylistType.m3u, createdAt: DateTime(2026));
    t.view
      ..physicalSize = const Size(1920, 1080)
      ..devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final m = t.binding.defaultBinaryMessenger;
    m.setMockStreamHandler(
        const EventChannel('dev.fluttercommunity.plus/connectivity_status'),
        MockStreamHandler.inline(onListen: (_, __) {}));
    if (facts != null) {
      m.setMockMethodCallHandler(
          const MethodChannel('info.breisner.rensi.iptv/pip'),
          (c) async => switch (c.method) {
                'deviceInfo' => facts,
                'isTelevision' => tv,
                _ => null,
              });
    }
    const codec = StandardMethodCodec();
    m.setMockMethodCallHandler(MpvPlaneController.channel, (c) async {
      native.add(c);
      switch (c.method) {
        case 'disponible':
          return available;
        case 'abrir':
          if (answers) {
            scheduleMicrotask(() => m.handlePlatformMessage(
                MpvPlaneController.channel.name,
                codec.encodeMethodCall(const MethodCall(
                    'enganchado', {'handle': _handle, 'ok': true})),
                (_) {}));
          }
          return {'ancho': 1920, 'alto': 1080};
        case 'muestra':
          samples++;
          return {
            'codigo': sampleCode,
            'luma': 90,
            'huella': sampleCode != 0 ? '-' : frozen ? 'fija' : 'f$samples',
          };
        case 'leer':
          return {
            for (final n in (c.arguments as Map)['nombres'] as List)
              n as String: props[n] ?? '',
          };
      }
      return null;
    });
    await t.pumpWidget(MaterialApp(
      navigatorKey: appNavigatorKey,
      locale: const Locale('es'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: PlayerWidget(
              contentItem: item ?? pelicula(), queue: queue)),
    ));
    await settle(t, settleMs);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await settle(t);
    await t.pump(const Duration(seconds: 20));
  }

  for (final (name, surface, tv) in const [
    ('sin tocar el ajuste', '', true),
    ('con el ajuste en textura', 'textura', true),
    ('en el teléfono, aunque la copia traiga «plano»', 'plano', false),
  ]) {
    testPlane('$name no se toca el plano', (t) async {
      await open(t, surface: surface, tv: tv);
      expect(native, isEmpty);
      expect(find.byType(PlaneVideoView), findsNothing);
      expect(find.byType(Video), findsOneWidget);
      expect(engine.ordenes, isNotEmpty);
      await close(t);
    });
  }

  testPlane('con «plano» en TV: engancha antes de abrir y no crea textura',
      (t) async {
    await open(t);
    expect(find.byType(PlaneVideoView), findsOneWidget);
    expect(find.byType(Video), findsNothing);
    expect(names(), contains('abrir'));
    expect(engine.ordenes.first, startsWith('open'));
    expect(engine.commands, contains('set deinterlace no'));
    expect(engine.commands.join(), isNot(contains('demuxer-max-bytes')));
    await close(t);
    expect(names().where((m) => m == 'cerrar'), hasLength(1));
    expect(engine.ordenes.last, 'dispose');
  });

  testPlane('en directo limita la memoria del demultiplexor', (t) async {
    await open(t, item: canales().first);
    expect(engine.commands, contains('set demuxer-max-bytes 96MiB'));
    await close(t);
  });

  testPlane('salir mientras se engancha no crea nada después', (t) async {
    await open(t, settleMs: 0);
    answers = false;
    for (var i = 0; i < 200 && !names().contains('abrir'); i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(names(), contains('abrir'));
    await close(t);
    expect(names().where((m) => m == 'cerrar').length,
        names().where((m) => m == 'abrir').length);
    expect(engine.ordenes, ['dispose']);
  });

  testPlane('si la superficie no llega, sigue con textura', (t) async {
    await open(t, settleMs: 0);
    answers = false;
    await settle(t, 11000);
    expect(find.byType(PlaneVideoView), findsNothing);
    expect(find.byType(Video), findsOneWidget);
    expect(engine.ordenes, contains(startsWith('open')));
    await close(t);
  });

  testPlane('códec no admitido: suelta el plano, avisa y reabre', (t) async {
    await open(t);
    expect(find.byType(PlaneVideoView), findsOneWidget);
    engine.state = engine.state.copyWith(
        tracks: const Tracks(video: [VideoTrack('1', null, null)]),
        position: const Duration(minutes: 7));
    props['vid'] = 'no';
    engine.ordenes.clear();
    await settle(t, 2500);
    expect(find.byType(PlaneVideoView), findsNothing);
    expect(find.byType(Video), findsOneWidget);
    expect(find.textContaining('Formato sin decodificador'), findsOneWidget);
    expect(names().where((m) => m == 'cerrar'), hasLength(1));
    expect(engine.commands.last, 'set deinterlace yes');
    expect(engine.ordenes.where((o) => o.startsWith('open')), hasLength(1));
    await close(t);
  });

  testPlane('dice por dónde va el vídeo de verdad, también tras el respaldo',
      (t) async {
    final lines = <String>[];
    final original = debugPrint;
    debugPrint = (m, {wrapWidth}) {
      if (m?.startsWith('RENSI_SALIDA') ?? false) lines.add(m!);
    };
    try {
      await open(t);
      expect(lines, ['RENSI_SALIDA pedida=plano real=plano']);
      engine.state = engine.state.copyWith(
          tracks: const Tracks(video: [VideoTrack('1', null, null)]),
          track: engine.state.track.copyWith(
              subtitle: const SubtitleTrack('3', null, 'spa',
                  codec: 'dvd_subtitle')));
      await settle(t, 1000);
      expect(lines.last,
          'RENSI_SALIDA pedida=plano real=textura motivo=imageSubtitles');
      await close(t);
    } finally {
      debugPrint = original;
    }
  });

  testPlane('subtítulos de imagen: por software y con la MISMA pista',
      (t) async {
    await open(t);
    const vobsub = SubtitleTrack('3', 'Forzados', 'spa', codec: 'dvd_subtitle');
    const tracks = Tracks(video: [
      VideoTrack('1', null, null)
    ], subtitle: [
      SubtitleTrack('2', 'Completos', 'spa', codec: 'dvd_subtitle'),
      vobsub,
    ]);
    engine.state = engine.state.copyWith(
        tracks: tracks, track: engine.state.track.copyWith(subtitle: vobsub));
    await settle(t, 1000);
    expect(find.byType(Video), findsOneWidget);
    expect(find.textContaining('Subtítulos de imagen'), findsOneWidget);
    // El archivo reabierto anuncia sus pistas.
    engine.ajustes.clear();
    // ignore: invalid_use_of_protected_member
    engine.tracksController.add(tracks);
    await settle(t);
    expect(engine.ajustes.where((a) => a.contains('sub')).last, contains('3'));
    await close(t);
  });

  testPlane('Dolby Vision perfil 5 avisa de los colores y sigue', (t) async {
    await open(t);
    // ignore: invalid_use_of_protected_member
    engine.logController.add(const PlayerLog(
        prefix: 'lavf',
        level: 'v',
        text: 'Found Dolby Vision config record: profile 5 level 6'));
    await settle(t, 200);
    expect(find.textContaining('Dolby Vision'), findsOneWidget);
    expect(find.byType(PlaneVideoView), findsOneWidget);
    await close(t);
  });

  testPlane('dos títulos seguidos: el segundo engancha tras soltar el primero',
      (t) async {
    await open(t);
    await close(t);
    final first = names();
    await open(t);
    expect(first.where((m) => m == 'abrir' || m == 'cerrar'),
        ['abrir', 'cerrar']);
    expect(find.byType(PlaneVideoView), findsOneWidget);
    await close(t);
  });

  testPlane('las balizas QA ven el reproductor también en el plano', (t) async {
    final m = t.binding.defaultBinaryMessenger;
    final lines = <String>[];
    m.setMockMethodCallHandler(QaBridge.channel, (c) async {
      if (c.method == 'info') return {'pkg': 'info.breisner.rensi.iptv.qa'};
      lines.add('${c.arguments}');
      return null;
    });
    addTearDown(() => m.setMockMethodCallHandler(QaBridge.channel, null));
    addTearDown(QaBridge.instance.resetForTest);
    await QaBridge.instance.connect();
    await open(t);
    expect(find.byType(PlaneVideoView), findsOneWidget);
    final probe = QaPlayerProbe(QaBridge.instance)..start();
    await settle(t, 1500);
    // Lo demás (`first_frame`, `stats`) lo lee de mpv en otro isolate: aquí no hay.
    expect(probe.player?.platform, same(engine));
    expect(lines.where((l) => l.contains('"state":"opening"')), isNotEmpty);
    probe.dispose();
    await close(t);
  });

  /// La cola nativa deja de contestar a lo que diga [stuck].
  void mute(WidgetTester t, {bool Function(String method)? stuck}) =>
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          MpvPlaneController.channel, (c) {
        native.add(c);
        return stuck == null || stuck(c.method)
            ? Completer<Object?>().future
            : Future.value();
      });

  Finder blockedScreen() => find.textContaining('dejó de responder');

  Future<List<String>> logged(Future<void> Function() body) async {
    final lines = <String>[];
    final original = debugPrint;
    debugPrint = (m, {wrapWidth}) {
      if (m?.startsWith('RENSI_DEC') ?? false) lines.add(m!);
    };
    try {
      await body();
    } finally {
      debugPrint = original;
    }
    return lines;
  }

  testPlane('mpv mudo a mitad: avisa en segundos y el cierre no se cuelga',
      (t) async {
    final lines = await logged(() async {
      await open(t);
      engine.state = engine.state
          .copyWith(playing: true, position: const Duration(seconds: 16));
      mute(t);
      await settle(t, 11000);
      expect(blockedScreen(), findsOneWidget);
      expect(VideoDecoderSession.processStuck, isFalse);
      await t.pumpWidget(const SizedBox());
      await settle(t, 5000);
      expect(VideoDecoderSession.processStuck, isTrue,
          reason: 'el título siguiente debe saberlo');
      expect(engine.disposed, isTrue,
          reason: 'el cierre llega al reproductor aunque el plano no suelte');
    });
    expect(lines.where((l) => l.contains('bloqueado salida=plano')),
        [contains('motivo=mpv_mudo')]);
    expect(lines.where((l) => l.contains('cierre salida=plano')),
        [contains('liberado=false')]);
  });

  testPlane('con el decodificador atascado, el siguiente avisa y no abre nada',
      (t) async {
    await open(t);
    mute(t, stuck: (m) => m == 'cerrar');
    await t.pumpWidget(const SizedBox());
    await settle(t, 5000);
    await open(t);
    expect(blockedScreen(), findsOneWidget);
    expect(names(), isNot(contains('abrir')));
    expect(engine.ordenes.where((o) => o.startsWith('open')), isEmpty);
    await t.pumpWidget(const SizedBox());
    await settle(t, 5000);
  });

  /// Lo que contesta mpv reproduciendo con normalidad y `cache-pause=no`.
  const healthy = {
    'pause': 'no',
    'paused-for-cache': 'no',
    'seeking': 'no',
    'eof-reached': 'no',
    'demuxer-cache-duration': '9.5',
    'container-fps': '23.976',
    'avsync': '0.000014',
  };

  /// [seconds] segundos en los que avanzan la posición o solo el sonido.
  Future<void> play(WidgetTester t, int seconds,
      {bool picture = true, bool sound = true, String? avsync}) async {
    if (avsync != null) props['avsync'] = avsync;
    for (var i = 0; i < seconds; i++) {
      if (sound) {
        props['audio-pts'] =
            '${(double.tryParse(props['audio-pts'] ?? '') ?? 16) + 1}';
      }
      engine.state = engine.state.copyWith(
          playing: true,
          buffering: false,
          duration: const Duration(hours: 1),
          position: engine.state.position + Duration(seconds: picture ? 1 : 0));
      await settle(t, 1000);
    }
  }

  Future<void> openPlaying(WidgetTester t) async {
    await open(t);
    props.addAll(healthy);
    await play(t, 6);
    engine.ordenes.clear();
  }

  testPlane('parado con datos: reabre una vez y, si se repite, textura',
      (t) async {
    final lines = await logged(() async {
      await openPlaying(t);
      await play(t, 14, picture: false, sound: false);
      expect(engine.ordenes.where((o) => o.startsWith('open')), hasLength(1));
      expect(find.byType(PlaneVideoView), findsOneWidget);
      await play(t, 3); // vuelve la imagen tras reabrir…
      await play(t, 14, picture: false, sound: false); // …y se para otra vez
      expect(find.byType(Video), findsOneWidget);
      expect(blockedScreen(), findsNothing);
      expect(lastVideoOutput?.reason, 'stalled');
      await close(t);
    });
    expect(lines, contains(contains('parado salida=plano accion=reabrir')));
    expect(lines, contains(contains('respaldo salida=plano motivo=stalled')));
    // El mismo título, en la misma sesión: directo a textura.
    await open(t);
    expect(names(), isNot(contains('abrir')));
    expect(find.byType(Video), findsOneWidget);
    expect(lastVideoOutput?.reason, 'titulo');
    await close(t);
  });

  const mediaTek = {'isTelevision': true, 'socManufacturer': 'Mediatek'};
  const amlogic = {'isTelevision': true, 'socManufacturer': 'Amlogic'};
  // Lo parece por sus códecs, pero no está reconocida: va por textura.
  const maybeMediaTek = {
    'isTelevision': true,
    'hardware': 'otro',
    'decoders': ['c2.mtk.avc.decoder|video/avc|1'],
  };
  for (final (name, surface, chip, plane) in const [
    ('automática en MediaTek: plano', '', mediaTek, true),
    ('automática en otro chip: textura', '', amlogic, false),
    ('«Textura» en MediaTek: textura', 'textura', mediaTek, false),
    ('«Plano» en otro chip: plano', 'plano', amlogic, true),
  ]) {
    testPlane(name, (t) async {
      await open(t, surface: surface, facts: chip);
      expect(find.byType(PlaneVideoView),
          plane ? findsOneWidget : findsNothing);
      expect(find.byType(Video), plane ? findsNothing : findsOneWidget);
      expect(lastVideoOutput?.plane, plane);
      expect(lastVideoOutput?.mode.name, surface.isEmpty ? 'auto' : surface);
      await close(t);
    });
  }

  testPlane('automática en MediaTek con la ventana opaca: textura', (t) async {
    await open(t, surface: '', facts: mediaTek, available: false);
    expect(find.byType(Video), findsOneWidget);
    expect(lastVideoOutput?.reason, 'no_disponible');
    await close(t);
  });

  testPlane('reapertura colgada con el motor mudo: el aviso no cambia de culpable',
      (t) async {
    await openPlaying(t);
    final hung = engine.aperturaColgada = Completer<void>();
    await play(t, 14, picture: false, sound: false); // reabre, y no vuelve
    mute(t);
    await settle(t, 11000);
    expect(blockedScreen(), findsOneWidget);
    final opens = engine.ordenes.where((o) => o.startsWith('open')).length;
    for (var i = 0; i < 7; i++) {
      await settle(t, 20000);
      expect(blockedScreen(), findsOneWidget, reason: 'a los ${i * 20 + 31} s');
    }
    expect(engine.ordenes.where((o) => o.startsWith('open')), hasLength(opens));
    engine.aperturaColgada = null;
    hung.complete();
    await t.pumpWidget(const SizedBox());
    await settle(t, 25000);
  });

  testPlane('corte de red: aviso de sin datos, nunca de bloqueo', (t) async {
    final lines = await logged(() async {
      await openPlaying(t);
      props['demuxer-cache-duration'] = '0.000000';
      await play(t, 40, picture: false, sound: false);
      expect(find.textContaining('Sin datos'), findsOneWidget);
      expect(find.textContaining('se ha parado'), findsNothing);
      expect(blockedScreen(), findsNothing);
      expect(engine.ordenes, isEmpty);
      props['demuxer-cache-duration'] = '8.0';
      await play(t, 4);
      expect(find.textContaining('Sin datos'), findsNothing);
      await close(t);
    });
    expect(lines.where((l) => l.contains('parado') || l.contains('bloqueado')),
        isEmpty);
  });

  for (final (name, picture, avsync) in const [
    ('la posición se queda en el último fotograma', false, null),
    ('mpv da el vídeo por terminado y la posición sigue al sonido', true, '0.0'),
  ]) {
    testPlane('sonido sin imagen a mitad ($name): reabre y luego textura',
        (t) async {
      await openPlaying(t);
      frozen = true;
      await play(t, picture ? 34 : 14, picture: picture, avsync: avsync);
      expect(engine.ordenes.where((o) => o.startsWith('open')), hasLength(1));
      expect(find.byType(PlaneVideoView), findsOneWidget);
      frozen = false;
      await play(t, 3, avsync: '0.000014');
      frozen = true;
      await play(t, picture ? 34 : 14, picture: picture, avsync: avsync);
      expect(find.byType(PlaneVideoView), findsNothing);
      expect(find.byType(Video), findsOneWidget);
      await close(t);
    });
  }

  // Medido con la libmpv de la app: tras un salto, los latidos pueden caer siempre en
  // un fotograma con `avsync` en «-0.000000», con la imagen avanzando.
  testPlane('vídeo sano con `avsync` en 0 tras un salto: no se reabre nunca',
      (t) async {
    await openPlaying(t);
    await play(t, 6, avsync: '0.000009');
    engine.state =
        engine.state.copyWith(position: const Duration(seconds: 60));
    await play(t, 2, avsync: '-0.000001');
    final lines =
        await logged(() => play(t, 11 * 60, avsync: '-0.000000'));
    expect(lines, isEmpty);
    expect(engine.ordenes.where((o) => o.startsWith('open')), isEmpty);
    expect(find.byType(PlaneVideoView), findsOneWidget);
    expect(samples, greaterThan(0));
    // Y sigue leyéndose 0: una escena quieta (créditos, un rótulo) tampoco cuenta.
    for (var i = 0; i < 5; i++) {
      frozen = true;
      await play(t, 26);
      frozen = false;
      await play(t, 4);
    }
    expect(engine.ordenes.where((o) => o.startsWith('open')), isEmpty);
    await close(t);
  });

  for (final fps in [null, '0.000000']) {
    testPlane('sin cadencia (${fps ?? 'vacía'}) y `avsync` en 0: sano no reabre, '
        'parado sí', (t) async {
      await openPlaying(t);
      props.remove('container-fps');
      if (fps != null) props['container-fps'] = fps;
      props['estimated-frame-number'] = '0';
      await play(t, 120, avsync: '-0.000000');
      expect(engine.ordenes.where((o) => o.startsWith('open')), isEmpty);
      frozen = true;
      await play(t, 34);
      expect(engine.ordenes.where((o) => o.startsWith('open')), hasLength(1));
      await close(t);
    });
  }

  testPlane('sin poder leer la superficie, `avsync` en 0 no reabre', (t) async {
    await openPlaying(t);
    sampleCode = 3;
    await play(t, 60, avsync: '0.000000');
    expect(engine.ordenes.where((o) => o.startsWith('open')), isEmpty);
    await close(t);
  });

  testPlane('con `avsync` normal no se mira la superficie', (t) async {
    await openPlaying(t);
    await play(t, 60);
    expect(samples, 0);
    await close(t);
  });

  testPlane('directo con fotogramas clave cada 14 s: volver no reabre el canal',
      (t) async {
    await open(t, item: canales().first);
    props.addAll(healthy);
    await play(t, 20);
    engine.ordenes.clear();
    await t.binding.defaultBinaryMessenger.handlePlatformMessage(
        MpvPlaneController.channel.name,
        MpvPlaneController.channel.codec.encodeMethodCall(const MethodCall(
            'enganchado', {'handle': _handle, 'ok': true})),
        (_) {});
    await play(t, 14, picture: false);
    await play(t, 6);
    expect(engine.ordenes.where((o) => o.startsWith('open')), isEmpty);
    expect(find.byType(PlaneVideoView), findsOneWidget);
    // Pero si la imagen no vuelve, sí actúa.
    await play(t, 16, picture: false);
    expect(engine.ordenes.where((o) => o.startsWith('open')), hasLength(1));
    await close(t);
  });

  testPlane(
      'la superficie se va y no vuelve sin que la app avise de que pasa '
      'detrás: el directo se para a los 3 s, y al volver la superficie sigue',
      (t) async {
    Future<void> native(String method, Map<String, Object?> args) =>
        t.binding.defaultBinaryMessenger.handlePlatformMessage(
            MpvPlaneController.channel.name,
            MpvPlaneController.channel.codec
                .encodeMethodCall(MethodCall(method, args)),
            (_) {});
    await open(t, item: canales().first);
    props.addAll(healthy);
    await play(t, 20);
    engine.ordenes.clear();
    // Un instante sin superficie (se rehace) no es irse.
    await native(
        'soltado', {'handle': _handle, 'motivo': 'superficie_destruida'});
    await settle(t, 1000);
    await native('enganchado', {'handle': _handle, 'ok': true});
    await settle(t, 4000);
    expect(engine.ordenes, isNot(contains('stop')));
    engine.ordenes.clear();
    await native(
        'soltado', {'handle': _handle, 'motivo': 'superficie_destruida'});
    await settle(t, 2500);
    expect(engine.ordenes, isNot(contains('stop')));
    await settle(t, 1000);
    expect(engine.ordenes, contains('stop'), reason: 'suelta la conexión');
    engine.ordenes.clear();
    await settle(t, 60000);
    expect(engine.ordenes.where((o) => o.startsWith('open')), isEmpty,
        reason: 'sin pantalla nadie lo reabre');
    await native('enganchado', {'handle': _handle, 'ok': true});
    await settle(t, 2000);
    expect(engine.ordenes.where((o) => o.startsWith('open')), hasLength(1));
    await close(t);
  });

  testPlane('tras 5 min bien, otra parada vuelve a reabrir', (t) async {
    await openPlaying(t);
    await play(t, 14, picture: false);
    await play(t, 320);
    await play(t, 14, picture: false);
    expect(engine.ordenes.where((o) => o.startsWith('open')), hasLength(2));
    expect(find.byType(PlaneVideoView), findsOneWidget);
    await close(t);
  });

  testPlane('la imagen no llega nunca y suena: pasa a textura', (t) async {
    await open(t);
    props
      ..addAll(healthy)
      ..['vo-configured'] = ''
      ..['video-params/w'] = '';
    engine.state = engine.state.copyWith(
        tracks: const Tracks(video: [VideoTrack('1', null, null)]));
    // ignore: invalid_use_of_protected_member
    engine.playlistController.add(engine.state.playlist.copyWith(index: 0));
    // Vuelve a la vista el enganche: título nuevo, aún sin imagen.
    await t.binding.defaultBinaryMessenger.handlePlatformMessage(
        MpvPlaneController.channel.name,
        MpvPlaneController.channel.codec.encodeMethodCall(const MethodCall(
            'enganchado', {'handle': _handle, 'ok': true})),
        (_) {});
    await play(t, 14, avsync: '0.0');
    expect(find.byType(PlaneVideoView), findsNothing);
    expect(find.byType(Video), findsOneWidget);
    await close(t);
  });

  testPlane('sin falsos avisos: normal, pausa, final y diapositivas', (t) async {
    await openPlaying(t);
    Future<void> quiet(String why) async {
      expect(engine.ordenes.where((o) => o.startsWith('open')), isEmpty,
          reason: why);
      expect(find.byType(PlaneVideoView), findsOneWidget, reason: why);
      expect(blockedScreen(), findsNothing, reason: why);
    }

    await play(t, 30);
    await quiet('normal');
    for (final k in ['pause', 'seeking', 'eof-reached', 'paused-for-cache']) {
      props[k] = 'yes';
      await play(t, 30, picture: false, sound: false);
      await quiet(k);
      props[k] = 'no';
    }
    props['container-fps'] = '0.1';
    await play(t, 30, picture: false);
    await quiet('diapositivas');
    props['container-fps'] = '25';
    engine.state =
        engine.state.copyWith(position: const Duration(minutes: 59, seconds: 35));
    await play(t, 20, avsync: '0.0');
    await quiet('el vídeo acaba antes que el sonido');
    await close(t);
  });

  // Archivos que no declaran la cadencia: mpv no da `container-fps` y su
  // `estimated-frame-number` se queda en 0 con la imagen a la vista (pedido 061).
  for (final decoder in ['auto', 'hw_copy', 'software']) {
    testPlane('sin cadencia declarada ($decoder): ni respaldo ni reapertura',
        (t) async {
      await open(t, surface: '', facts: const {
        'isTelevision': true,
        'socManufacturer': 'Mediatek'
      }, extra: {
        'video_decoder_mode': decoder
      });
      props.addAll(healthy);
      props.remove('container-fps');
      props['estimated-frame-number'] = '0';
      await play(t, 6);
      engine.ordenes.clear();
      final lines = await logged(() => play(t, 90));
      expect(lines, isEmpty);
      expect(engine.ordenes.where((o) => o.startsWith('open')), isEmpty);
      expect(find.byType(PlaneVideoView), findsOneWidget);
      expect(find.text('Intentar de nuevo'), findsNothing);
      await close(t);
    });
  }

  for (final (decoder, w, h, warns) in [
    ('software', 3840, 2160, true),
    ('software', 1920, 1080, false),
    ('auto', 3840, 2160, false),
  ]) {
    testPlane('$decoder con ${w}x$h: ${warns ? 'avisa una vez' : 'sin aviso'}',
        (t) async {
      await open(t, surface: '', facts: const {
        'isTelevision': true,
        'socManufacturer': 'Mediatek'
      }, extra: {
        'video_decoder_mode': decoder
      });
      Finder notice() => find.textContaining('no puede con este vídeo por software');
      // ignore: invalid_use_of_protected_member
      void size() => engine.videoParamsController
          .add(VideoParams(w: w, h: h, dw: w, dh: h));
      size();
      await settle(t, 500);
      expect(notice(), warns ? findsOneWidget : findsNothing);
      await settle(t, 6000);
      size(); // vuelve de INICIO o se reabre: no se repite
      await settle(t, 500);
      expect(notice(), findsNothing);
      await close(t);
    });
  }

  testPlane('cambiar la pantalla en pausa manda la geometría de cada modo',
      (t) async {
    addTearDown(() => rensi.PlayerState.videoFit.value = BoxFit.contain);
    await open(t, surface: '', facts: const {
      'isTelevision': true,
      'socManufacturer': 'Mediatek'
    }, extra: {
      'video_decoder_mode': 'software',
      'video_fit': 'contain'
    });
    // ignore: invalid_use_of_protected_member
    engine.videoParamsController
        .add(const VideoParams(w: 640, h: 480, dw: 640, dh: 480));
    engine.state = engine.state.copyWith(playing: false);
    await settle(t, 500);
    Map<Object?, Object?> sent() =>
        native.lastWhere((c) => c.method == 'geometria').arguments as Map;
    final fitted = sent();
    expect((fitted['ancho'] as int) / (fitted['alto'] as int),
        closeTo(4 / 3, 0.01));
    rensi.PlayerState.videoFit.value = BoxFit.fill;
    await settle(t, 500);
    expect((sent()['x'], sent()['y']), (0, 0));
    expect(sent()['ancho'], greaterThan(fitted['ancho'] as int));
    rensi.PlayerState.videoFit.value = BoxFit.contain;
    await settle(t, 500);
    expect(sent(), fitted);
    await close(t);
  });

  testPlane('respeta el ajuste de pantalla guardado', (t) async {
    rensi.PlayerState.videoFit.value = BoxFit.contain;
    addTearDown(() => rensi.PlayerState.videoFit.value = BoxFit.contain);
    await open(t, extra: {'video_fit': 'cover'});
    expect(rensi.PlayerState.videoFit.value, BoxFit.cover);
    await close(t);
  });

  testPlane('con «hw_copy» elegido a mano va por textura', (t) async {
    await open(t, extra: {'video_decoder_mode': 'hw_copy'});
    expect(names(), isNot(contains('abrir')));
    expect(find.byType(Video), findsOneWidget);
    await close(t);
  });

  const pgs = SubtitleTrack('3', null, 'spa', codec: 'hdmv_pgs_subtitle');
  const vobsub = SubtitleTrack('3', null, 'spa', codec: 'dvd_subtitle');
  const srt = SubtitleTrack('4', null, 'spa', codec: 'subrip');
  Tracks film(int w, int h, List<SubtitleTrack> subs) => Tracks(
      video: [VideoTrack('1', null, null, w: w, h: h, codec: 'hevc')],
      subtitle: subs);

  Future<void> announce(WidgetTester t, Tracks tracks) async {
    // Como media_kit al abrir: primero vacía las pistas (si no, dos títulos con
    // los mismos números de pista no se distinguen).
    engine.state = engine.state.copyWith(tracks: const Tracks());
    // ignore: invalid_use_of_protected_member
    engine.tracksController.add(const Tracks());
    await settle(t, 100);
    engine.ajustes.clear();
    engine.state = engine.state.copyWith(tracks: tracks);
    // ignore: invalid_use_of_protected_member
    engine.tracksController.add(tracks);
    await settle(t, 1500);
  }

  testPlane('por idioma elige la pista de texto y no la de imagen', (t) async {
    await open(t, extra: {'subtitle_track': 'spa'});
    await announce(t, film(3840, 2160, const [pgs, srt]));
    expect(engine.ajustes.where((a) => a.contains('sub')).last, contains('4'));
    expect(find.byType(PlaneVideoView), findsOneWidget);
    await close(t);
  });

  testPlane('si solo hay de imagen, sigue en el plano y lo dice', (t) async {
    await open(t, extra: {'subtitle_track': 'spa'});
    await announce(t, film(1920, 1080, const [vobsub]));
    expect(engine.ajustes.where((a) => a.contains('sub')).last,
        isNot(contains('3')));
    expect(find.textContaining('son de imagen'), findsOneWidget);
    expect(find.byType(PlaneVideoView), findsOneWidget);
    await close(t);
  });

  testPlane('en 4K, elegir una pista de imagen no pasa la película a software',
      (t) async {
    await open(t);
    await announce(t, film(3840, 2160, const [vobsub]));
    engine.state = engine.state
        .copyWith(track: engine.state.track.copyWith(subtitle: vobsub));
    // ignore: invalid_use_of_protected_member
    engine.trackController.add(engine.state.track);
    await settle(t, 1500);
    expect(find.textContaining('a esta resolución'), findsOneWidget);
    expect(find.byType(PlaneVideoView), findsOneWidget);
    expect(find.byType(Video), findsNothing);
    await close(t);
  });

  for (final (name, surface, facts) in const [
    ('MediaTek', '', mediaTek),
    ('otro chip en el plano', 'plano', amlogic),
    ('otro chip en textura', 'textura', amlogic),
  ]) {
    testPlane('PGS, que el motor no lee ($name): lo dice y no cambia nada',
        (t) async {
      await open(t,
          surface: surface, facts: facts, extra: {'subtitle_track': 'spa'});
      await announce(t, film(1920, 1080, const [pgs]));
      final only = find.textContaining('solo trae subtítulos de imagen');
      expect(only, findsOneWidget, reason: 'es la única y la quería');
      final plane = find.byType(PlaneVideoView).evaluate().length;
      expect(plane, surface == 'textura' ? 0 : 1);
      await settle(t, 6000);
      EventBus().emit('subtitle_track_changed', pgs);
      await settle(t, 1500);
      expect(only, findsOneWidget, reason: 'elegida a mano');
      expect(
          engine.ajustes.where((a) => a.contains('sub') && a.contains('3')),
          isEmpty,
          reason: 'nunca llega al motor');
      expect(find.byType(PlaneVideoView), findsNWidgets(plane));
      expect(lastVideoOutput?.plane, plane == 1);
      await close(t);
    });
  }

  testPlane('el título siguiente a uno sin códec vuelve al plano', (t) async {
    final queue = canales();
    await open(t, item: queue.first, queue: queue);
    engine.state = engine.state.copyWith(tracks: const Tracks(
        video: [VideoTrack('1', null, null, codec: 'vc1')]));
    props['vid'] = 'no';
    await settle(t, 2500);
    expect(find.byType(PlaneVideoView), findsNothing);
    // El mismo códec no merece otro intento.
    EventBus().emit('player_content_item_index_changed', 1);
    await settle(t, 1500);
    await announce(t, const Tracks(video: [VideoTrack('1', null, null, codec: 'vc1')]));
    expect(find.byType(PlaneVideoView), findsNothing);
    props['vid'] = '1';
    native.clear();
    await announce(t, const Tracks(video: [VideoTrack('1', null, null, codec: 'hevc')]));
    await settle(t, 3000);
    expect(names(), contains('abrir'));
    expect(find.byType(PlaneVideoView), findsOneWidget);
    expect(engine.ordenes.last, startsWith('open canal2'),
        reason: 'el enganche se hace antes de reabrir');
    await close(t);
  });

  /// ¿Decodifica el procesador en el último plano que se pidió?
  bool bySoftware() {
    final opened = native.lastWhere((c) => c.method == 'abrir').arguments as Map;
    if (opened['hwdec'] == 'no') expect(opened['salida'], 'gpu');
    return find.byType(PlaneVideoView).evaluate().isNotEmpty &&
        opened['hwdec'] == 'no';
  }

  for (final reopened in [false, true]) {
    testPlane(
        'tras un episodio que falló, el siguiente vuelve al plano'
        '${reopened ? ' también si se reabrió el reproductor' : ''}', (t) async {
      final eps = episodios();
      const h264 = Tracks(
          video: [VideoTrack('1', null, null, w: 1920, h: 1080, codec: 'h264')]);
      await open(t, surface: '', facts: mediaTek, item: eps[0], queue: eps);
      await announce(t, h264);
      props.addAll(healthy);
      await play(t, 6);
      await play(t, 14, picture: false);
      await play(t, 3);
      await play(t, 14, picture: false);
      await settle(t, 3000);
      expect(bySoftware(), isTrue);
      if (reopened) {
        await close(t);
        await open(t, surface: '', facts: mediaTek, item: eps[0], queue: eps);
        await announce(t, h264);
        expect(bySoftware(), isTrue, reason: 'el mismo título');
      }
      native.clear();
      EventBus().emit('player_content_item_index_changed', 1);
      await settle(t, 1500);
      await announce(t, h264);
      await settle(t, 4000);
      expect(names(), contains('abrir'));
      expect(find.byType(PlaneVideoView), findsOneWidget);
      expect(bySoftware(), isFalse);
      await close(t);
    });
  }

  group('subtítulos de imagen en MediaTek y pregunta por la imagen', () {
    Future<void> choose(WidgetTester t, SubtitleTrack sub) async {
      engine.state = engine.state
          .copyWith(track: engine.state.track.copyWith(subtitle: sub));
      // ignore: invalid_use_of_protected_member
      engine.trackController.add(engine.state.track);
      await settle(t, 1500);
    }

    testPlane('PGS en el plano: se rechaza y el vídeo sigue en hardware',
        (t) async {
      await open(t, surface: '', facts: mediaTek);
      await announce(t, film(1920, 1080, const [pgs]));
      await choose(t, pgs);
      expect(find.textContaining('solo trae subtítulos de imagen'),
          findsOneWidget);
      expect(find.byType(PlaneVideoView), findsOneWidget);
      expect(engine.ajustes.where((a) => a.contains('sub')).last,
          contains('no'));
      await close(t);
    });

    testPlane('PGS por textura: se rechaza también', (t) async {
      await open(t, surface: 'textura', facts: mediaTek);
      await announce(t, film(1920, 1080, const [pgs]));
      await choose(t, pgs);
      expect(find.textContaining('solo trae subtítulos de imagen'),
          findsOneWidget);
      expect(find.byType(Video), findsOneWidget);
      await close(t);
    });

    for (final (name, answer) in const [
      ('sin respuesta vuelve a «Automático»', null),
      ('«No» vuelve a «Automático»', false),
      ('«Sí» se queda y no se pregunta más', true),
    ]) {
      testPlane('«Software» elegido: pregunta a los 8 s; $name', (t) async {
        const extra = {'video_decoder_mode': 'software'};
        await open(t, surface: '', facts: maybeMediaTek, extra: extra);
        await announce(t, film(1920, 1080, const []));
        expect(find.byType(Video), findsOneWidget);
        await play(t, 5);
        expect(find.byType(AlertDialog), findsNothing);
        await play(t, 6);
        expect(find.text('¿Se ve bien el vídeo?'), findsOneWidget);
        switch (answer) {
          case null:
            await play(t, 16);
          case false: // OK a ciegas
            await t.sendKeyEvent(LogicalKeyboardKey.enter);
            await settle(t, 1000);
          case true:
            await t.tap(find.text('Sí, se ve bien'));
            await settle(t, 1000);
        }
        await settle(t, 3000);
        expect(find.byType(AlertDialog), findsNothing);
        expect(await UserPreferences.getVideoDecoder(),
            answer ?? false ? 'software' : 'auto');
        expect(await UserPreferences.getSoftwareDecoderOk(), answer ?? false);
        expect(find.byType(Video), findsOneWidget);
        await close(t);
      });
    }

    testPlane('«Software» con solo audio: no hay imagen por la que preguntar',
        (t) async {
      await open(t,
          surface: '',
          facts: maybeMediaTek,
          extra: {'video_decoder_mode': 'software'});
      await announce(t, const Tracks(audio: [AudioTrack('1', null, null)]));
      await play(t, 30);
      expect(find.byType(AlertDialog), findsNothing);
      expect(await UserPreferences.getVideoDecoder(), 'software');
      await close(t);
    });

    testPlane('en otro chip «Software» no pregunta', (t) async {
      await open(t,
          surface: '',
          facts: amlogic,
          extra: {'video_decoder_mode': 'software'});
      await play(t, 14);
      expect(find.byType(AlertDialog), findsNothing);
      await close(t);
    });
  });

  group('TV MediaTek: por software en el plano', () {
    Tracks video(String codec, {int w = 1920, int h = 1080}) =>
        Tracks(video: [VideoTrack('1', null, null, w: w, h: h, codec: codec)]);

    testPlane('«Software» elegido sale por el plano y no pregunta', (t) async {
      final eps = episodios();
      await open(t,
          surface: '',
          facts: mediaTek,
          item: eps.first,
          queue: eps,
          extra: {'video_decoder_mode': 'software'});
      await announce(t, video('h264'));
      props
        ..addAll(healthy)
        ..['hwdec-current'] = 'no';
      expect(bySoftware(), isTrue);
      expect(find.byType(Video), findsNothing);
      expect(engine.commands, contains('set keepaspect no'));
      expect(engine.commands, contains('set deinterlace yes'));
      expect(lastVideoOutput?.reason, 'software_gpu');
      engine.ordenes.clear();
      await play(t, 30);
      expect(find.byType(AlertDialog), findsNothing);
      expect(engine.ordenes, isEmpty, reason: '«hwdec no» aquí es lo pedido');
      native.clear();
      EventBus().emit('player_content_item_index_changed', 1);
      await settle(t, 1500);
      await announce(t, video('h264'));
      await settle(t, 3000);
      expect(names(), isNot(contains('abrir')), reason: 'sigue montado');
      expect(await UserPreferences.getVideoDecoder(), 'software');
      await close(t);
    });

    testPlane('«Hardware con copia» va por el plano y lo pinta mpv', (t) async {
      await open(t,
          surface: '',
          facts: mediaTek,
          extra: {'video_decoder_mode': 'hw_copy'});
      await announce(t, video('h264'));
      props.addAll(healthy);
      expect(find.byType(Video), findsNothing);
      final opened = native.lastWhere((c) => c.method == 'abrir').arguments;
      expect(opened, containsPair('salida', 'gpu'));
      expect(opened, containsPair('hwdec', 'mediacodec'));
      expect(engine.commands, contains('set deinterlace no'));
      expect(lastVideoOutput?.reason, 'hardware_gpu');
      await play(t, 3);
      // Y si no puede, software, como los demás.
      props['vid'] = 'no';
      await settle(t, 1200);
      props['vid'] = '1';
      await settle(t, 4000);
      expect(bySoftware(), isTrue);
      await close(t);
    });

    testPlane('en otro chip «Software» sigue por textura', (t) async {
      await open(t,
          facts: amlogic, extra: {'video_decoder_mode': 'software'});
      expect(find.byType(Video), findsOneWidget);
      expect(names(), isNot(contains('abrir')));
      await close(t);
    });

    for (final live in [false, true]) {
      testPlane(
          'el hardware no puede con el códec: software, por donde iba'
          '${live ? ' (directo)' : ''}', (t) async {
        await open(t,
            surface: '',
            facts: mediaTek,
            item: live ? canales().first : null);
        await announce(t, video('vc1'));
        // ignore: invalid_use_of_protected_member
        engine.positionController.add(const Duration(minutes: 40));
        await settle(t, 200);
        engine.ordenes.clear();
        props['vid'] = 'no';
        await settle(t, 1200);
        props
          ..['vid'] = '1'
          ..['hwdec-current'] = 'no';
        await settle(t, 4000);
        expect(bySoftware(), isTrue);
        expect(find.byType(Video), findsNothing);
        expect(find.textContaining('Formato sin decodificador'), findsOneWidget);
        final opened = engine.ordenes.where((o) => o.startsWith('open'));
        expect(opened, hasLength(1));
        if (!live) expect(opened.single, contains('@2400s'));
        await close(t);
      });
    }

    testPlane('por encima de 1080p el procesador no llega: error, no a saltos',
        (t) async {
      await open(t, surface: '', facts: mediaTek);
      await announce(t, video('vc1', w: 3840, h: 2160));
      props['vid'] = 'no';
      await settle(t, 4000);
      expect(find.textContaining('no ha podido mostrar'), findsOneWidget);
      expect(find.byType(Video), findsNothing);
      await close(t);
    });

    testPlane('si por software tampoco, error; «Intentar de nuevo» empieza por '
        'el hardware', (t) async {
      await open(t, surface: '', facts: mediaTek);
      await announce(t, video('h264'));
      props['vid'] = 'no';
      await settle(t, 9000);
      expect(find.textContaining('no ha podido mostrar'), findsOneWidget);
      expect(engine.ordenes.last, 'stop');
      expect([
        for (final c in native)
          if (c.method == 'abrir') (c.arguments as Map)['salida']
      ], [null, 'gpu']);
      props['vid'] = '1';
      await t.tap(find.text('Intentar de nuevo'));
      await settle(t, 4000);
      expect(find.byType(PlaneVideoView), findsOneWidget);
      expect(bySoftware(), isFalse);
      await close(t);
    });
  });

  group('TV MediaTek: aperturas contra el proveedor al agotarse todo', () {
    const h264 = Tracks(
        video: [VideoTrack('1', null, null, w: 1920, h: 1080, codec: 'h264')]);
    int opens() => engine.ordenes.where((o) => o.startsWith('open')).length;
    bool failed() => find.text('Intentar de nuevo').evaluate().isNotEmpty;
    void fail(String error) =>
        // ignore: invalid_use_of_protected_member
        engine.errorController.add(error);

    for (final gap in [5, 1]) {
      testPlane('parada con errores de descodificación cada $gap s: una vuelta',
          (t) async {
        final eps = episodios();
        await open(t, surface: '', facts: mediaTek, item: eps.first, queue: eps);
        await announce(t, h264);
        props.addAll(healthy);
        await play(t, 5);
        for (var i = 0; i < 200 && !failed(); i++) {
          if (i % gap == 0) fail('Error decoding video.');
          await play(t, 1, picture: false, sound: false);
        }
        expect(failed(), isTrue);
        final spent = opens();
        expect(spent, lessThanOrEqualTo(6));
        // Y el aviso se queda: nada pendiente vuelve a empezar.
        for (var i = 0; i < 100; i++) {
          await settle(t, 1000);
          expect(failed(), isTrue, reason: 'a los $i s');
        }
        expect(opens(), spent);
        await close(t);
      });
    }

    testPlane('rechazo (403) en cada apertura: los reintentos de siempre y para',
        (t) async {
      final eps = episodios();
      await open(t, surface: '', facts: mediaTek, item: eps.first, queue: eps);
      var seen = 0;
      for (var i = 0; i < 100; i++) {
        if (opens() > seen) {
          seen = opens();
          fail('Failed to open http://x/y.mkv.');
        }
        await settle(t, 1000);
      }
      expect(failed(), isTrue);
      expect(opens(), 5, reason: 'la primera y cuatro reintentos');
      await close(t);
    });
  });

  group('TV MediaTek: la textura se bloquea con HEVC', () {
    Tracks video(String codec) =>
        Tracks(video: [VideoTrack('1', null, null, w: 1920, h: 1080, codec: codec)]);

    Future<void> start(WidgetTester t, String codec,
        {String surface = '', ContentItem? item, List<ContentItem>? queue}) async {
      await open(t,
          surface: surface, facts: mediaTek, item: item, queue: queue);
      await announce(t, video(codec));
      props.addAll(healthy);
      await play(t, 6);
    }

    /// Se para, se reabre, vuelve y se para otra vez: ahí deja el hardware.
    Future<void> stallTwice(WidgetTester t) async {
      await play(t, 14, picture: false, sound: false);
      await play(t, 3);
      await play(t, 14, picture: false, sound: false);
    }

    /// Y por software tampoco.
    Future<void> exhaust(WidgetTester t) async {
      await stallTwice(t);
      expect(bySoftware(), isTrue);
      await play(t, 6);
      await stallTwice(t);
    }

    testPlane('HEVC que se para dos veces: error con «Intentar de nuevo»',
        (t) async {
      final eps = episodios();
      await start(t, 'hevc', item: eps.first, queue: eps);
      await exhaust(t);
      expect(find.byType(Video), findsNothing);
      expect(find.byType(PlaneVideoView), findsNothing);
      expect(find.textContaining('no ha podido mostrar el vídeo'),
          findsOneWidget);
      expect(engine.ordenes.last, 'stop', reason: 'que no siga sonando');
      native.clear();
      await t.tap(find.text('Intentar de nuevo'));
      await settle(t, 4000);
      expect(names(), contains('abrir'));
      expect(find.byType(PlaneVideoView), findsOneWidget);
      expect(find.textContaining('no ha podido mostrar'), findsNothing);
      await close(t);
    });

    testPlane('HEVC sin imagen de entrada: insiste una vez por el plano',
        (t) async {
      final lines = await logged(() async {
        await start(t, 'hevc');
        engine.state = engine.state.copyWith(tracks: video('hevc'));
        props['vid'] = 'no';
        await settle(t, 2500);
        expect(find.byType(Video), findsNothing);
        props['vid'] = '1';
        await settle(t, 4000);
        expect(find.byType(PlaneVideoView), findsOneWidget);
        expect(find.textContaining('no ha podido mostrar'), findsNothing);
        await close(t);
      });
      expect(lines, contains(contains('reintento salida=plano')));
      expect(lines.where((l) => l.contains('agotado')), isEmpty);
    });

    /// Nunca sonido sin imagen: o plano, o el error a la vista.
    void neverBlind() {
      final failed = find.text('Intentar de nuevo').evaluate().isNotEmpty;
      final stopped = !engine.ordenes.reversed
          .takeWhile((o) => o != 'stop')
          .any((o) => o.startsWith('open') || o == 'play');
      expect(find.byType(PlaneVideoView).evaluate().isNotEmpty ||
          failed && stopped, isTrue,
          reason: 'error=$failed ordenes=${engine.ordenes}');
    }

    Future<void> failLive(WidgetTester t) async {
      final error = find.textContaining('no ha podido mostrar');
      for (var i = 0; i < 6 && error.evaluate().isEmpty; i++) {
        await play(t, 14);
        await play(t, 24, picture: false);
        await settle(t, 4000); // lo que tarda en volver a montar
        neverBlind();
      }
      expect(error, findsOneWidget);
      expect([
        for (final c in native)
          if (c.method == 'abrir') (c.arguments as Map)['salida']
      ], [null, 'gpu'], reason: 'el hardware y después el procesador');
    }

    for (final (name, wait) in const [
      ('se reelige', null),
      ('A→B→A rápido', 100),
      ('A→B→A despacio', 6000),
    ]) {
      testPlane('canal HEVC agotado, $name: vuelve al plano', (t) async {
        final q = canales();
        await start(t, 'hevc', item: q.first, queue: q);
        await failLive(t);
        neverBlind();
        if (wait != null) {
          EventBus().emit('player_content_item_index_changed', 1);
          await settle(t, wait);
          if (wait > 1000) {
            await announce(t, video('hevc'));
            neverBlind();
          }
        }
        native.clear();
        EventBus().emit('player_content_item_index_changed', 0);
        await settle(t, 5000);
        await announce(t, video('hevc'));
        await play(t, 6);
        neverBlind();
        expect(find.byType(PlaneVideoView), findsOneWidget);
        expect(engine.ordenes.lastWhere((o) => o.startsWith('open')),
            contains('canal1'));
        // Vuelve a tener su reintento antes del error.
        props['vid'] = 'no';
        await settle(t, 2500);
        props['vid'] = '1';
        await settle(t, 4000);
        expect(find.byType(PlaneVideoView), findsOneWidget);
        await close(t);
      });
    }

    testPlane('directo HEVC agotado: ni «play» de fuera ni INICIO lo reanudan',
        (t) async {
      Future<void> life(List<AppLifecycleState> states) async {
        for (final s in states) {
          t.binding.handleAppLifecycleStateChanged(s);
          await settle(t, 500);
        }
      }

      Future<void> home() => life(const [
            AppLifecycleState.inactive,
            AppLifecycleState.hidden,
            AppLifecycleState.paused,
          ]);
      Future<void> back() => life(const [
            AppLifecycleState.hidden,
            AppLifecycleState.inactive,
            AppLifecycleState.resumed,
          ]);
      void silent(String when) {
        expect(find.text('Intentar de nuevo'), findsOneWidget, reason: when);
        expect(engine.state.playing, isFalse, reason: when);
        expect(engine.ordenes.where((o) => o.startsWith('open')), isEmpty,
            reason: when);
      }

      final q = canales();
      await start(t, 'hevc', item: q.first, queue: q);
      await failLive(t);
      engine.ordenes.clear();
      // La sesión de medios (Bluetooth, asistente) va directa al motor.
      await engine.play();
      await settle(t, 500);
      silent('play');
      await settle(t, 30000);
      silent('vigilante del directo');
      engine.emiteCompletado(true);
      await settle(t, 500);
      silent('fin de archivo');
      await engine.play();
      await home();
      await engine.play();
      await settle(t, 500);
      await back();
      await settle(t, 5000);
      silent('INICIO y volver');
      // «Intentar de nuevo» sigue sirviendo, y quita el error.
      await t.tap(find.text('Intentar de nuevo'));
      await settle(t, 5000);
      expect(find.byType(PlaneVideoView), findsOneWidget);
      expect(find.text('Intentar de nuevo'), findsNothing);
      expect(engine.state.playing, isTrue);
      await close(t);
    });

    testPlane('episodio HEVC agotado y reelegido: plano y por donde iba',
        (t) async {
      final eps = episodios();
      await start(t, 'hevc', item: eps.first, queue: eps);
      engine.state =
          engine.state.copyWith(position: const Duration(minutes: 40));
      // ignore: invalid_use_of_protected_member
      engine.positionController.add(const Duration(minutes: 40));
      await exhaust(t);
      expect(find.textContaining('no ha podido mostrar'), findsOneWidget);
      neverBlind();
      engine.state = engine.state.copyWith(position: Duration.zero);
      engine.ordenes.clear();
      EventBus().emit('player_content_item_index_changed', 0);
      await settle(t, 5000);
      neverBlind();
      expect(find.byType(PlaneVideoView), findsOneWidget);
      expect(engine.ordenes.firstWhere((o) => o.startsWith('open')),
          contains('@24'));
      await close(t);
    });

    testPlane('el reintento por el plano no pierde la posición', (t) async {
      await start(t, 'hevc');
      // ignore: invalid_use_of_protected_member
      engine.positionController.add(const Duration(minutes: 40));
      await settle(t, 200);
      // mpv ha cerrado el archivo: ya dice cero.
      engine.state = engine.state.copyWith(position: Duration.zero);
      engine.ordenes.clear();
      props['vid'] = 'no';
      await settle(t, 5000);
      expect(engine.ordenes.where((o) => o.startsWith('open')).first,
          contains('@2400s'));
      await close(t);
    });

    testPlane('H.264: por software en el plano, y si tampoco, error', (t) async {
      await start(t, 'h264');
      await stallTwice(t);
      expect(bySoftware(), isTrue);
      expect(find.textContaining('no ha podido mostrar'), findsNothing);
      await play(t, 6);
      await stallTwice(t);
      expect(find.byType(Video), findsNothing);
      expect(find.textContaining('no ha podido mostrar'), findsOneWidget);
      await close(t);
    });

    testPlane('el siguiente a un HEVC que falló vuelve a abrirse en el plano',
        (t) async {
      final eps = episodios();
      await start(t, 'hevc', item: eps.first, queue: eps);
      await exhaust(t);
      native.clear();
      EventBus().emit('player_content_item_index_changed', 1);
      await settle(t, 1500);
      await announce(t, video('hevc'));
      await settle(t, 4000);
      expect(names(), contains('abrir'));
      expect(find.byType(PlaneVideoView), findsOneWidget);
      expect(find.textContaining('no ha podido mostrar'), findsNothing);
      await close(t);
    });

    for (final (name, surface, chip, offered) in const [
      ('con «Textura» puesta en MediaTek', 'textura', mediaTek, true),
      ('en automático', '', mediaTek, false),
      ('con «Textura» en otro chip', 'textura', amlogic, false),
    ]) {
      testPlane('bloqueado sin remedio $name: '
          '${offered ? 'ofrece' : 'no ofrece'} «Automática»', (t) async {
        unawaited(VideoDecoderSession.trackClose(Completer<void>().future,
            output: 'prueba', limit: Duration.zero));
        await t.pump(const Duration(milliseconds: 10));
        expect(VideoDecoderSession.processStuck, isTrue);
        await open(t, surface: surface, facts: chip);
        final change = find.text('Cambiar a «Automática»');
        expect(change, offered ? findsOneWidget : findsNothing);
        expect(find.text('Intentar de nuevo'), findsOneWidget);
        if (offered) {
          await t.tap(change);
          await settle(t, 3000);
          expect(await UserPreferences.getVideoSurface(), 'auto');
        }
        await close(t);
      });
    }

    testPlane('en otro chip, HEVC cae a textura como siempre', (t) async {
      await open(t, facts: amlogic);
      await announce(t, video('hevc'));
      props.addAll(healthy);
      await play(t, 6);
      await stallTwice(t);
      expect(find.byType(Video), findsOneWidget);
      await close(t);
    });
  });

  group('motor sin decodificador de PGS (el de la app)', () {
    setUp(() => EngineFeatures.debugOverride = const EngineFeatures(
        passthrough: false, missing: {'hdmv_pgs_subtitle'}));
    tearDown(() => EngineFeatures.debugOverride = null);

    for (final (name, facts, surface) in [
      ('MediaTek', mediaTek, 'plano'),
      ('Amlogic', amlogic, 'plano'),
      ('textura', amlogic, 'textura'),
    ]) {
      testPlane('$name: con idioma elegido y solo PGS, lo dice una vez',
          (t) async {
        await open(t,
            surface: surface, facts: facts, extra: {'subtitle_track': 'spa'});
        await announce(t, film(1920, 1080, const [pgs]));
        expect(find.textContaining('solo trae subtítulos de imagen'), findsOneWidget);
        expect(engine.ajustes.where((a) => a.contains('sub') && a.contains('3')),
            isEmpty);
        await close(t);
      });
    }

    testPlane('elegirla a mano avisa y no saca la película del plano',
        (t) async {
      await open(t, facts: amlogic);
      await announce(t, film(1920, 1080, const [pgs]));
      EventBus().emit('subtitle_track_changed', pgs);
      await settle(t, 1500);
      expect(find.byType(PlaneVideoView), findsOneWidget);
      expect(find.textContaining('solo trae subtítulos de imagen'), findsOneWidget);
      expect(engine.ajustes.where((a) => a.contains('sub') && a.contains('3')),
          isEmpty);
      await close(t);
    });
  });

  group('forzados', () {
    const forced = SubtitleTrack('4', 'Forzados', 'spa', codec: 'subrip');
    final tracks = Tracks(
        video: film(1920, 1080, const []).video,
        audio: const [AudioTrack('1', null, 'spa')],
        subtitle: const [forced]);
    String last() => engine.ajustes.where((a) => a.contains('sub')).last;

    testPlane('de fábrica no se encienden', (t) async {
      await open(t);
      await announce(t, tracks);
      expect(last(), contains('no'));
      await close(t);
    });

    testPlane('encendidos en Ajustes, apagarlos en el reproductor dura',
        (t) async {
      await open(t, extra: {'subtitle_forced': true});
      await announce(t, tracks);
      expect(last(), contains('4'));
      EventBus().emit('subtitle_track_changed', SubtitleTrack.no());
      await settle(t, 500);
      expect(last(), contains('no'));
      // mpv repite `track-list` con cada cambio de pista.
      await announce(t, tracks);
      expect(last(), contains('no'));
      await close(t);
    });
  });

  group('TV MediaTek: canales entrelazados por copia', () {
    const mtk = {'isTelevision': true, 'socManufacturer': 'Mediatek'};
    const si = {'alto': 1088, 'mbaff': 0, 'primero': 1};
    String clave(ContentItem item) =>
        InterlacedChannels.keyOf(PlayerLinks.recallKey(item));
    setUp(LiveEvents.instance.clear);

    /// Lo que el relevo diría al leer el vídeo del canal [item].
    Future<void> campos(WidgetTester t, ContentItem item, bool interlaced,
        {bool first = true}) async {
      LiveRelay.onFields!(LiveRelay.lastOwner, item.url, interlaced,
          {...si, 'primero': first ? 1 : 0});
      await settle(t, 8000);
    }

    Map salida() =>
        native.lastWhere((c) => c.method == 'abrir').arguments as Map;
    int abiertos() => names().where((m) => m == 'abrir').length;
    Iterable<String> registro() => LiveEvents.instance.lines
        .where((l) => l.contains(' entrelazado '))
        .map((l) => l.substring(l.indexOf('entrelazado')));
    Future<List<String>> recordados() async =>
        (await SharedPreferences.getInstance())
            .getStringList('interlaced_channels') ??
        const [];

    testPlane('visto entrelazado: un solo cambio a que pinte mpv, y se recuerda',
        (t) async {
      final canal = canales().first;
      await open(t, surface: '', facts: mtk, item: canal);
      expect(salida(), isNot(contains('salida')), reason: 'directo al plano');
      expect(abiertos(), 1);
      engine.ordenes.clear();
      await campos(t, canal, true);
      expect(abiertos(), 2);
      expect(salida(), containsPair('salida', 'gpu'));
      expect(salida(), containsPair('hwdec', 'mediacodec'));
      expect(engine.commands.last, isNot('set deinterlace yes'));
      expect(engine.ordenes.where((o) => o.startsWith('open')), isEmpty,
          reason: 'el flujo abierto sigue: ni otra conexión ni corte de sonido');
      expect(find.byType(PlaneVideoView), findsOneWidget);
      expect(await recordados(), [clave(canal)]);
      expect(registro(), ['entrelazado modo=copia motivo=detectado']);
      // Otra conexión del relevo, o el flujo que alterna: ya no se toca.
      await campos(t, canal, true);
      await campos(t, canal, false, first: false);
      await campos(t, canal, false);
      expect(abiertos(), 2);
      await close(t);
    });

    testPlane(
        'sin imagen tras el cambio sin reabrir: por copia reabriendo, una vez; '
        'solo si también falla, software', (t) async {
      final canal = canales().first;
      await open(t, surface: '', facts: mtk, item: canal);
      await announce(
          t, const Tracks(video: [VideoTrack('1', null, null, codec: 'h264')]));
      props.addAll(healthy);
      engine.ordenes.clear();
      await campos(t, canal, true);
      expect(abiertos(), 2);
      expect(engine.ordenes.where((o) => o.startsWith('open')), isEmpty);
      // El plano nuevo no da imagen.
      props['vid'] = 'no';
      await settle(t, 1200);
      props['vid'] = '1';
      await settle(t, 8000);
      expect(abiertos(), 3);
      expect(salida(), containsPair('salida', 'gpu'));
      expect(salida(), containsPair('hwdec', 'mediacodec'),
          reason: 'sigue por copia, ahora reabriendo');
      expect(engine.ordenes.where((o) => o.startsWith('open')), hasLength(1));
      expect(find.byType(SnackBar), findsNothing, reason: 'sin aviso');
      // Tampoco así: el respaldo de siempre.
      props['vid'] = 'no';
      await settle(t, 1200);
      props['vid'] = '1';
      await settle(t, 8000);
      expect(bySoftware(), isTrue);
      await close(t);
    });

    testPlane('recordado: abre ya por copia; si ya no lo es, vuelve al directo',
        (t) async {
      final canal = canales().first;
      await open(t,
          surface: '',
          facts: mtk,
          item: canal,
          extra: {
            'interlaced_channels': [clave(canal)]
          });
      expect(abiertos(), 1);
      expect(salida(), containsPair('salida', 'gpu'));
      expect(registro(), ['entrelazado modo=copia motivo=recordado']);
      await campos(t, canal, true);
      expect(abiertos(), 1, reason: 'sigue siéndolo: nada que cambiar');
      await close(t);

      await open(t,
          surface: '',
          facts: mtk,
          item: canal,
          extra: {
            'interlaced_channels': [clave(canal)]
          });
      LiveEvents.instance.clear();
      engine.ordenes.clear();
      await campos(t, canal, false);
      expect(engine.ordenes.where((o) => o.startsWith('open')), isEmpty);
      expect(abiertos(), 2);
      expect(salida(), isNot(contains('salida')));
      expect(await recordados(), isEmpty);
      expect(registro(), ['entrelazado modo=directo motivo=progresivo']);
      await close(t);
    });

    testPlane('recordado que ya no es un flujo continuo: vuelve al directo',
        (t) async {
      final canal = canales().first;
      await open(t,
          surface: '',
          facts: mtk,
          item: canal,
          extra: {
            'interlaced_channels': [clave(canal)]
          });
      expect(salida(), containsPair('salida', 'gpu'));
      LiveRelay.onEvent!('directo', const {'motivo': 'application/x-mpegurl'});
      await settle(t, 8000);
      expect(abiertos(), 2);
      expect(salida(), isNot(contains('salida')));
      expect(await recordados(), isEmpty);
      await close(t);
    });

    for (final (name, extra) in const <(String, Map<String, Object>)>[
      ('con el ajuste apagado', {'interlaced_copy': false}),
      ('con «Hardware directo» elegido a mano', {'video_decoder_mode': 'hw_direct'}),
      ('con «Software» elegido a mano', {'video_decoder_mode': 'software'}),
    ]) {
      testPlane('$name no se cambia ni se recuerda', (t) async {
        final canal = canales().first;
        await open(t, surface: '', facts: mtk, item: canal, extra: {
          ...extra,
          'interlaced_channels': ['otro', clave(canal)],
        });
        final antes = Map.of(salida());
        expect(antes['salida'], extra.containsValue('software') ? 'gpu' : null);
        await campos(t, canal, true);
        expect(abiertos(), 1);
        expect(salida(), antes);
        expect(await recordados(), ['otro', clave(canal)],
            reason: 'ni se toca');
        expect(registro(), isEmpty);
        await close(t);
      });
    }

    testPlane('otra TV con el plano forzado: ni remonta ni recuerda', (t) async {
      final q = canales();
      await open(t,
          surface: 'plano',
          facts: const {'isTelevision': true, 'socManufacturer': 'Amlogic'},
          item: q.first,
          queue: q,
          extra: {
            'interlaced_channels': [clave(q[1])]
          });
      expect(abiertos(), 1);
      await campos(t, q.first, true);
      expect(abiertos(), 1);
      expect(await recordados(), [clave(q[1])]);
      EventBus().emit('player_content_item_index_changed', 1);
      await settle(t, 3000);
      expect(abiertos(), 1, reason: 'al recordado tampoco');
      expect(registro(), isEmpty);
      await close(t);
    });

    testPlane('cambia a entrelazado a mitad, en pausa: se apunta y no se remonta',
        (t) async {
      final canal = canales().first;
      await open(t, surface: '', facts: mtk, item: canal);
      await campos(t, canal, false);
      engine.state = engine.state.copyWith(playing: false);
      await campos(t, canal, true, first: false);
      expect(abiertos(), 1);
      expect(await recordados(), [clave(canal)]);
      expect(registro(), ['entrelazado modo=pendiente motivo=retroceso']);
      // Viéndose en directo sí se cambia.
      engine.state = engine.state.copyWith(playing: true);
      await campos(t, canal, true, first: false);
      expect(abiertos(), 2);
      expect(salida(), containsPair('salida', 'gpu'));
      await close(t);
    });

    test('el mismo id en dos listas son dos canales', () {
      ContentItem de(String lista) => ContentItem(
          'http://panel.invalid/7.ts', 'Canal', '', ContentType.liveStream,
          liveStream: LiveStream(
              streamId: '7',
              name: 'Canal',
              streamIcon: '',
              categoryId: 'c',
              epgChannelId: 'e',
              playlistId: lista));
      expect(de('a').id, de('b').id);
      expect(clave(de('a')), isNot(clave(de('b'))));
      expect(clave(de('a')), clave(de('a')));
    });

    testPlane('fuera del plano (otra TV, textura) no hace nada', (t) async {
      final canal = canales().first;
      await open(t,
          surface: '',
          facts: const {'isTelevision': true, 'socManufacturer': 'Amlogic'},
          item: canal);
      await campos(t, canal, true);
      expect(native.where((c) => c.method == 'abrir'), isEmpty);
      expect(await recordados(), isEmpty);
      await close(t);
    });

    testPlane('lo que diga otro canal u otro reproductor no cuenta', (t) async {
      final q = canales();
      await open(t, surface: '', facts: mtk, item: q.first, queue: q);
      await campos(t, q[1], true);
      LiveRelay.onFields!(LiveRelay.lastOwner + 1, q.first.url, true, si);
      await settle(t, 8000);
      expect(abiertos(), 1);
      expect(await recordados(), isEmpty);
      await close(t);
    });

    testPlane('al zapear: al recordado, por copia; al siguiente, directo otra vez',
        (t) async {
      final q = canales();
      await open(t,
          surface: '',
          facts: mtk,
          item: q.first,
          queue: q,
          extra: {
            'interlaced_channels': [clave(q[1])]
          });
      expect(salida(), isNot(contains('salida')));
      engine.ordenes.clear();
      EventBus().emit('player_content_item_index_changed', 1);
      await settle(t, 8000);
      expect(abiertos(), 2);
      expect(salida(), containsPair('salida', 'gpu'));
      expect(engine.ordenes.where((o) => o.startsWith('open')).single,
          startsWith('open canal2'));
      expect(registro().last, 'entrelazado modo=copia motivo=recordado');
      // Sigue entrelazado: no hay más cambios.
      await campos(t, q[1], true);
      expect(abiertos(), 2);
      engine.ordenes.clear();
      EventBus().emit('player_content_item_index_changed', 2);
      await settle(t, 8000);
      expect(abiertos(), 3);
      expect(salida(), isNot(contains('salida')));
      expect(engine.ordenes.where((o) => o.startsWith('open')).single,
          startsWith('open canal3'));
      expect(registro().last, 'entrelazado modo=directo motivo=otro_canal');
      // Entre dos que van igual no se remonta nada.
      EventBus().emit('player_content_item_index_changed', 0);
      await settle(t, 8000);
      expect(abiertos(), 3);
      await close(t);
    });

    testPlane('una película no entra en esto', (t) async {
      final peli = pelicula();
      await open(t, surface: '', facts: mtk, item: peli, extra: {
        'interlaced_channels': [clave(peli)]
      });
      expect(salida(), isNot(contains('salida')));
      await close(t);
    });
  });

  group('TV MediaTek: progresivo a 29,97/30 por copia (cadencia)', () {
    const mtk = {'isTelevision': true, 'socManufacturer': 'Mediatek'};
    String clave(ContentItem item) =>
        'c${InterlacedChannels.keyOf(PlayerLinks.recallKey(item))}';
    setUp(() {
      LiveEvents.instance.clear();
      liveCadenceOverride = LiveCadenceRemedy.copy;
    });
    tearDown(() => liveCadenceOverride = null);

    /// Lo que el relevo diría al leer la cabecera del canal [item].
    Future<void> cabecera(WidgetTester t, ContentItem item,
        {double? fps = 29.97,
        int alto = 1088,
        bool interlaced = false,
        bool first = true}) async {
      LiveRelay.onFields!(LiveRelay.lastOwner, item.url, interlaced, {
        'alto': alto,
        'mbaff': 0,
        if (fps != null) 'fps': fps,
        'primero': first ? 1 : 0,
      });
      await settle(t, 8000);
    }

    Map salida() =>
        native.lastWhere((c) => c.method == 'abrir').arguments as Map;
    int abiertos() => names().where((m) => m == 'abrir').length;
    Iterable<String> registro() => LiveEvents.instance.lines
        .where((l) => l.contains(' cadencia ') || l.contains(' entrelazado '))
        .map((l) => l.substring(l.indexOf(RegExp('cadencia|entrelazado'))));
    Future<List<String>> recordados() async =>
        (await SharedPreferences.getInstance())
            .getStringList('interlaced_channels') ??
        const [];

    testPlane(
        '1080p a 29,97: un solo cambio a que pinte mpv, sin reabrir al '
        'proveedor, y se recuerda', (t) async {
      final canal = canales().first;
      await open(t, surface: '', facts: mtk, item: canal);
      expect(salida(), isNot(contains('salida')), reason: 'directo al plano');
      expect(abiertos(), 1);
      engine.ordenes.clear();
      await cabecera(t, canal);
      expect(abiertos(), 2);
      expect(salida(), containsPair('salida', 'gpu'));
      expect(salida(), containsPair('hwdec', 'mediacodec'));
      expect(engine.ordenes.where((o) => o.startsWith('open')), isEmpty,
          reason: 'el flujo abierto sigue: ni otra conexión ni segundo arranque');
      expect(find.byType(PlaneVideoView), findsOneWidget);
      expect(await recordados(), [clave(canal)]);
      expect(registro(), ['cadencia remedio=copia motivo=29.97p']);
      // Otra conexión del relevo dice lo mismo: ya no se toca.
      await cabecera(t, canal);
      await cabecera(t, canal, first: false);
      expect(abiertos(), 2);
      expect(engine.ordenes.where((o) => o.startsWith('open')), isEmpty);
      await close(t);
    });

    for (final (nombre, fps, alto) in const [
      ('25', 25.0, 1088),
      ('50', 50.0, 1088),
      ('59,94', 59.94, 1088),
      ('4K a 29,97', 29.97, 2160),
      ('30,2', 30.2, 720),
    ]) {
      testPlane('$nombre: se queda directo al plano', (t) async {
        final canal = canales().first;
        await open(t, surface: '', facts: mtk, item: canal);
        await cabecera(t, canal, fps: fps, alto: alto);
        expect(abiertos(), 1);
        expect(await recordados(), isEmpty);
        expect(registro(), isEmpty);
        await close(t);
      });
    }

    testPlane('720p a 30: también por copia', (t) async {
      final canal = canales().first;
      await open(t, surface: '', facts: mtk, item: canal);
      await cabecera(t, canal, fps: 30, alto: 720);
      expect(abiertos(), 2);
      expect(salida(), containsPair('salida', 'gpu'));
      expect(registro(), ['cadencia remedio=copia motivo=30.00p']);
      await close(t);
    });

    testPlane('quien eligió el decodificador a mano manda', (t) async {
      final canal = canales().first;
      await open(t, surface: '', facts: mtk, item: canal, extra: {
        'video_decoder_mode': 'hw_direct',
        'interlaced_channels': [clave(canal)],
      });
      expect(salida(), isNot(contains('salida')));
      await cabecera(t, canal);
      expect(abiertos(), 1);
      expect(registro(), isEmpty);
      await close(t);
    });

    testPlane('en otra TV no se aplica', (t) async {
      final canal = canales().first;
      await open(t, item: canal);
      await cabecera(t, canal);
      expect(abiertos(), 1);
      expect(registro(), isEmpty);
      await close(t);
    });

    testPlane(
        'recordado: abre ya por copia, sin cambio después; si deja de serlo, '
        'vuelve al directo y se olvida', (t) async {
      final canal = canales().first;
      await open(t, surface: '', facts: mtk, item: canal, extra: {
        'interlaced_channels': [clave(canal)]
      });
      expect(abiertos(), 1);
      expect(salida(), containsPair('salida', 'gpu'));
      expect(registro(), ['cadencia remedio=copia motivo=recordado']);
      await cabecera(t, canal);
      expect(abiertos(), 1, reason: 'sigue siéndolo: nada que cambiar');
      expect(await recordados(), [clave(canal)]);
      await close(t);

      await open(t, surface: '', facts: mtk, item: canal, extra: {
        'interlaced_channels': [clave(canal)]
      });
      engine.ordenes.clear();
      // Sin cadencia declarada no se deshace lo aprendido.
      await cabecera(t, canal, fps: null);
      expect(abiertos(), 1);
      expect(await recordados(), [clave(canal)]);
      await close(t);

      await open(t, surface: '', facts: mtk, item: canal, extra: {
        'interlaced_channels': [clave(canal)]
      });
      engine.ordenes.clear();
      await cabecera(t, canal, fps: 25);
      expect(engine.ordenes.where((o) => o.startsWith('open')), isEmpty);
      expect(abiertos(), 2);
      expect(salida(), isNot(contains('salida')));
      expect(await recordados(), isEmpty);
      await close(t);
    });

    testPlane('la cabecera no dice la cadencia: vale la del reproductor',
        (t) async {
      final canal = canales().first;
      await open(t, surface: '', facts: mtk, item: canal);
      MpvProperties.readOverride =
          (_, name) async => name == 'container-fps' ? '29.970030' : '';
      addTearDown(() => MpvProperties.readOverride = null);
      await cabecera(t, canal, fps: null);
      expect(abiertos(), 2);
      expect(registro(), ['cadencia remedio=copia motivo=29.97p']);
      await close(t);
    });

    group('con el remedio «ritmo»', () {
      setUp(() => liveCadenceOverride = LiveCadenceRemedy.slow);
      tearDown(() => liveCadenceOverride = null);
      Iterable<String> velocidades() =>
          engine.ajustes.where((a) => a.startsWith('velocidad'));

      testPlane('1080p a 29,97: mismo plano a 0,96, sin remontar ni reabrir',
          (t) async {
        final canal = canales().first;
        await open(t, surface: '', facts: mtk, item: canal);
        engine.ordenes.clear();
        await cabecera(t, canal);
        expect(abiertos(), 1);
        expect(salida(), isNot(contains('salida')));
        expect(engine.ordenes.where((o) => o.startsWith('open')), isEmpty);
        expect(engine.state.rate, 0.96);
        expect(velocidades(), ['velocidad 0.96']);
        expect(await recordados(), isEmpty);
        expect(registro(), ['cadencia remedio=ritmo motivo=29.97p']);
        // Lo mismo otra vez: ni otra orden ni otra línea.
        await cabecera(t, canal, first: false);
        expect(velocidades(), hasLength(1));
        expect(registro(), hasLength(1));
        // El canal pasa a otra cadencia: de vuelta a 1,00×.
        await cabecera(t, canal, fps: 25, first: false);
        expect(engine.state.rate, 1);
        expect(registro().last, 'cadencia remedio=nada motivo=otra_cadencia');
        await close(t);
      });

      testPlane('a 25 o con el decodificador a mano: 1,00×', (t) async {
        final canal = canales().first;
        await open(t, surface: '', facts: mtk, item: canal);
        await cabecera(t, canal, fps: 25);
        expect(velocidades(), isEmpty);
        await close(t);
        await open(t, surface: '', facts: mtk, item: canal, extra: {
          'video_decoder_mode': 'hw_direct',
        });
        await cabecera(t, canal);
        expect(velocidades(), isEmpty);
        expect(registro(), isEmpty);
        await close(t);
      });

      testPlane('al cambiar de canal vuelve a 1,00×', (t) async {
        final q = canales();
        await open(t, surface: '', facts: mtk, item: q.first, queue: q);
        await cabecera(t, q.first);
        expect(engine.state.rate, 0.96);
        EventBus().emit('player_content_item_index_changed', 1);
        await settle(t, 8000);
        expect(engine.state.rate, 1);
        await close(t);
      });
    });

    testPlane('entrelazado a 29,97: va por lo suyo, no por la cadencia',
        (t) async {
      final canal = canales().first;
      await open(t, surface: '', facts: mtk, item: canal);
      await cabecera(t, canal, interlaced: true);
      expect(abiertos(), 2);
      expect(registro(), ['entrelazado modo=copia motivo=detectado']);
      expect(await recordados(),
          [InterlacedChannels.keyOf(PlayerLinks.recallKey(canal))]);
      await close(t);
    });
  });

  group('TV MediaTek: progresivo a 29,97/30 re-temporizado (cadencia)', () {
    const mtk = {'isTelevision': true, 'socManufacturer': 'Mediatek'};
    late Map<String, String> lee;
    setUp(() {
      LiveEvents.instance.clear();
      lee = {'container-fps': '29.970030', 'avsync': '0.001'};
      MpvProperties.readOverride = (_, name) async => lee[name] ?? '';
    });
    tearDown(() {
      MpvProperties.readOverride = null;
      liveCadencePathOverride = null;
    });

    Future<void> cabecera(WidgetTester t, ContentItem item,
        {double fps = 29.97, bool first = true, int ms = 4000}) async {
      LiveRelay.onFields!(LiveRelay.lastOwner, item.url, false,
          {'alto': 1088, 'mbaff': 0, 'fps': fps, 'primero': first ? 1 : 0});
      await settle(t, ms);
    }

    Map salida() =>
        native.lastWhere((c) => c.method == 'abrir').arguments as Map;
    int abiertos() => names().where((m) => m == 'abrir').length;
    // Sin la línea `cadencia fps=…` del plano, que es otra cosa.
    List<String> registro() => LiveEvents.instance.lines
        .where((l) =>
            l.contains(' cadencia remedio=') || l.contains(' cadencia reancla='))
        .map((l) => l.substring(l.indexOf('cadencia')))
        .toList();
    List<String> ordenes() => engine.commands
        .where((c) =>
            c.contains('correct-pts') ||
            c.startsWith('set fps') ||
            c.startsWith('seek'))
        .toList();
    const pone = 'set correct-pts no', quita = 'set correct-pts yes';

    test('de fábrica: re-temporizar, por el plano directo', () {
      expect(liveCadenceDefault, LiveCadenceRemedy.retime);
      expect(liveCadencePathDefault, LiveCadencePath.direct);
      expect(liveRetimePeriod, 60);
      expect(liveRetimeMaxAnchors, 6);
    });

    testPlane(
        'por el plano directo (de fábrica): se pone en caliente, sin saltos, '
        'sin remontar ni reabrir', (t) async {
      final canal = canales().first;
      await open(t, surface: '', facts: mtk, item: canal);
      expect(ordenes(), isEmpty, reason: 'nunca se abre con la opción puesta');
      engine.ordenes.clear();
      lee['correct-pts'] = 'no';
      await cabecera(t, canal);
      expect(abiertos(), 1);
      expect(salida(), isNot(contains('salida')));
      expect(engine.ordenes.where((o) => o.startsWith('open')), isEmpty,
          reason: 'ni otra conexión ni segundo arranque');
      expect(ordenes(), [pone], reason: 'ni `fps` ni saltos');
      expect(registro(), [
        'cadencia remedio=retemporiza camino=plano fps=29.97',
        'cadencia reancla=inicio resultado=ok',
      ]);
      // Lo mismo otra vez: nada.
      await cabecera(t, canal, first: false);
      await cabecera(t, canal);
      expect(ordenes(), [pone]);
      await close(t);
    });

    testPlane(
        'por copia (respaldo): un cambio a que pinte mpv sin reabrir, y '
        'entonces se re-temporiza', (t) async {
      liveCadencePathOverride = LiveCadencePath.copy;
      final canal = canales().first;
      await open(t, surface: '', facts: mtk, item: canal);
      engine.ordenes.clear();
      await cabecera(t, canal, ms: 12000);
      expect(abiertos(), 2);
      expect(salida(), containsPair('salida', 'gpu'));
      expect(engine.ordenes.where((o) => o.startsWith('open')), isEmpty);
      expect(ordenes(), [pone]);
      expect(registro().first,
          'cadencia remedio=retemporiza camino=copia fps=29.97');
      await close(t);
    });

    testPlane('ancla de cada minuto: conmuta (quita, 200 ms, pone), sin saltos',
        (t) async {
      final canal = canales().first;
      await open(t, surface: '', facts: mtk, item: canal);
      await cabecera(t, canal);
      engine.commands.clear();
      await settle(t, 50000);
      expect(ordenes(), isEmpty, reason: 'aún no ha pasado el minuto');
      await settle(t, 12000);
      expect(ordenes(), [quita, pone]);
      expect(registro().last, 'cadencia reancla=periodo resultado=sin_lectura');
      await close(t);
    });

    testPlane(
        'como en la TV: la cabecera (alto=1088, 29,97) llega 1,4 s antes de '
        'que el reproductor sepa la cadencia del contenedor; se espera y se '
        'pone', (t) async {
      final canal = canales().first;
      lee.remove('container-fps');
      lee['correct-pts'] = 'no';
      await open(t, surface: '', facts: mtk, item: canal);
      LiveRelay.onFields!(LiveRelay.lastOwner, canal.url, false,
          const {'alto': 1088, 'mbaff': 0, 'fps': 29.97, 'primero': 1});
      await settle(t, 1400);
      expect(ordenes(), isEmpty, reason: 'aún no la sabe');
      expect(registro(), isEmpty);
      // `formato video=1920x1080 fps=29.97 … dec=mediacodec`: ya la sabe.
      lee['container-fps'] = '29.970030';
      await settle(t, 5000);
      expect(ordenes(), [pone]);
      expect(registro(), [
        'cadencia remedio=retemporiza camino=plano fps=29.97',
        'cadencia reancla=inicio resultado=ok',
      ]);
      await close(t);
    });

    testPlane('elegido pero la imagen no arranca: a los 10 s se dice, y al '
        'arrancar se pone', (t) async {
      final canal = canales().first;
      await open(t, surface: '', facts: mtk, item: canal);
      engine.state = engine.state.copyWith(buffering: true);
      await cabecera(t, canal, ms: 12000);
      expect(ordenes(), isEmpty);
      expect(registro(),
          ['cadencia remedio=espera motivo=sin_marcha playing=1 buffering=1']);
      engine.state = engine.state.copyWith(buffering: false);
      await settle(t, 3000);
      expect(ordenes(), [pone]);
      await close(t);
    });

    testPlane('se quita al zapear, y el canal siguiente va con lo de siempre',
        (t) async {
      final q = canales();
      await open(t, surface: '', facts: mtk, item: q.first, queue: q);
      await cabecera(t, q.first);
      expect(ordenes(), [pone]);
      engine.commands.clear();
      EventBus().emit('player_content_item_index_changed', 1);
      await settle(t, 8000);
      expect(ordenes(), isNotEmpty);
      expect(ordenes().toSet(), {quita},
          reason: 'al salir y antes de abrir el siguiente; nunca se pone');
      expect(registro().last, 'cadencia remedio=nada motivo=otro_canal');
      // El nuevo, a 25: nada que poner.
      engine.commands.clear();
      lee['container-fps'] = '25';
      await cabecera(t, q[1], fps: 25);
      expect(ordenes(), isEmpty);
      expect(registro().last, startsWith('cadencia remedio=nada motivo=cadencia'));
      await close(t);
    });

    testPlane('zapeo justo al aplicarlo: no queda puesto en el canal nuevo',
        (t) async {
      final q = canales();
      await open(t, surface: '', facts: mtk, item: q.first, queue: q);
      // La cabecera llega y se zapea antes de los dos segundos de espera.
      await cabecera(t, q.first, ms: 1200);
      EventBus().emit('player_content_item_index_changed', 1);
      await settle(t, 8000);
      expect(ordenes(), isNot(contains(pone)));
      expect(ordenes().isEmpty || ordenes().last == quita, isTrue);
      await close(t);
    });

    testPlane('se reabre el mismo canal: se quita antes de abrir y se vuelve a '
        'poner en caliente', (t) async {
      final q = canales();
      await open(t, surface: '', facts: mtk, item: q.first, queue: q);
      await cabecera(t, q.first);
      EventBus().emit('player_content_item_index_changed', 1);
      await settle(t, 8000);
      engine.commands.clear();
      engine.ordenes.clear();
      EventBus().emit('player_content_item_index_changed', 0);
      await settle(t, 8000);
      final abre = engine.ordenes.indexWhere((o) => o.startsWith('open'));
      expect(abre, isNonNegative);
      expect(ordenes(), isNot(contains(pone)),
          reason: 'abierto con la opción quitada');
      expect(ordenes(), contains(quita));
      await cabecera(t, q.first);
      expect(ordenes().last, pone);
      await close(t);
    });

    testPlane('el canal pasa a otra cadencia: se quita', (t) async {
      final canal = canales().first;
      await open(t, surface: '', facts: mtk, item: canal);
      await cabecera(t, canal);
      engine.commands.clear();
      lee['container-fps'] = '25';
      await cabecera(t, canal, fps: 25, first: false);
      expect(ordenes(), [quita]);
      expect(registro().last,
          'cadencia remedio=nada motivo=cadencia fps=25.00 alto=1088 '
          'contenedor=25.000 decodificador=auto');
      await close(t);
    });

    testPlane('deja de ser un flujo TS: se quita', (t) async {
      final canal = canales().first;
      await open(t, surface: '', facts: mtk, item: canal);
      await cabecera(t, canal);
      engine.commands.clear();
      LiveRelay.onEvent!('directo', const {'motivo': 'no_es_ts'});
      await settle(t, 2000);
      expect(ordenes(), [quita]);
      expect(registro().last, 'cadencia remedio=nada motivo=no_ts');
      await close(t);
    });

    testPlane('cine: ni se pone ni queda pegado', (t) async {
      await open(t, surface: '', facts: mtk, item: pelicula());
      await settle(t, 5000);
      expect(
          engine.commands
              .where((c) => c.contains('correct-pts') || c.startsWith('set fps')),
          isEmpty);
      await close(t);
    });

    testPlane('empalme del relevo: se ancla cuando ese punto llega a pantalla',
        (t) async {
      final canal = canales().first;
      await open(t, surface: '', facts: mtk, item: canal);
      await cabecera(t, canal);
      engine.commands.clear();
      lee['demuxer-cache-duration'] = '30.0';
      final desde = engine.state.position;
      LiveRelay.onEvent!('empalme', const {});
      await settle(t, 5000);
      expect(ordenes(), isEmpty,
          reason: 'quedan 30 s guardados por delante (y en pausa o retroceso, '
              'más): se espera a la posición, no a un reloj');
      engine.state = engine.state
          .copyWith(position: desde + const Duration(seconds: 31));
      await settle(t, 2500);
      expect(ordenes(), [quita, pone]);
      expect(registro().last, startsWith('cadencia reancla='));
      await close(t);
    });

    testPlane('pausa: no se toca nada; al reanudar, se ancla', (t) async {
      final canal = canales().first;
      await open(t, surface: '', facts: mtk, item: canal);
      await cabecera(t, canal);
      engine.commands.clear();
      engine.state = engine.state.copyWith(playing: false);
      await settle(t, 70000);
      expect(ordenes(), isEmpty, reason: 'en pausa ni el ancla del minuto');
      engine.state = engine.state.copyWith(playing: true);
      await settle(t, 3000);
      expect(ordenes(), [quita, pone]);
      expect(registro().last, 'cadencia reancla=reanuda resultado=sin_lectura');
      await close(t);
    });

    testPlane('desfase sostenido, o imágenes tiradas: se ancla', (t) async {
      final canal = canales().first;
      lee['decoder-frame-drop-count'] = '0';
      await open(t, surface: '', facts: mtk, item: canal);
      await cabecera(t, canal);
      await settle(t, 3000);
      engine.commands.clear();
      expect(ordenes(), isEmpty, reason: 'con 1 ms de desfase no se toca');
      lee['avsync'] = '-0.200';
      await settle(t, 4500);
      expect(ordenes(), [quita, pone]);
      expect(registro().last, startsWith('cadencia reancla=desfase'));
      lee['avsync'] = '0.001';
      await settle(t, 3000);
      engine.commands.clear();
      lee['decoder-frame-drop-count'] = '2';
      await settle(t, 2500);
      expect(ordenes(), [quita, pone]);
      expect(registro().last, startsWith('cadencia reancla=descartes'));
      await close(t);
    });

    testPlane('tope de anclas: a la séptima en un minuto se quita el remedio '
        'hasta el canal siguiente', (t) async {
      final canal = canales().first;
      await open(t, surface: '', facts: mtk, item: canal);
      await cabecera(t, canal);
      lee['avsync'] = '0.300';
      await settle(t, 40000);
      expect(registro().where((l) => l.contains('reancla=desfase')),
          hasLength(liveRetimeMaxAnchors));
      expect(registro().last, 'cadencia remedio=nada motivo=reanclajes');
      expect(ordenes().last, quita);
      // Ni con otra cabecera vuelve en este canal.
      engine.commands.clear();
      lee['avsync'] = '0.001';
      await cabecera(t, canal);
      await settle(t, 65000);
      expect(ordenes(), isEmpty);
      await close(t);
    });

    testPlane('pausas y saltos del usuario no gastan del tope', (t) async {
      final canal = canales().first;
      await open(t, surface: '', facts: mtk, item: canal);
      await cabecera(t, canal);
      for (var i = 0; i < 8; i++) {
        engine.state = engine.state.copyWith(playing: false);
        await settle(t, 2000);
        engine.state = engine.state.copyWith(playing: true);
        await settle(t, 3000);
      }
      expect(registro().where((l) => l.contains('reancla=reanuda')),
          hasLength(8));
      // Y un salto (retroceso, «Volver al directo»).
      engine.state = engine.state.copyWith(
          position: engine.state.position + const Duration(seconds: 40));
      await settle(t, 2500);
      expect(registro().last, startsWith('cadencia reancla=salto'));
      expect(registro().where((l) => l.contains('remedio=nada')), isEmpty);
      expect(ordenes().last, pone);
      await close(t);
    });

    testPlane('pausa de caché a mitad de una conmutación: no se pone hasta '
        'que vuelve a haber imagen', (t) async {
      final canal = canales().first;
      await open(t, surface: '', facts: mtk, item: canal);
      await cabecera(t, canal);
      await settle(t, 2000);
      engine.commands.clear();
      lee['avsync'] = '0.300';
      // Hasta que conmuta (tres lecturas), y ahí se queda sin datos.
      for (var i = 0; i < 40 && ordenes().isEmpty; i++) {
        await settle(t, 100);
      }
      expect(ordenes(), [quita]);
      lee['avsync'] = '0.001';
      engine.state = engine.state.copyWith(buffering: true);
      await settle(t, 5000);
      expect(ordenes(), [quita], reason: 'sin imágenes no hay ancla que tomar');
      engine.state = engine.state.copyWith(buffering: false);
      await settle(t, 3000);
      expect(ordenes(), [quita, pone]);
      await close(t);
    });

    testPlane('el resultado dice si en la ventana pasó alguna imagen',
        (t) async {
      final canal = canales().first;
      lee['correct-pts'] = 'no';
      lee['time-pos'] = '10.0';
      await open(t, surface: '', facts: mtk, item: canal);
      await cabecera(t, canal);
      expect(registro().last, 'cadencia reancla=inicio resultado=ok');
      // La posición no se mueve durante la ventana: no consta.
      engine.state = engine.state.copyWith(playing: false);
      await settle(t, 2000);
      engine.state = engine.state.copyWith(playing: true);
      await settle(t, 3000);
      expect(registro().last,
          'cadencia reancla=reanuda resultado=ok_sin_comprobar');
      // Ahora avanza con cada lectura.
      var pos = 10.0;
      MpvProperties.readOverride = (_, name) async =>
          name == 'time-pos' ? '${pos += 0.1}' : lee[name] ?? '';
      engine.state = engine.state.copyWith(playing: false);
      await settle(t, 2000);
      engine.state = engine.state.copyWith(playing: true);
      await settle(t, 3000);
      expect(registro().last, 'cadencia reancla=reanuda resultado=ok');
      await close(t);
    });

    testPlane('el hardware no puede y pasa a software: se quita antes de '
        'cambiar de salida y no vuelve', (t) async {
      final canal = canales().first;
      await open(t, surface: '', facts: mtk, item: canal);
      await announce(
          t,
          const Tracks(video: [
            VideoTrack('1', null, null, w: 1920, h: 1080, codec: 'h264')
          ]));
      props.addAll(healthy);
      await play(t, 6);
      await cabecera(t, canal);
      expect(ordenes(), [pone]);
      engine.commands.clear();
      await play(t, 14, picture: false);
      await play(t, 3);
      await play(t, 14, picture: false);
      await settle(t, 3000);
      final abre = native.lastWhere((c) => c.method == 'abrir').arguments as Map;
      expect(abre['hwdec'], 'no', reason: 'acabó por software');
      // Antes, un intento reabriendo por hardware: ahí se quitó antes de
      // abrir y volvió en caliente. Ya por software, fuera y no vuelve.
      expect(registro().last, 'cadencia remedio=nada motivo=salida');
      engine.commands.clear();
      await play(t, 8);
      expect(ordenes(), isNot(contains(pone)));
      expect(registro().last, 'cadencia remedio=nada motivo=salida');
      await close(t);
    });

    testPlane('la opción no surte efecto: se retira y se dice', (t) async {
      final canal = canales().first;
      lee['correct-pts'] = 'yes';
      await open(t, surface: '', facts: mtk, item: canal);
      await cabecera(t, canal);
      expect(registro().sublist(1), [
        'cadencia reancla=inicio resultado=fallo',
        'cadencia remedio=nada motivo=sin_efecto',
      ]);
      expect(ordenes(), [pone, quita]);
      await close(t);
    });

    testPlane('app de pruebas: el remedio se puede apagar o cambiar', (t) async {
      final canal = canales().first;
      liveCadenceQa = liveCadenceParse('nada');
      addTearDown(() => liveCadenceQa = null);
      await open(t, surface: '', facts: mtk, item: canal);
      await cabecera(t, canal);
      expect(abiertos(), 1);
      expect(ordenes(), isEmpty);
      expect(registro(), isEmpty);
      await close(t);
    });

    testPlane('sin la cadencia del reproductor, o distinta: no se toca nada',
        (t) async {
      final canal = canales().first;
      lee.remove('container-fps');
      await open(t, surface: '', facts: mtk, item: canal);
      await cabecera(t, canal, ms: 40000);
      expect(registro(), [
        'cadencia remedio=nada motivo=sin_fps_contenedor fps=29.97 alto=1088 '
            'contenedor=- decodificador=auto'
      ]);
      lee['container-fps'] = '25';
      await cabecera(t, canal);
      expect(abiertos(), 1);
      expect(ordenes(), isEmpty);
      expect(registro().last,
          'cadencia remedio=nada motivo=fps_contenedor fps=29.97 alto=1088 '
          'contenedor=25.000 decodificador=auto');
      await close(t);
    });

    testPlane('a 25, a 50, o con el decodificador a mano: nada', (t) async {
      final canal = canales().first;
      await open(t, surface: '', facts: mtk, item: canal);
      lee['container-fps'] = '25';
      await cabecera(t, canal, fps: 25);
      lee['container-fps'] = '50';
      await cabecera(t, canal, fps: 50);
      expect(abiertos(), 1);
      expect(ordenes(), isEmpty);
      expect(registro().map((l) => l.split(' ').take(4).join(' ')), [
        'cadencia remedio=nada motivo=cadencia fps=25.00',
        'cadencia remedio=nada motivo=cadencia fps=50.00',
      ]);
      await close(t);
      lee['container-fps'] = '29.970030';
      await open(t, surface: '', facts: mtk, item: canal, extra: {
        'video_decoder_mode': 'hw_direct',
      });
      await cabecera(t, canal);
      expect(abiertos(), 1);
      expect(ordenes(), isEmpty);
      expect(registro().last,
          'cadencia remedio=nada motivo=decodificador fps=29.97 alto=1088 '
          'contenedor=29.970 decodificador=hw_direct');
      await close(t);
    });

    testPlane('4K: fuera, y se dice', (t) async {
      final canal = canales().first;
      await open(t, surface: '', facts: mtk, item: canal);
      LiveRelay.onFields!(LiveRelay.lastOwner, canal.url, false,
          const {'alto': 2160, 'mbaff': 0, 'fps': 29.97, 'primero': 1});
      await settle(t, 4000);
      expect(ordenes(), isEmpty);
      expect(registro().single, startsWith('cadencia remedio=nada motivo=alto'));
      await close(t);
    });
  });
}
