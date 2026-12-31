import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/input/remote_key_interceptor.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/mobile/phone_bars.dart';
import 'package:rensi_iptv/screens/catalog/catalog_controller.dart';
import 'package:rensi_iptv/screens/catalog/catalog_grid.dart';
import 'package:rensi_iptv/screens/catalog/catalog_panel.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_home_screen.dart';
import 'package:rensi_iptv/widgets/live/remote_list.dart';

import '../helpers/catalog_seed.dart';
import 'nav_harness.dart';

/// Las secciones DE VERDAD dentro del armazón táctil: caben, se recorren y no
/// pierden nada al girar o plegar.
Future<void> _seed(AppDatabase db) async {
  await db.insertPlaylist(catalogPlaylist);
  await seedCatalogCategories(db, movies: 4, series: 3);
  await db.insertCategories([
    Category(
        categoryId: 'l0',
        categoryName: 'Deportes',
        parentId: 0,
        playlistId: catalogPlaylist.id,
        type: CategoryType.live),
  ]);
  await db.insertVodStreams(syntheticMovies(700, categories: 4));
  await db.insertSeriesStreams(syntheticSeries(60, categories: 3));
  await db.insertLiveStreams([
    for (var i = 0; i < 400; i++)
      LiveStream(
          streamId: 'c$i',
          name: 'Canal $i',
          streamIcon: '',
          categoryId: 'l0',
          epgChannelId: '',
          playlistId: catalogPlaylist.id),
  ]);
}

Future<void> _open(WidgetTester tester, AppSection s) async {
  final rail = find.byKey(ValueKey('f:rail:${s.name}'));
  if (rail.evaluate().isNotEmpty) {
    await tester.ensureVisible(rail);
    await tester.tap(rail);
  } else {
    await tester.tap(find
        .descendant(
            of: find.byType(PhoneBottomBar),
            matching: find.byWidgetPredicate((w) =>
                w is Icon && (w.icon == s.icon || w.icon == s.iconOutlined)))
        .first);
  }
  await settle(tester);
}

Future<void> _resize(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size * 2;
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await settle(tester);
}

