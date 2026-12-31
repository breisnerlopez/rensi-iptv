// Cada acción del mando que el selector ofrece llega a una pantalla REAL y hace
// algo. Las del armazón y del reproductor están en remote_bridges_test.dart.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/input/input.dart';
import 'package:rensi_iptv/input/player_remote_actions.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/home_shell.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/catalog/catalog_controller.dart';
import 'package:rensi_iptv/screens/catalog/catalog_grid.dart';
import 'package:rensi_iptv/screens/catalog/catalog_screen.dart';
import 'package:rensi_iptv/screens/epg/epg_grid.dart';
import 'package:rensi_iptv/screens/epg/epg_guide_controller.dart';
import 'package:rensi_iptv/screens/epg/epg_guide_screen.dart';
import 'package:rensi_iptv/screens/movies/movie_screen.dart';
import 'package:rensi_iptv/screens/series/series_screen.dart';
import 'package:rensi_iptv/redesign/search_redesign.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_player_controller.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_player_controls.dart';

import '../design/design_harness.dart' show pumpDesign, tvSurface;
import '../helpers/catalog_seed.dart';
import '../screens/detail/detail_harness.dart';
import '../screens/epg/guide_support.dart';
import '../widgets/player/controls/fake_controls_delegate.dart';
import 'support.dart';

bool run(RensiAction a) =>
    RemoteActions.runDirectly(a, RemoteContextInfo.current());

