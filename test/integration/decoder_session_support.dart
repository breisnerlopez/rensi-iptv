import 'dart:io' hide ContentType;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState, Playlist;
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/video_decoder_service.dart';
import 'package:rensi_iptv/services/video_decoder_session.dart';
import 'package:rensi_iptv/utils/app_themes.dart';
import 'package:rensi_iptv/utils/audio_handler.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import 'harness.dart';
import 'player_e2e_support.dart';

// VideoDecoderSession dentro del PlayerWidget de verdad, con libmpv de verdad y
// un H.264 de verdad. Solo se sustituye la salida: un modo que "funciona" usa
// vo=null y uno que falla usa vo=libmpv sin contexto de dibujo, que hace a mpv
// emitir sus errores reales de "no se pudo montar la salida de video".
//
// Un archivo de test por caso: media_kit no admite dos reproductores por isolate.

/// Modos cuya salida no se puede montar.
Set<VideoDecoderMode> broken = {};
final List<String> applied = [];
final List<Duration> reopened = [];

class _Config extends SwitchableVideoConfiguration {
  _Config() : super(VideoDecoderMode.copy);
  @override
  String? get vo => broken.contains(mode) ? 'libmpv' : 'null';
  @override
  String? get hwdec => 'no';
}

class FakeOutputPort extends MediaKitDecoderPort {
  FakeOutputPort(Player player, Future<void> Function(Duration) reopen)
      : super(player, _Config(), reopen);

  @override
  Future<String> property(String name) async {
    if (name == 'hwdec-current' &&
        configuration.mode == VideoDecoderMode.direct) {
      return 'mediacodec';
    }
    final value = await super.property(name);
    // Aquí `null` hace de salida buena (no hay pantalla); en la app es que la
    // Surface aún no está montada.
    return name == 'current-vo' && value == 'null' && configuration.vo == 'null'
        ? 'simulada'
        : value;
  }

  @override
  Future<void> applyMode(VideoDecoderMode mode) async {
    configuration.mode = mode;
    applied.add(mode.id);
    await mount();
  }

  Future<void> mount() async {
    final p = player.platform as NativePlayer;
    await p.setProperty('vid', 'no');
    await p.setProperty('vo', configuration.vo!);
    await p.setProperty('vid', 'auto');
  }

  int releaseCalls = 0;
  bool hangOnRelease = false;
  @override
  Future<DecoderRelease> release() {
    releaseCalls++;
    return hangOnRelease
        ? Future.value(DecoderRelease.stuck)
        : super.release();
  }

  @override
  Future<void> reopen(Duration start) {
    reopened.add(start);
    return super.reopen(start);
  }
}

late FakeOutputPort port;

final String clip = File('test/fixtures/h264_60s.mp4').absolute.path;

const hisense = <String, Object>{
  'isTelevision': true,
  'hardware': 'mt5896',
  'platform': 'merak',
};

/// Una TV donde sí se ve lo que mpv pinta en la textura: ahí hay respaldo.
const amlogic = <String, Object>{'isTelevision': true, 'hardware': 'amlogic'};

ContentItem clipItem(String id,
        [String? url, ContentType type = ContentType.vod]) =>
    ContentItem(id, id, '', type)..url = url ?? clip;

void setUpDecoderSessionTest() {
  setUpAll(() async {
    await loadFonts();
    MediaKit.ensureInitialized();
  });
  setUp(() async {
    await setUpHarness();
    broken = {};
    applied.clear();
    reopened.clear();
    VideoDecoderService.resetForTests();
    debugDecoderPort = (player, reopen) => port = FakeOutputPort(player, reopen);
  });
  tearDown(() async {
    debugDecoderPort = null;
    await tearDownHarness();
  });
}

/// Monta un PlayerWidget de TV. [deviceInfo] null = el canal nativo no responde.
Future<void> playInWidget(WidgetTester tester, List<ContentItem> queue,
    {Map<String, Object>? deviceInfo, bool waitForPicture = true,
    List<Object?>? restarts,
    bool castReceiver = false}) async {
  installPlayerPluginFakes(tester);
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('info.breisner.rensi.iptv/pip'),
      (call) async => switch (call.method) {
            'isTelevision' => true,
            'deviceInfo' => deviceInfo,
            'restartApp' => restarts?.add(call.arguments),
            _ => false,
          });
  if (!GetIt.instance.isRegistered<MyAudioHandler>()) {
    GetIt.instance.registerSingleton<MyAudioHandler>(MyAudioHandler());
  }
  AppState.currentPlaylist = Playlist(
      id: 'm',
      name: 'M',
      type: PlaylistType.m3u,
      createdAt: DateTime(2026, 1, 1));
  await tester.pumpWidget(MaterialApp(
    key: UniqueKey(),
    theme: AppThemes.darkTheme,
    locale: const Locale('es'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: PlayerWidget(
            contentItem: queue.first,
            queue: queue,
            castReceiver: castReceiver)),
  ));
  if (waitForPicture) await until(tester, () => position > Duration.zero);
}

Duration get position => port.player.state.position;

/// Avanza a la par el reloj simulado (temporizadores de la app) y el real
/// (libmpv) hasta que se cumpla [ready] o pasen [seconds].
Future<void> until(WidgetTester tester, bool Function() ready,
    {int seconds = 30}) async {
  final clock = Stopwatch()..start();
  while (clock.elapsed.inSeconds < seconds && !_holds(ready)) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

bool _holds(bool Function() ready) {
  try {
    return ready();
  } on Error {
    return false; // el reproductor aún no existe
  }
}

bool screenHasError(WidgetTester tester) =>
    // ignore: avoid_dynamic_calls
    (tester.state(find.byType(PlayerWidget)) as dynamic).hasError as bool;

Future<void> finish(WidgetTester tester) async {
  await pumpReal(tester, cycles: 6);
  await disposePlayerCleanly(tester);
}