void main() {
  setUpAll(loadFonts);
  setUp(resetNavigation);
  tearDown(tearDownHarness);

  Future<Playlist> pump(WidgetTester tester, Size size,
      {Locale locale = const Locale('es')}) async {
    await setUpHarness(tv: false);
    CatalogFocusMemory.reset();
    await tester.runAsync(() => _seed(harnessDb));
    await pumpAt(tester, XtreamCodeHomeScreen(playlist: catalogPlaylist), size,
        locale: locale);
    await settle(tester);
    return catalogPlaylist;
  }

  for (final size in const [
    Size(360, 800), Size(412, 915), Size(600, 960), Size(800, 1280), //
    Size(1280, 800), Size(915, 412), Size(841, 701),
  ]) {
    final name = '${size.width.toInt()}x${size.height.toInt()}';
    testWidgets('$name: las cinco secciones reales, sin desbordes',
        (tester) async {
      await pump(tester, size);
      for (final s in AppSection.values) {
        if (s == AppSection.settings) continue;
        await _open(tester, s);
        expect(shell(tester).current, s);
        expect(tester.takeException(), isNull, reason: '$name ${s.name}');
        await shot(tester, 'movil_${name}_${s.name}.png');
      }
      await _open(tester, AppSection.movies);
      expect(find.byType(CatalogPanel),
          size.width >= 840 ? findsOneWidget : findsNothing,
          reason: 'dos paneles desde 840 de ventana');
    });
  }

  testWidgets('texto al 130 % en alemán y árabe a 360 y 600', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    for (final (locale, size) in const [
      ('de', Size(360, 800)), ('ar', Size(600, 960)), //
    ]) {
      await pump(tester, size, locale: Locale(locale));
      for (final s in AppSection.values) {
        if (s == AppSection.settings) continue;
        await _open(tester, s);
        expect(tester.takeException(), isNull, reason: '$locale ${s.name}');
      }
      await shot(tester, 'movil_${locale}_130.png');
      await tester.pumpWidget(const SizedBox());
      await tearDownHarness();
    }
    await setUpHarness(tv: false);
  });

  testWidgets('volver a tocar Películas y TV en vivo abre sus categorías',
      (tester) async {
    await pump(tester, const Size(412, 915));
    await _open(tester, AppSection.movies);
    await _open(tester, AppSection.movies);
    await _open(tester, AppSection.movies);
    expect(find.byKey(const ValueKey('f:categorias:buscar')), findsOneWidget);
    await androidBack(tester);
    await settle(tester);
    expect(find.byKey(const ValueKey('f:categorias:buscar')), findsNothing);
    expect(shell(tester).current, AppSection.movies,
        reason: 'ATRÁS cierra la hoja y nada más');

    await _open(tester, AppSection.live);
    await _open(tester, AppSection.live);
    await _open(tester, AppSection.live);
    expect(find.byType(DraggableScrollableSheet), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Deportes'), findsOneWidget);
  });

  testWidgets('girar y plegar: el catálogo sigue en el mismo título',
      (tester) async {
    await pump(tester, const Size(412, 915));
    await _open(tester, AppSection.movies);
    CatalogController c() =>
        tester.widget<CatalogGrid>(find.byType(CatalogGrid)).controller;
    await tester.drag(find.byType(CatalogGrid), const Offset(0, -3000));
    await settle(tester);
    final before = c();
    final at = before.selected.value;
    expect(at, greaterThan(20));
    for (final size in const [
      Size(915, 412), Size(841, 701), Size(412, 915), //
    ]) {
      await _resize(tester, size);
      expect(c(), same(before), reason: 'no se vuelve a cargar');
      expect((c().selected.value - at).abs(), lessThan(12), reason: '$size');
      expect(tester.takeException(), isNull, reason: '$size');
    }
  });

  testWidgets('girar y plegar: la lista de canales no vuelve arriba',
      (tester) async {
    await pump(tester, const Size(412, 915));
    await _open(tester, AppSection.live);
    final channels =
        find.byWidgetPredicate((w) => w is RemoteList && w.itemCount == 400);
    double first() =>
        tester
            .state<ScrollableState>(find
                .descendant(of: channels, matching: find.byType(Scrollable))
                .first)
            .position
            .pixels /
        tester.widget<RemoteList>(channels).itemExtent;

    await tester.drag(
        channels, const Offset(0, -3200));
    await settle(tester);
    final at = first();
    expect(at, greaterThan(20));
    for (final size in const [
      Size(915, 412), Size(800, 1280), Size(412, 915), //
    ]) {
      await _resize(tester, size);
      expect(first(), closeTo(at, 2), reason: '$size');
      expect(tester.takeException(), isNull, reason: '$size');
    }
  });

  /// ATRÁS con todo lo que manda Android: la tecla y, si nadie la quiso, la ruta.
  Future<void> backKey(WidgetTester tester) async {
    Future<bool> send(Future<bool> Function(LogicalKeyboardKey,
                {String? platform, PhysicalKeyboardKey? physicalKey})
            f) =>
        f(LogicalKeyboardKey.goBack,
            platform: 'android', physicalKey: PhysicalKeyboardKey.escape);
    final down = await send(tester.sendKeyDownEvent);
    final up = await send(tester.sendKeyUpEvent);
    if (!down && !up) await tester.binding.handlePopRoute();
    await settle(tester);
  }

  for (final size in const [Size(800, 1280), Size(1280, 800)]) {
    for (final from in [AppSection.settings, AppSection.movies]) {
      testWidgets('tableta $size: tras pasar por ${from.name}, ATRÁS sale',
          (tester) async {
        RemoteKeyInterceptor.instance.install();
        addTearDown(RemoteKeyInterceptor.instance.uninstall);
        await pump(tester, size);
        final exits = recordExits(tester);
        await _open(tester, from);
        // El teclado se abría solo al entrar en Ajustes: el primer campo tomaba
        // el foco y el primer ATRÁS se gastaba en cerrarlo.
        expect(tester.testTextInput.isVisible, isFalse);
        await backKey(tester);
        expect(shell(tester).current, AppSection.home);
        expect(exits, isEmpty);
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 500)));
        await backKey(tester);
        expect(exits, hasLength(1));
      });
    }
  }

  testWidgets('tableta: volver a Ajustes tras buscar no reabre el teclado',
      (tester) async {
    await pump(tester, const Size(800, 1280));
    await _open(tester, AppSection.settings);
    await tester.showKeyboard(find.byKey(const ValueKey('f:ajustes:buscar')));
    await settle(tester);
    expect(tester.testTextInput.isVisible, isTrue);
    await _open(tester, AppSection.movies);
    expect(tester.testTextInput.isVisible, isFalse);
    await _open(tester, AppSection.settings);
    expect(tester.testTextInput.isVisible, isFalse);
  });
}
