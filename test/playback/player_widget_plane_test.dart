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
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/playback/mpv_plane_controller.dart';
import 'package:rensi_iptv/playback/plane_view.dart';
import 'package:rensi_iptv/qa/qa_bridge.dart';
import 'package:rensi_iptv/qa/qa_player_probe.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/utils/audio_handler.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';
import 'package:wakelock_plus/wakelock_plus.dart' as wl;

import '../helpers/player/fake_player.dart';
import '../helpers/player/player_bench.dart' show canales, pelicula;
import '../integration/harness.dart';
import '../integration/player_e2e_support.dart' show FakeWakelock;

const _handle = 7;

/// Motor falso con lo que el plano usa de mpv.
class _Engine extends FakePlayer {
  final commands = <String>[];
  bool _closed = false;

  /// Solo el plano recibe un handle, y una vez: `VideoController` lo usaría con
  /// la libmpv de verdad (sin él se queda esperando, como en `FakePlayer`).
  bool givesHandle = false;

  @override
  bool get disposed => _closed;
  @override
  Future<int> get handle {
    if (!givesHandle) return Completer<int>().future;
    givesHandle = false;
    return Future.value(_handle);
  }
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

  List<String> names() => [for (final c in native) c.method];

  setUpAll(MediaKit.ensureInitialized);
  tearDown(tearDownHarness);

  Future<void> settle(WidgetTester t, [int ms = 600]) async {
    for (var i = 0; i < ms ~/ 50; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> open(WidgetTester t,
      {String surface = 'plano',
      bool tv = true,
      ContentItem? item,
      int settleMs = 6000}) async {
    await setUpHarness(prefs: {
      'ok_hint_shown_count': 4,
      if (surface.isNotEmpty) 'video_surface': surface,
    }, tv: tv);
    engine = _Engine()..givesHandle = surface == 'plano' && tv;
    native = [];
    answers = true;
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
    const codec = StandardMethodCodec();
    m.setMockMethodCallHandler(MpvPlaneController.channel, (c) async {
      native.add(c);
      switch (c.method) {
        case 'disponible':
          return true;
        case 'abrir':
          if (answers) {
            scheduleMicrotask(() => m.handlePlatformMessage(
                MpvPlaneController.channel.name,
                codec.encodeMethodCall(const MethodCall(
                    'enganchado', {'handle': _handle, 'ok': true})),
                (_) {}));
          }
          return {'ancho': 1920, 'alto': 1080};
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
      home: Scaffold(body: PlayerWidget(contentItem: item ?? pelicula())),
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
                  codec: 'hdmv_pgs_subtitle')));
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
    const pgs = SubtitleTrack('3', 'Forzados', 'spa', codec: 'hdmv_pgs_subtitle');
    const tracks = Tracks(video: [
      VideoTrack('1', null, null)
    ], subtitle: [
      SubtitleTrack('2', 'Completos', 'spa', codec: 'hdmv_pgs_subtitle'),
      pgs,
    ]);
    engine.state = engine.state.copyWith(
        tracks: tracks, track: engine.state.track.copyWith(subtitle: pgs));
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
}