void main() {
  test('ninguna acción se queda sin consumidor sin decir por qué', () {
    for (final e in RemoteActions.awaitingConsumer.entries) {
      expect(e.value.trim(), isNotEmpty, reason: '${e.key}');
    }
    expect(RemoteActions.awaitingConsumer, isEmpty);
  });

  testWidgets('con `onlyWithFocus`, solo la pantalla que tiene el foco',
      (tester) async {
    final log = <String>[];
    final a = FocusNode(), b = FocusNode();
    addTearDown(a.dispose);
    addTearDown(b.dispose);
    Widget part(String name, FocusNode node) => RemoteActionScope(
          onlyWithFocus: true,
          actions: {
            RensiAction.listStart: (_) {
              log.add(name);
              return true;
            },
          },
          child: Focus(focusNode: node, child: const SizedBox()),
        );
    await tester.pumpWidget(Column(children: [part('a', a), part('b', b)]));
    a.requestFocus();
    await tester.pump();
    expect(run(RensiAction.listStart), isTrue);
    b.requestFocus();
    await tester.pump();
    expect(run(RensiAction.listStart), isTrue);
    b.unfocus();
    await tester.pump();
    expect(run(RensiAction.listStart), isFalse);
    expect(log, ['a', 'b']);
  });

  group('catálogo', () {
    setUp(() async {
      await setUpHarness(tv: true);
      await loadFonts();
      AppState.currentPlaylist = catalogPlaylist;
      await seedCatalogCategories(harnessDb, movies: 4, series: 3);
      await harnessDb.insertVodStreams(syntheticMovies(300, categories: 4));
      await UserPreferences.setCatalogView(
          const CatalogSettings(scope: CatalogScope(CatalogScopeType.all))
              .encode(),
          series: false);
    });
    tearDown(tearDownHarness);

    Future<CatalogController> open(WidgetTester tester) async {
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await pumpScreen(
          tester, const Scaffold(body: CatalogScreen(kind: CatalogKind.movies)),
          size: null);
      return tester.widget<CatalogGrid>(find.byType(CatalogGrid)).controller;
    }

    testWidgets('principio, final, vista, visto y Mi lista', (tester) async {
      final c = await open(tester);
      expect(run(RensiAction.listEnd), isTrue);
      await settle(tester);
      expect(c.selected.value, c.total - 1);
      expect(run(RensiAction.listStart), isTrue);
      await settle(tester);
      expect(c.selected.value, 0);

      final card = c.withCard;
      expect(run(RensiAction.toggleView), isTrue);
      await settle(tester);
      expect(c.withCard, !card);

      expect(run(RensiAction.markWatched), isTrue);
      await settle(tester);
      expect(c.entryAt(0)!.watched, isTrue);
      expect(run(RensiAction.toggleMyList), isTrue);
      await settle(tester);
      expect(c.entryAt(0)!.favorite, isTrue);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('letras y filtros abren su panel; debajo de él, nada',
        (tester) async {
      await open(tester);
      expect(run(RensiAction.jumpToLetter), isTrue);
      await settle(tester);
      expect(ModalRoute.of(tester.element(find.byType(CatalogScreen)))!
          .isCurrent, isFalse);
      expect(run(RensiAction.sortFilter), isFalse,
          reason: 'el catálogo está tapado');
      await back(tester);
      expect(run(RensiAction.sortFilter), isTrue);
      await settle(tester);
      expect(ModalRoute.of(tester.element(find.byType(CatalogScreen)))!
          .isCurrent, isFalse);
    });
  });

  group('fichas', () {
    tearDown(tearDownDetail);

    testWidgets('película: marcar vista', (tester) async {
      final s = FakeServices(tmdbResult: movieTmdb);
      await setUpDetail(s, tv: true);
      await openDetail(tester, MovieScreen(contentItem: movieItem()));
      expect(run(RensiAction.markWatched), isTrue);
      await settle(tester);
      expect(s.rows.keys, ['m1']);
      expect(run(RensiAction.markWatched), isTrue);
      await settle(tester);
      expect(s.rows, isEmpty);
    });

    testWidgets('serie: el episodio enfocado, y los extremos de la lista',
        (tester) async {
      final s = FakeServices(fetched: seriesDetail({1: 8, 2: 10}));
      await setUpDetail(s, tv: true);
      await openDetail(tester, SeriesScreen(contentItem: seriesItem()));
      expect(focusKey(), 'f:ficha:episodio:s1e1');
      expect(run(RensiAction.listEnd), isTrue);
      await settle(tester);
      expect(focusKey(), 'f:ficha:episodio:s1e8');
      expect(run(RensiAction.markWatched), isTrue);
      await settle(tester);
      expect(s.rows.keys, ['s1e8']);
      expect(run(RensiAction.listStart), isTrue);
      await settle(tester);
      expect(focusKey(), 'f:ficha:episodio:s1e1');
    });
  });

  group('guía real', () {
    Future<void> pumpGuide(WidgetTester tester) async {
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump(const Duration(milliseconds: 120));
      }
    }

    Future<HomeShellState> openShell(WidgetTester tester) async {
      await tester.runAsync(() => setUpGuide(channels: 40));
      addTearDown(() => tester.runAsync(tearDownGuide));
      tester.useTv();
      await tester.pumpWidget(remoteApp(HomeShell(
        playlist: guidePlaylist,
        sections: AppSection.values,
        onSearch: () {},
        onDownloads: () {},
        pageBuilder: (_, s) => Center(
            child: TextButton(
                autofocus: true, onPressed: () {}, child: Text(s.name))),
      )));
      await pumpGuide(tester);
      return tester.state<HomeShellState>(find.byType(HomeShell));
    }

    testWidgets('los botones de sección e Inicio la cierran', (tester) async {
      final shell = await openShell(tester);
      for (final (action, section) in [
        (RensiAction.goMovies, AppSection.movies),
        (RensiAction.goSettings, AppSection.settings),
        (RensiAction.goLive, AppSection.live),
        (RensiAction.goHome, AppSection.home),
      ]) {
        unawaited(appNavigatorKey.currentState!.push(MaterialPageRoute<void>(
            builder: (_) => EpgGuideScreen(
                store: FakeEpgStore(), clock: () => guideNow))));
        await pumpGuide(tester);
        expect(RemoteContextInfo.current().context, RemoteContext.guide);
        expect(run(action), isTrue);
        await pumpGuide(tester);
        expect(find.byType(EpgGuideScreen), findsNothing, reason: '$action');
        expect(shell.current, section);
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('Live TV sin último canal abre En vivo', (tester) async {
      final shell = await openShell(tester);
      RemoteKeyInterceptor.instance.install();
      addTearDown(RemoteKeyInterceptor.instance.uninstall);
      await tester.tapKey(RemoteKeys.liveTv);
      await pumpGuide(tester);
      expect(shell.current, AppSection.live);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });

    group('sobre el vídeo', () {
      late FakeControlsDelegate d;
      late TvPlayerController c;
      final video = find.byType(TvPlayerControls, skipOffstage: false);
      final guide = find.byType(EpgGuideScreen);

      Future<void> openGuide(WidgetTester tester) async {
        await openShell(tester);
        RemoteKeyInterceptor.instance.install();
        addTearDown(RemoteKeyInterceptor.instance.uninstall);
        d = FakeControlsDelegate.live();
        c = TvPlayerController(delegate: d);
        final detach = PlayerRemoteActions.attach(c);
        addTearDown(() {
          detach();
          c.dispose();
        });
        ContentItem channel(int i) =>
            ContentItem('$i', 'Canal $i', '', ContentType.liveStream);
        PlayerState.queue = [for (var i = 1; i <= 12; i++) channel(i)];
        PlayerState.currentContent = channel(1);
        addTearDown(() {
          PlayerState.queue = null;
          PlayerState.currentContent = null;
        });
        unawaited(appNavigatorKey.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => PopScope(
            canPop: false,
            child: Scaffold(
              body: RemoteContextScope(
                remoteContext: RemoteContext.livePlayer,
                child: Focus(
                  autofocus: true,
                  onKeyEvent: (_, e) => c.handleKey(e),
                  child: TvPlayerControls(controller: c),
                ),
              ),
            ),
          ),
        )));
        await pumpGuide(tester);
        expect(run(RensiAction.guideOverlay), isTrue);
        await pumpGuide(tester);
        expect(guide, findsOneWidget);
        expect(video, findsOneWidget);
        d.log.clear();
      }

      Future<void> close(WidgetTester tester) async {
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));
        expect(tester.takeException(), isNull);
      }

      testWidgets('ABAJO y OK ponen ese canal en el mismo reproductor',
          (tester) async {
        await openGuide(tester);
        await tester.tapKey(RemoteKeys.down);
        await tester.tapKey(RemoteKeys.down);
        final grid = tester.widget<EpgGrid>(find.byType(EpgGrid)).controller;
        final id = grid.focusedChannel!.id;
        expect(id, isNot('1'));
        await tester.tapKey(RemoteKeys.ok);
        await pumpGuide(tester);
        expect(guide, findsNothing);
        expect(video, findsOneWidget);
        expect(
            d.log,
            contains('index '
                '${PlayerState.queue!.indexWhere((q) => q.id == id)}'));
        await close(tester);
      });

      testWidgets('BUSCAR cierra el vídeo de debajo', (tester) async {
        await openGuide(tester);
        await tester.tapKey(RemoteKeys.search);
        await pumpGuide(tester);
        expect(find.byType(SearchRedesign), findsOneWidget);
        expect(video, findsNothing);
        await close(tester);
      });

      testWidgets('Live TV con otro último canal cierra antes el que hay',
          (tester) async {
        await openGuide(tester);
        await tester.runAsync(() => WatchHistoryService().saveWatchHistory(
              WatchHistory(
                playlistId: guidePlaylist.id,
                contentType: ContentType.liveStream,
                streamId: 'ya-no-existe',
                title: 'Otro',
                lastWatched: DateTime(2026),
              ),
            ));
        await tester.tapKey(RemoteKeys.liveTv);
        await tester.tapKey(RemoteKeys.liveTv);
        await pumpGuide(tester);
        expect(guide, findsNothing);
        expect(video, findsNothing);
        await close(tester);
      });

      testWidgets('Live TV con el que ya suena vuelve a él', (tester) async {
        await openGuide(tester);
        await tester.runAsync(() => WatchHistoryService().saveWatchHistory(
              WatchHistory(
                playlistId: guidePlaylist.id,
                contentType: ContentType.liveStream,
                streamId: '1',
                title: 'Canal 1',
                lastWatched: DateTime(2026),
              ),
            ));
        await tester.tapKey(RemoteKeys.liveTv);
        await pumpGuide(tester);
        expect(guide, findsNothing);
        expect(video, findsOneWidget);
        await close(tester);
      });

      testWidgets('con un diálogo encima, nada llega al canal que suena',
          (tester) async {
        await openGuide(tester);
        unawaited(showDialog<void>(
          context: tester.element(guide),
          builder: (_) => AlertDialog(
              content: TextButton(
                  autofocus: true, onPressed: () {}, child: const Text('X'))),
        ));
        await pumpGuide(tester);
        for (final k in [RemoteKeys.yellow, RemoteKeys.star, RemoteKeys.blue]) {
          await tester.tapKey(k);
        }
        expect(d.log, isEmpty);
        await close(tester);
      });
    });
  });

  testWidgets('guía: contexto propio, ahora, días y grupos', (tester) async {
    Future<void> settleGuide() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump(const Duration(milliseconds: 120));
      }
    }

    await tester.runAsync(() => setUpGuide(channels: 40));
    addTearDown(() => tester.runAsync(tearDownGuide));
    await pumpDesign(
      tester,
      EpgGuideScreen(store: FakeEpgStore(), clock: () => guideNow),
      surface: tvSurface,
      raw: true,
      locale: const Locale('es'),
    );
    addTearDown(() => tester.pumpWidget(const SizedBox()));
    await settleGuide();
    final EpgGuideController c =
        tester.widget<EpgGrid>(find.byType(EpgGrid)).controller;
    expect(RemoteContextInfo.current().context, RemoteContext.guide);
    expect(RemoteContextInfo.current().onControls, isFalse);

    final home = c.viewStart.value;
    expect(run(RensiAction.guideNextDay), isTrue);
    await settleGuide();
    expect(c.viewStart.value, home + 86400);
    expect(run(RensiAction.guidePreviousDay), isTrue);
    await settleGuide();
    expect(c.viewStart.value, home);
    expect(run(RensiAction.guideNextDay), isTrue);
    expect(run(RensiAction.guideNow), isTrue);
    await settleGuide();
    expect(c.viewStart.value, home);

    expect(run(RensiAction.channelGroups), isTrue);
    await settleGuide();
    expect(RemoteContextInfo.current().onControls, isTrue);
    expect(run(RensiAction.channelGroups), isTrue);
    await settleGuide();
    expect(RemoteContextInfo.current().onControls, isFalse);
  });

  testWidgets('búsqueda por voz: al abrir y con la búsqueda delante',
      (tester) async {
    await setUpHarness(tv: true);
    addTearDown(tearDownHarness);
    await loadFonts();
    AppState.currentPlaylist = catalogPlaylist;
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('info.breisner.rensi.iptv/voice'),
      (call) async {
        calls.add(call.method);
        return call.method == 'isVoiceAvailable' ? true : null;
      },
    );
    await pumpScreen(
        tester, SearchRedesign(startWithVoice: true, onOpen: (_) {}));
    await settle(tester);
    int listened() => calls.where((c) => c == 'startVoiceSearch').length;
    expect(listened(), 1);
    expect(run(RensiAction.voiceSearch), isTrue);
    await settle(tester);
    expect(listened(), 2);
  });
}
