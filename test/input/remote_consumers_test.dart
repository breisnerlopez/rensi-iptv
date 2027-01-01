// Cada acción del mando que el selector ofrece llega a una pantalla REAL y hace
// algo. Las del armazón y del reproductor están en remote_bridges_test.dart.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/input/input.dart';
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
import 'package:rensi_iptv/services/app_state.dart';

import '../design/design_harness.dart' show pumpDesign, tvSurface;
import '../helpers/catalog_seed.dart';
import '../screens/detail/detail_harness.dart';
import '../screens/epg/guide_support.dart';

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
    // El instante en que se descarta el OK que cerró la anterior.
    await tester.pump(const Duration(milliseconds: 700));
    expect(run(RensiAction.voiceSearch), isTrue);
    await settle(tester);
    expect(listened(), 2);
    await tester.pump(const Duration(seconds: 7)); // el aviso
  });
}
