import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/design/design.dart' show RensiFocusable, RensiPosterCard;
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/guide_bridge.dart';
import 'package:rensi_iptv/navigation/home/home_layout.dart';
import 'package:rensi_iptv/navigation/home_shell.dart';
import 'package:rensi_iptv/navigation/resume_point.dart';
import 'package:rensi_iptv/navigation/source_panel.dart';
import 'package:rensi_iptv/redesign/list_redesign.dart';
import 'package:rensi_iptv/redesign/live_redesign.dart';
import 'package:rensi_iptv/repositories/favorites_repository.dart';
import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/m3u/m3u_home_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_home_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_data_loader_screen.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/tv_home_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/utils/app_themes.dart';
import 'package:rensi_iptv/widgets/cast/tv_receiver_host.dart';
import 'package:rensi_iptv/widgets/live/live_channel_pager.dart';
import 'package:rensi_iptv/widgets/live/live_channel_source.dart';

import '../integration/seed.dart';
import 'nav_harness.dart';

/// 300 canales en una categoría, con números del proveedor (de 10 en 10) o sin
/// ellos.
Future<void> _seedChannels(AppDatabase db, {bool numbers = false}) async {
  await db.insertPlaylist(fakePlaylist);
  await db.insertCategories([
    Category(
        categoryId: 'a',
        categoryName: 'Aaa',
        parentId: 0,
        playlistId: 'p1',
        type: CategoryType.live),
  ]);
  await db.insertLiveStreams([
    for (var i = 0; i < 300; i++)
      LiveStream(
          streamId: 's$i',
          name: 'Canal $i',
          streamIcon: '',
          categoryId: 'a',
          epgChannelId: '',
          playlistId: 'p1',
          number: numbers ? (i + 1) * 10 : null),
  ]);
}

Future<List<String>> _pumpLive(WidgetTester t, {bool playLast = false}) async {
  final played = <String>[];
  await pumpAt(
      t,
      HomeShell(
          playlist: fakePlaylist,
          sections: AppSection.values,
          initialSection: AppSection.live,
          onSearch: () {},
          onDownloads: () {},
          pageBuilder: (_, s) => s == AppSection.live
              ? LiveRedesign(
                  playlist: fakePlaylist,
                  playLastChannel: playLast,
                  onPlay: (it) => played.add(it.id))
              : const SizedBox()),
      tv960);
  await settle(t);
  return played;
}

String? _counter(WidgetTester t) =>
    t.widget<Text>(find.byKey(const ValueKey('live_counter'))).data;

