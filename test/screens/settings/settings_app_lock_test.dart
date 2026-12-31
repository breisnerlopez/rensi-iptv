import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';
import 'package:rensi_iptv/screens/settings/settings_app_frame.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/tv_home_service.dart';
import 'package:rensi_iptv/utils/app_themes.dart';

import 'package:get_it/get_it.dart';
import 'package:media_kit/media_kit.dart' show MediaKit;
import 'package:provider/provider.dart';
import 'package:rensi_iptv/controllers/active_playlist_controller.dart';
import 'package:rensi_iptv/controllers/cast_sender_controller.dart';
import 'package:rensi_iptv/controllers/locale_provider.dart';
import 'package:rensi_iptv/controllers/playlist_controller.dart';
import 'package:rensi_iptv/controllers/theme_provider.dart';
import 'package:rensi_iptv/input/remote_key_interceptor.dart';
import 'package:rensi_iptv/main.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/series.dart';
import 'package:rensi_iptv/models/series_response.dart';
import 'package:rensi_iptv/repositories/iptv_repository.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/series/episode_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/screens/playlist_screen.dart';
import 'package:rensi_iptv/services/cast/cast_protocol.dart';
import 'package:rensi_iptv/services/cast/tv_receiver_service.dart';
import 'package:rensi_iptv/utils/audio_handler.dart';
import 'package:rensi_iptv/widgets/cast/tv_receiver_host.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import '../../integration/player_e2e_support.dart';
import 'settings_harness.dart';

/// El receptor sin red: solo lo que llega del teléfono.
class _Phone extends Fake implements TvReceiverService {
  final loads = StreamController<CastLoadRequest>.broadcast(sync: true);
  final commands = StreamController<Map<String, dynamic>>.broadcast(sync: true);
  @override
  Stream<CastLoadRequest> get onLoad => loads.stream;
  @override
  Stream<Map<String, dynamic>> get onCommand => commands.stream;
}

/// El panel tarda en decir qué episodios hay.
class _Panel extends Fake implements IptvRepository {
  final answer = Completer<List<EpisodesData>>();
  bool asked = false;
  @override
  Future<SeriesDetailResponse?> getSeriesInfo(String seriesId,
      {bool forceRefresh = false}) async {
    asked = true;
    final episodes = await answer.future;
    return SeriesDetailResponse(
      seriesInfo: SeriesInfosData(
          id: 1,
          seriesId: seriesId,
          name: 'Serie',
          playlistId: episodes.first.playlistId),
      seasons: const [],
      episodes: episodes,
      playlistId: episodes.first.playlistId,
    );
  }
}

EpisodesData _episode(String playlistId) => EpisodesData(
      id: 1,
      seriesId: 's9',
      playlistId: playlistId,
      episodeId: 'e9',
      episodeNum: 1,
      title: 'Episodio',
      season: 1,
    );

const _locked = 'Rensi está bloqueado';