void main() {
  setUpAll(loadFonts);
  setUp(resetNavigation);
  setUp(() async {
    await setUpHarness();
    AppState.currentPlaylist = fakePlaylist;
  });
  tearDown(() async {
    resetNavigation();
    await tearDownHarness();
  });

  group('TV en vivo: ir a un canal', () {
    testWidgets('contador, pantalla siguiente y teclado de números',
        (t) async {
      await t.runAsync(() => _seedChannels(harnessDb));
      final played = await _pumpLive(t);
      expect(_counter(t), '1 / 300');
      await key(t, kDown, times: 2);
      expect(_counter(t), '3 / 300');

      await key(t, kRight);
      for (var i = 0; i < 5 && focusedKey() != 'f:live:page_down'; i++) {
        await key(t, i < 3 ? kDown : kRight);
      }
      for (var i = 0; i < 2 && focusedKey() != 'f:live:page_down'; i++) {
        await key(t, kRight);
      }
      expect(focusedKey(), 'f:live:page_down');
      await key(t, kOk);
      await settle(t);
      expect(focusedKey(), 'f:live:page_down', reason: 'se puede repetir');
      expect(_counter(t), isNot('3 / 300'));

      await key(t, kLeft);
      expect(focusedKey(), 'f:live:number');
      await key(t, kOk);
      await settle(t);
      expect(focusedKey(), 'f:number:1');
      await shot(t, 'nav_number_pad.png');
      await key(t, kOk);
      await key(t, kRight);
      await key(t, kOk);
      await key(t, kOk);
      expect(t.widget<Text>(find.byKey(const ValueKey('number_value'))).data,
          '122');
      for (var i = 0; i < 6 && focusedKey() != 'f:number:go'; i++) {
        await key(t, i < 3 ? kDown : kRight);
      }
      await key(t, kOk);
      await settle(t);
      await t.pump(const Duration(milliseconds: 300));
      expect(focusedKey(), 'f:live:channel:121');
      expect(_counter(t), '122 / 300');
      await shot(t, 'nav_live_jump.png');
      await key(t, kOk);
      expect(played, ['s121']);
    });

    testWidgets('las cifras del mando llevan al número del proveedor',
        (t) async {
      await t.runAsync(() => _seedChannels(harnessDb, numbers: true));
      await _pumpLive(t);
      for (final k in [
        LogicalKeyboardKey.digit9,
        LogicalKeyboardKey.digit9,
        LogicalKeyboardKey.digit5,
      ]) {
        await key(t, k);
      }
      expect(find.byKey(const ValueKey('live_digits')), findsOneWidget);
      await t.pump(LiveRedesign.digitsDelay);
      await settle(t);
      await t.pump(const Duration(milliseconds: 300));
      expect(focusedKey(), 'f:live:channel:99',
          reason: 'no hay 995: el siguiente es el 1000');
      for (var i = 0; i < 5; i++) {
        await key(t, LogicalKeyboardKey.digit9);
      }
      await t.pump(LiveRedesign.digitsDelay);
      await settle(t);
      expect(focusedKey(), 'f:live:channel:99', reason: 'no existe: no mueve');
      expect(find.byType(SnackBar), findsOneWidget);
    });

    testWidgets('«Último canal» lo pone al abrir', (t) async {
      await t.runAsync(() async {
        await _seedChannels(harnessDb);
        await WatchHistoryService().saveWatchHistory(WatchHistory(
            playlistId: 'p1',
            contentType: ContentType.liveStream,
            streamId: 's7',
            title: 'Canal 7',
            lastWatched: DateTime(2026, 5)));
      });
      expect(await _pumpLive(t, playLast: true), ['s7']);
    });

    testWidgets('la tecla GUÍA y el botón «Guía» abren la rejilla', (t) async {
      await t.runAsync(() => _seedChannels(harnessDb));
      final opened = <String?>[];
      await _pumpLive(t);
      GuideBridge.open = (context, {channel}) async =>
          opened.add(channel?.id);
      await t.sendKeyEvent(LogicalKeyboardKey.guide,
          physicalKey: PhysicalKeyboardKey.info);
      await t.pump();
      // Con el foco en un canal, la guía se abre en ese canal.
      expect(opened, ['s0']);
      await key(t, kDown);
      await t.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('f:live:guide')), findsOneWidget);
      t
          .widget<RensiFocusable>(find.byKey(const ValueKey('f:live:guide')))
          .onPressed!();
      expect(opened, ['s0', 's1']);
    });
  });

  test('una página que falla no se guarda vacía: se vuelve a pedir', () async {
    AppState.currentPlaylist = fakePlaylist;
    await _seedChannels(harnessDb);
    final source = _FlakySource(fakePlaylist);
    final all = (await source.groups()).firstWhere((g) => g.id == 'all');
    final pager = LiveChannelPager(source, all);
    addTearDown(pager.dispose);
    expect(pager.at(0), isNull);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(pager.at(0), isNull);
    expect(source.calls, 1, reason: 'sin insistir en cada fotograma');
    await Future<void>.delayed(LiveChannelPager.retryDelay);
    pager.at(0);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(pager.at(0)?.name, 'Canal 0');
  });

  group('Inicio configurable', () {
    test('orden y escondidas sobreviven, y lo desconocido se tolera', () {
      final l = HomeLayout.decode(['popular', '-mylist', 'del_futuro']);
      expect(l.order.toSet(), HomeBlock.values.toSet());
      expect(l.order.indexOf(HomeBlock.popular),
          lessThan(l.order.indexOf(HomeBlock.myList)));
      expect(l.hidden, {HomeBlock.myList});
      expect(HomeLayout.decode(l.encode()).order, l.order);
      expect(HomeLayout.decode(const []).order, HomeBlock.values);
    });

    testWidgets('Mi lista y lo reciente salen; se ordenan y esconden con el '
        'mando', (t) async {
      late Playlist p;
      await t.runAsync(() async {
        p = await seedXtreamHome(harnessDb);
        AppState.currentPlaylist = p;
        await FavoritesRepository().addFavorite(ContentItem(
            'vod_1_movie_1', 'John Wick', '', ContentType.vod));
      });
      await pumpAt(t, XtreamCodeHomeScreen(playlist: p), tv960);
      await settle(t);
      expect(find.byKey(const ValueKey('mylist')), findsOneWidget);
      expect(find.text('Películas añadidas recientemente'), findsOneWidget);
      await shot(t, 'nav_home_rows.png');

      for (var i = 0; i < 25 && focusedKey() != 'f:home:customize'; i++) {
        await key(t, kDown);
      }
      expect(find.text('Personalizar Inicio'), findsOneWidget);
      await key(t, kOk);
      await settle(t);
      expect(focusedKey(), 'f:reorder:continue');
      await key(t, kDown, times: 4);
      expect(focusedKey(), 'f:reorder:mylist');
      // Coger, bajar dos y soltar.
      await key(t, kOk);
      await key(t, kDown, times: 2);
      expect(focusedKey(), 'f:reorder:mylist');
      await shot(t, 'nav_home_customize.png');
      await key(t, kOk);
      // Coger otra vez y arrepentirse.
      await key(t, kOk);
      await key(t, kUp, times: 3);
      await androidBack(t);
      expect(focusedKey(), 'f:reorder:mylist', reason: 'no sale de aquí');
      // Esconder la de debajo.
      await key(t, kDown, times: 2);
      expect(focusedKey(), 'f:reorder:popular');
      await key(t, kRight);
      expect(focusedKey(), 'f:home_row:popular');
      await key(t, kOk);
      await settle(t);
      expect(await UserPreferences.getHomeRows(), [
        'continue', 'from_phone', 'up_next', 'new_episodes', //
        'recent_movies', 'recent_series', 'mylist', 'because', '-popular', 'categories',
      ]);
      await androidBack(t);
      await settle(t);
      expect(find.byType(HomeShell), findsOneWidget);
      expectFocusVisible(t, 'Inicio al volver');
    });
  });

  testWidgets('Mi lista: ordenar con el mando y filtrar', (t) async {
    late Playlist p;
    await t.runAsync(() async {
      p = await seedXtreamHome(harnessDb);
      AppState.currentPlaylist = p;
      final repo = FavoritesRepository();
      for (final (id, name) in [
        ('vod_1_movie_0', 'Mad Max: Fury Road'),
        ('vod_1_movie_1', 'John Wick'),
      ]) {
        await repo.addFavorite(ContentItem(id, name, '', ContentType.vod));
      }
      await repo.addFavorite(ContentItem(
          'live_1_stream_0', 'ESPN', '', ContentType.liveStream));
    });
    await pumpAt(t, XtreamCodeHomeScreen(playlist: p, initialIndex: 4), tv960);
    await settle(t);
    expect(focusedKey(), startsWith('f:list:'));
    await shot(t, 'nav_my_list.png');
    Future<List<String>> order() async => (await t.runAsync(() async => [
          for (final f in await FavoritesRepository()
              .getAllFavoritesAcrossPlaylists())
            f.name,
        ]))!;
    final before = await order();

    t
        .widget<RensiFocusable>(find.byKey(const ValueKey('f:list:chip:reorder')))
        .onPressed!();
    await settle(t);
    await key(t, kOk);
    await key(t, kDown);
    await key(t, kOk);
    await settle(t);
    expect(await order(), [before[1], before[0], before[2]]);
    await androidBack(t);
    await settle(t);

    t
        .widget<RensiFocusable>(find.byKey(const ValueKey('f:list:chip:channels')))
        .onPressed!();
    await settle(t);
    expect(find.text('ESPN'), findsWidgets);
    expect(find.text('John Wick'), findsNothing);
  });

  testWidgets('Mi lista: quitar la enfocada pasa el foco a la vecina',
      (t) async {
    late Playlist p;
    await t.runAsync(() async {
      p = await seedXtreamHome(harnessDb);
      AppState.currentPlaylist = p;
      for (var i = 0; i < 4; i++) {
        await FavoritesRepository().addFavorite(
            ContentItem('vod_1_movie_$i', 'Título $i', '', ContentType.vod));
      }
    });
    await pumpAt(
        t,
        Scaffold(body: ListRedesign(onOpen: (_) async {})),
        tv960);
    await settle(t);
    await key(t, kRight);
    final gone = focusedKey()!;
    // Sin enfocarla: si no, volvería a ella el historial de foco de Flutter.
    final next = (t
            .widgetList<RensiPosterCard>(find.byType(RensiPosterCard))
            .elementAt(2)
            .key! as ValueKey<String>)
        .value;
    final id = gone.split(':').last;
    await t.runAsync(
        () => FavoritesRepository().removeFavorite(id, ContentType.vod));
    await settle(t);
    await t.pump(const Duration(milliseconds: 100));
    expect(next, isNot(gone));
    expect(focusedKey(), next, reason: 'la que ocupa su sitio');
    expectFocusVisible(t, 'Mi lista');
  });

  group('Al abrir la app', () {
    Future<StartPlan?> launch() => ResumePoint.launch('p1');

    test('manda el ajuste', () async {
      await UserPreferences.setStartSection('live');
      expect((await launch())!.section, AppSection.live);
      expect(await launch(), isNull, reason: 'solo una vez por arranque');
    });

    /// Se estaba en Películas, en «algo», y la app deja de estar.
    Future<void> leaveFromMovies({bool closed = false}) async {
      ResumePoint.rememberSection('p1', AppSection.movies);
      ResumePoint.rememberFocus('p1', AppSection.movies, 'algo');
      await ResumePoint.save(closed: closed);
      ResumePoint.reset();
    }

    const expected = {
      'home': AppSection.home,
      'movies': AppSection.movies,
      'series': AppSection.series,
      'live': AppSection.live,
      'channel': AppSection.live,
      'last': AppSection.movies,
    };
    test('hay una prueba por valor del ajuste',
        () => expect(expected.keys, unorderedEquals(startSectionValues)));

    for (final MapEntry(key: value, value: section) in expected.entries) {
      for (final closed in [false, true]) {
        test('en frío con «$value», ${closed ? 'tras ATRÁS' : 'la cerró el sistema'}: '
            'manda el ajuste', () async {
          await UserPreferences.setStartSection(value);
          await leaveFromMovies(closed: closed);
          ResumePoint.process = 'otro';
          final plan = (await launch())!;
          expect(plan.section, section);
          expect(plan.playLastChannel, value == 'channel');
          expect(plan.restoreFocus, value == 'last');
          expect(ResumePoint.takeFocus('p1', AppSection.movies),
              value == 'last' ? 'algo' : isNull);
        });
      }

      test('proceso vivo con «$value»: se retoma donde se estaba', () async {
        await UserPreferences.setStartSection(value);
        await leaveFromMovies();
        final plan = (await launch())!;
        expect(plan.section, AppSection.movies);
        expect(plan.playLastChannel, isFalse);
        expect(ResumePoint.takeFocus('p1', AppSection.movies), 'algo');
      });

      testWidgets('volver de segundo plano con «$value» no mueve nada',
          (t) async {
        final b = t.binding;
        addTearDown(
            () => b.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
        await UserPreferences.setStartSection(value);
        late Playlist p;
        await t.runAsync(() async => p = await seedXtreamHome(harnessDb));
        await pumpAt(t, XtreamCodeHomeScreen(playlist: p), tv960);
        await settle(t);
        shell(t).goTo(AppSection.settings);
        await settle(t);
        final was = focusedKey();
        for (final s in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          b.handleAppLifecycleStateChanged(s);
          await t.pump(const Duration(milliseconds: 100));
        }
        await settle(t);
        expect(shell(t).current, AppSection.settings);
        expect(focusedKey(), was);
        await t.pump(const Duration(seconds: 2));
      });
    }

    test('si se salió con ATRÁS, o era otra lista, no', () async {
      ResumePoint.rememberSection('p1', AppSection.series);
      await ResumePoint.save(closed: true);
      ResumePoint.reset();
      expect((await launch())!.section, AppSection.home);
      ResumePoint.reset();
      ResumePoint.rememberSection('otra', AppSection.series);
      await ResumePoint.save();
      ResumePoint.reset();
      expect((await launch())!.section, AppSection.home);
    });

    test('«Donde lo dejé» vale aunque se saliera', () async {
      await UserPreferences.setStartSection('last');
      ResumePoint.rememberSection('p1', AppSection.movies);
      await ResumePoint.save(closed: true);
      ResumePoint.reset();
      expect((await launch())!.section, AppSection.movies);
    });

    testWidgets('vuelve a la misma tarjeta del Inicio', (t) async {
      late Playlist p;
      await t.runAsync(() async => p = await seedXtreamHome(harnessDb));
      await pumpAt(t, XtreamCodeHomeScreen(playlist: p), tv960);
      await settle(t);
      await key(t, kDown);
      await key(t, kRight, times: 2);
      final was = focusedKey();
      await t.pump(const Duration(seconds: 2));
      await t.pumpWidget(const SizedBox());
      ResumePoint.reset();
      await pumpAt(t, XtreamCodeHomeScreen(playlist: p), tv960);
      await settle(t);
      await t.pump(const Duration(milliseconds: 500));
      expect(focusedKey(), was);
      expectFocusVisible(t, 'Inicio');
    });
  });

  test('las fuentes siguen el orden elegido y las nuevas van detrás', () {
    Playlist pl(String id) => Playlist(
        id: id,
        name: id,
        type: PlaylistType.m3u,
        createdAt: DateTime(2026));
    expect([
      for (final p in sortSources(
          [pl('a'), pl('b'), pl('c'), pl('d')], ['c', 'borrada', 'a']))
        p.id,
    ], ['c', 'a', 'b', 'd']);
  });

  testWidgets('cambiar de lista no se lleva por delante el receptor de TV',
      (t) async {
    // En teléfono: en una TV el receptor abriría un servidor de verdad.
    await setUpHarness(tv: false);
    ResumePoint.reset();
    late Playlist p;
    await t.runAsync(() async {
      p = await seedXtreamHome(harnessDb);
      await harnessDb.insertPlaylist(Playlist(
          id: 'otra',
          name: 'Otra lista',
          type: PlaylistType.m3u,
          url: 'http://otra.example/l.m3u',
          createdAt: DateTime(2025)));
    });
    await pumpAt(t, TvReceiverHost(child: XtreamCodeHomeScreen(playlist: p)),
        phone390);
    await settle(t);
    final host = t.state(find.byType(TvReceiverHost));
    await t.tap(find.text('Test Xtream'));
    await t.pumpAndSettle();
    await t.tap(find.text('Otra lista'));
    await settle(t);
    expect(find.byType(M3UHomeScreen), findsOneWidget);
    expect(AppState.currentPlaylist?.id, 'otra');
    expect(t.state(find.byType(TvReceiverHost)), same(host));
    expect(find.byType(HomeShell), findsOneWidget,
        reason: 'la lista anterior se ha desmontado');
  });

  testWidgets('salir con ATRÁS cuenta como salir, aunque Android mande '
      '`paused` después', (t) async {
    final exits = recordExits(t);
    final b = t.binding;
    addTearDown(() => b.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
    await pumpAt(
        t,
        HomeShell(
            playlist: fakePlaylist,
            sections: AppSection.values,
            initialSection: AppSection.live,
            onSearch: () {},
            onDownloads: () {},
            pageBuilder: (_, s) => TextButton(
                autofocus: true, onPressed: () {}, child: Text(s.name))),
        tv960);
    await settle(t);
    for (var i = 0; i < 4 && exits.isEmpty; i++) {
      await androidBack(t);
    }
    expect(exits, hasLength(1));
    b.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    b.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    b.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await t.pump(const Duration(seconds: 2));
    ResumePoint.reset();
    final plan = await ResumePoint.launch('p1');
    expect(plan!.section, AppSection.home, reason: 'manda start_section');
  });

  testWidgets('Ajustes restaurado al arrancar tiene el foco a la vista',
      (t) async {
    late Playlist p;
    await t.runAsync(() async => p = await seedXtreamHome(harnessDb));
    ResumePoint.rememberSection(p.id, AppSection.settings);
    await ResumePoint.save();
    ResumePoint.reset();
    await pumpAt(t, XtreamCodeHomeScreen(playlist: p), tv960);
    await settle(t);
    await t.pump(const Duration(milliseconds: 400));
    await settle(t);
    expect(shell(t).current, AppSection.settings);
    expectFocusVisible(t, 'Ajustes al arrancar');
    await key(t, kLeft);
    expect(focusedKey(), 'f:rail:settings', reason: 'la primera tecla ya vale');
  });

  testWidgets('bloquear una categoría la quita de «Añadido recientemente»',
      (t) async {
    late Playlist p;
    await t.runAsync(() async => p = await seedXtreamHome(harnessDb));
    await pumpAt(t, XtreamCodeHomeScreen(playlist: p), tv960);
    await settle(t);
    Finder inRow(String title) => find.descendant(
        of: find.byKey(const ValueKey('recent_movies')),
        matching: find.text(title));
    expect(inRow('John Wick'), findsWidgets);
    shell(t).goTo(AppSection.settings);
    await settle(t);
    await UserPreferences.setLockedCategories(['vod_1']);
    // Sin PIN el candado no cierra nada.
    await t.runAsync(() => ParentalService.instance.setPin('1234'));
    ParentalService.instance.relock();
    shell(t).goTo(AppSection.home);
    await settle(t);
    expect(inRow('John Wick'), findsNothing);
    expect(inRow('Superbad'), findsWidgets);
  });

  for (final tv in [true, false]) {
    testWidgets('ATRÁS en la carga, sin catálogo guardado, pregunta antes de cerrar '
        '(${tv ? 'TV' : 'teléfono'})', (t) async {
      await setUpHarness(tv: tv);
      final exits = recordExits(t);
      // Con catálogo guardado ATRÁS vuelve a él (test/screens/validacion).
      final p = Playlist(
        id: 'nueva',
        name: 'Nueva',
        type: PlaylistType.xtream,
        url: 'http://127.0.0.1:9',
        username: 'usuario',
        password: 'secreto',
        createdAt: DateTime(2026),
      );
      await t.binding.setSurfaceSize(tv ? tv960 : phone390);
      addTearDown(() => t.binding.setSurfaceSize(null));
      // Sin `pumpScreen`: sus animaciones no paran nunca.
      await t.pumpWidget(MaterialApp(
        theme: AppThemes.darkTheme,
        locale: const Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: XtreamCodeDataLoaderScreen(playlist: p),
      ));
      await t.pump(const Duration(milliseconds: 50));
      t.takeException(); // el desborde del cargador no es de esta prueba
      await androidBack(t);
      expect(exits, isEmpty);
      expect(find.byKey(const ValueKey('f:dialogo:0')), findsOneWidget);
      await androidBack(t);
      expect(find.byKey(const ValueKey('f:dialogo:0')), findsNothing);
      expect(exits, isEmpty);
      await androidBack(t);
      await t.tap(find.text('Salir'));
      await t.pump(const Duration(milliseconds: 300));
      expect(exits, hasLength(1));
    });
  }

  testWidgets('descarga fallida sin nada debajo: lo dice, y ATRÁS abre lo guardado',
      (t) async {
    late Playlist p;
    await t.runAsync(() async => p = await seedXtreamHome(harnessDb));
    AppState.currentPlaylist = p;
    await pumpAt(
        t, XtreamCodeDataLoaderScreen(playlist: p, refreshAll: true), tv960);
    for (var i = 0;
        i < 60 && find.textContaining('sigue disponible').evaluate().isEmpty;
        i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump(const Duration(milliseconds: 200));
    }
    expect(find.textContaining('sigue disponible'), findsOneWidget);
    await androidBack(t);
    await settle(t);
    expect(find.byType(XtreamCodeHomeScreen), findsOneWidget);
    expect(shell(t).current, AppSection.home);
  });

  testWidgets('una tarjeta del Inicio de Android deja Inicio detrás',
      (t) async {
    final messenger = t.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(TvHomeService.channel, (_) async => null);
    TvHomeService.instance
      ..resetForTest()
      ..supportedForTest = true;
    await t.runAsync(TvHomeService.instance.start);
    TvHomeService.instance.supportedForTest = false;
    addTearDown(() {
      TvHomeService.instance.resetForTest();
      messenger.setMockMethodCallHandler(TvHomeService.channel, null);
    });
    await t.pumpWidget(MaterialApp(
      navigatorKey: appNavigatorKey,
      theme: AppThemes.darkTheme,
      locale: const Locale('es'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: HomeShell(
          playlist: fakePlaylist,
          sections: AppSection.values,
          initialSection: AppSection.movies,
          onSearch: () {},
          onDownloads: () {},
          pageBuilder: (_, s) => TextButton(
              autofocus: true, onPressed: () {}, child: Text(s.name))),
    ));
    await settle(t);
    TvHomeService.instance.homeOwnerForTest = shell(t);
    unawaited(appNavigatorKey.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const Text('ficha'))));
    await t.pumpAndSettle();
    await t.runAsync(() => messenger.handlePlatformMessage(
            TvHomeService.channel.name,
            TvHomeService.channel.codec
                .encodeMethodCall(MethodCall('onLink', _link)),
            (_) {}));
    for (var i = 0; i < 10; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('ficha'), findsNothing);
    expect(shell(t).current, AppSection.home);
  });
}

final _link = const TvHomeLink(
        playlistId: 'p1', type: 'movie', id: 'no_existe')
    .toUri()
    .toString();

class _FlakySource extends LiveChannelSource {
  _FlakySource(super.playlist);
  int calls = 0;

  @override
  Future<List<ContentItem>> page(LiveGroup group, int offset,
      {int limit = LiveChannelSource.pageSize}) {
    if (++calls == 1) return Future.error(StateError('base ocupada'));
    return super.page(group, offset, limit: limit);
  }
}