class _Home extends StatefulWidget {
  const _Home();
  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> {
  @override
  void initState() {
    super.initState();
    TvHomeService.instance.onHomeReady(this);
  }

  @override
  void dispose() {
    TvHomeService.instance.onHomeGone(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: Text('inicio'));
}

/// La app como en `main.dart`: el marco envuelve al navegador entero.
Future<void> _pumpApp(WidgetTester tester,
    {Widget home = const _Home()}) async {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = const Size(1920, 1080);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    navigatorKey: appNavigatorKey,
    theme: AppThemes.darkTheme,
    locale: const Locale('es'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    builder: (_, child) => SettingsAppFrame(child: child!),
    home: home,
  ));
  await letDataIn(tester);
}

Future<void> _background(WidgetTester tester) async {
  for (final s in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
    tester.binding.handleAppLifecycleStateChanged(s);
  }
  await letDataIn(tester);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final service = ParentalService.instance;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  var exits = 0;

  Future<void> press(WidgetTester tester, String playlistId,
      [TvHomeLink? link]) async {
    await tester.runAsync(() => messenger.handlePlatformMessage(
          TvHomeService.channel.name,
          TvHomeService.channel.codec.encodeMethodCall(MethodCall(
            'onLink',
            (link ??
                    TvHomeLink(
                        playlistId: playlistId,
                        type: 'movie',
                        id: 'no-existe'))
                .toUri(),
          )),
          (_) {},
        ));
    await letDataIn(tester);
  }

  setUpAll(() async {
    await loadFonts();
    MediaKit.ensureInitialized();
  });
  setUp(() async {
    exits = 0;
    await setUpHarness();
    TvHomeService.instance.resetForTest();
    TvHomeService.instance.supportedForTest = true;
    messenger.setMockMethodCallHandler(
        TvHomeService.channel, (_) async => null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.pop') exits++;
      return null;
    });
  });
  tearDown(() async {
    TvHomeService.instance.resetForTest();
    messenger.setMockMethodCallHandler(TvHomeService.channel, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    service.relock();
    await tearDownHarness();
  });

  Future<String> protectedApp(WidgetTester tester) async {
    final source = await seedSource(tester);
    await tester.runAsync(TvHomeService.instance.start);
    TvHomeService.instance.supportedForTest = false; // sin temporizadores
    await setPin(tester, '1234', unlocked: true);
    await tester.runAsync(() => parentalScopePref.write(['app']));
    await _pumpApp(tester);
    expect(find.text('inicio'), findsOneWidget);
    return source.id;
  }

  // El título no existe: el enlace, al abrirse, lo dice. Así se ve cuándo se
  // atiende sin necesitar un reproductor.
  const opened = 'Este título ya no está en tu lista';

  testWidgets('un enlace espera al PIN', (tester) async {
    final id = await protectedApp(tester);
    service.relock();
    // Sin aviso todavía de que la app vuelve: el enlace llega antes.
    await press(tester, id);
    expect(find.text(_locked), findsOneWidget);
    expect(find.text(opened, skipOffstage: false), findsNothing);

    await typePin(tester, '1234');
    await letDataIn(tester);
    expect(find.text(_locked), findsNothing);
    expect(find.text(opened), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
  });

  for (final late in [false, true]) {
    testWidgets(
        'un episodio no suena hasta dar el PIN'
        '${late ? ', aunque se bloquee mientras carga' : ''}', (tester) async {
      installPlayerPluginFakes(tester);
      GetIt.instance.registerSingleton<MyAudioHandler>(MyAudioHandler());
      final id = await protectedApp(tester);
      TvHomeService.instance.appUnlocked = AppLock.opened; // como `main()`
      final panel = _Panel();
      AppState.xtreamCodeRepository = panel;
      addTearDown(() => AppState.xtreamCodeRepository = null);
      await tester.runAsync(() => harnessDb.insertSeriesStreams(
          [SeriesStream(playlistId: id, seriesId: 's9', name: 'Serie')]));
      Finder episode() => find.byType(EpisodeScreen, skipOffstage: false);
      final link = TvHomeLink(
          playlistId: id,
          type: 'episode',
          id: 'e9',
          seriesId: 's9',
          play: true);

      if (!late) {
        service.relock();
        panel.answer.complete([_episode(id)]);
      }
      await press(tester, id, link);
      if (late) {
        expect(panel.asked, isTrue, reason: 'cargando');
        expect(AppLock.locked.value, isFalse);
        service.relock();
        await _background(tester);
        panel.answer.complete([_episode(id)]);
        await letDataIn(tester);
      }
      expect(find.text(_locked), findsOneWidget);
      expect(episode(), findsNothing);

      await typePin(tester, '1234');
      for (var i = 0; i < 20 && episode().evaluate().isEmpty; i++) {
        await letDataIn(tester);
      }
      expect(episode(), findsOneWidget);
      await disposePlayerCleanly(tester);
    });
  }

  testWidgets('dentro del plazo se abre sin preguntar', (tester) async {
    final id = await protectedApp(tester);
    await press(tester, id);
    expect(find.text(opened), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('al bloquear se pausa lo que suena; ATRÁS sale de la app',
      (tester) async {
    final id = await protectedApp(tester);
    unawaited(appNavigatorKey.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('película')))));
    await settle(tester);
    var pauses = 0;
    final sub = EventBus().on<bool>('player_pause').listen((_) => pauses++);
    addTearDown(sub.cancel);

    service.relock();
    await _background(tester);
    expect(find.text(_locked), findsOneWidget);
    expect(pauses, 1);

    await systemBack(tester);
    expect(exits, 1);
    expect(find.text('película', skipOffstage: false), findsOneWidget,
        reason: 'ATRÁS no toca lo que hay debajo');
    await back(tester);
    expect(exits, 2);

    // Lo que esperaba cuando se marchó sin PIN ya no se abre.
    await press(tester, id);
    await systemBack(tester);
    await typePin(tester, '1234');
    await letDataIn(tester);
    expect(find.text(opened), findsNothing);
    expect(AppLock.locked.value, isFalse);

    // Desbloqueada, ATRÁS vuelve a ser de la app.
    final before = exits;
    unawaited(appNavigatorKey.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('otra')))));
    await settle(tester);
    await systemBack(tester);
    expect(find.text('otra'), findsNothing);
    expect(exits, before);
    expect(tester.takeException(), isNull);
  });

  /// Fuera de primer plano, sin que la app haya vuelto todavía.
  void away(WidgetTester tester) => tester.binding
      .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  void front(WidgetTester tester) => tester.binding
      .handleAppLifecycleStateChanged(AppLifecycleState.resumed);

  group('envío desde el teléfono', () {
    late _Phone phone;
    setUp(() {
      phone = TvReceiverHost.debugService = _Phone();
      GetIt.instance.registerSingleton<MyAudioHandler>(MyAudioHandler());
    });
    tearDown(() => TvReceiverHost.debugService = null);

    CastLoadRequest load(String id) => CastLoadRequest(
          channelId: id,
          contentType: 'vod',
          url: 'http://127.0.0.1:1/$id.mp4',
          username: '',
          password: '',
          title: id,
        );
    Finder player() => find.byType(PlayerWidget, skipOffstage: false);

    testWidgets('en segundo plano y vencido el plazo, espera al PIN',
        (tester) async {
      installPlayerPluginFakes(tester);
      await seedSource(tester);
      await setPin(tester, '1234', unlocked: true);
      await tester.runAsync(() => parentalScopePref.write(['app']));
      await _pumpApp(tester,
          home: const TvReceiverHost(child: Scaffold(body: Text('inicio'))));
      away(tester);
      service.relock();
      phone.loads.add(load('uno'));
      await letDataIn(tester);
      expect(player(), findsNothing);
      expect(AppLock.locked.value, isTrue);
      phone.loads.add(load('dos'));
      front(tester);
      await letDataIn(tester);
      expect(player(), findsNothing);

      await typePin(tester, '1234');
      await letDataIn(tester);
      expect(tester.widget<PlayerWidget>(player()).contentItem.name, 'dos');

      // Parar bajo el bloqueo cierra el vídeo, no la app.
      service.relock();
      await _background(tester);
      expect(find.text(_locked), findsOneWidget);
      phone.commands.add({'c': CmdType.playPause});
      await letDataIn(tester);
      phone.commands.add({'c': CmdType.stop});
      await letDataIn(tester);
      expect(player(), findsNothing);
      expect(exits, 0);
      await systemBack(tester);
      expect(exits, 1, reason: 'ATRÁS sigue saliendo de la app');
      await disposePlayerCleanly(tester);
    });
  });

  testWidgets('de extremo a extremo: la app de verdad no enseña nada sin PIN',
      (tester) async {
    TvReceiverHost.debugService = _Phone();
    addTearDown(() => TvReceiverHost.debugService = null);
    RemoteKeyInterceptor.instance.install();
    addTearDown(RemoteKeyInterceptor.instance.uninstall);
    await setPin(tester, '1234');
    await tester.runAsync(() => parentalScopePref.write(['app']));
    await tester.runAsync(() => UserPreferences.setLocale('es'));
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(1920, 1080);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => LocaleProvider()),
        ChangeNotifierProvider(create: (_) => ActivePlaylistController()),
        ChangeNotifierProvider(create: (_) => PlaylistController()),
        ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ChangeNotifierProvider(create: (_) => CastSenderController()),
      ],
      child: const MyApp(),
    ));
    await letDataIn(tester);
    Finder app() => find.byType(PlaylistScreen, skipOffstage: false);
    expect(find.byType(ParentalLockScreen), findsOneWidget);
    expect(app(), findsNothing);

    await typePin(tester, '1234');
    await letDataIn(tester);
    expect(find.byType(ParentalLockScreen), findsNothing);
    expect(app(), findsOneWidget);
    expectFocused();

    service.relock();
    await _background(tester);
    expect(find.byType(ParentalLockScreen), findsOneWidget);
    expect(find.byType(PlaylistScreen), findsNothing, reason: 'tapada');
    // Ni un botón del mando actúa debajo (F1 abre algo en el mapa de fábrica).
    for (final key in [
      LogicalKeyboardKey.contextMenu,
      LogicalKeyboardKey.browserSearch,
    ]) {
      try {
        await dpad(tester, key);
      } catch (_) {/* sin tecla física en el banco */}
    }
    expect(appNavigatorKey.currentState!.canPop(), isFalse);
    await systemBack(tester);
    expect(exits, 1);
    await typePin(tester, '1234');
    expect(app(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
