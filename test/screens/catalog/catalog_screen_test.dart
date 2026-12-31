import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/category_view_model.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/catalog/catalog_controller.dart';
import 'package:rensi_iptv/screens/catalog/catalog_grid.dart';
import 'package:rensi_iptv/screens/catalog/catalog_letters.dart';
import 'package:rensi_iptv/screens/catalog/catalog_screen.dart';
import 'package:rensi_iptv/screens/category_detail_screen.dart';
import 'package:rensi_iptv/screens/movies/movie_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/parental_service.dart';

import '../../helpers/catalog_seed.dart';
import '../../integration/harness.dart';

/// Un raíl de mentira a la izquierda, como lo monta el armazón (64 dp).
Widget _host(Widget child, FocusNode rail) => Scaffold(
      body: Row(children: [
        SizedBox(
          width: 64,
          child: Center(
            child: TextButton(
                focusNode: rail, onPressed: () {}, child: const Text('R')),
          ),
        ),
        // Como el armazón: la IZQUIERDA que la sección no consume va al raíl.
        Expanded(
          child: Focus(
            canRequestFocus: false,
            onKeyEvent: (_, e) {
              if (e is! KeyDownEvent ||
                  e.logicalKey != LogicalKeyboardKey.arrowLeft) {
                return KeyEventResult.ignored;
              }
              rail.requestFocus();
              return KeyEventResult.handled;
            },
            child: FocusScope(child: child),
          ),
        ),
      ]),
    );

String? _key() {
  String? found;
  FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
    final k = e.widget.key;
    if (k is ValueKey<String> && k.value.startsWith('f:')) {
      found = k.value;
      return false;
    }
    return true;
  });
  return found;
}

void main() {
  late FocusNode rail;

  Future<void> open(WidgetTester t,
      {CatalogKind kind = CatalogKind.movies,
      Size size = const Size(960, 540),
      Locale locale = const Locale('es')}) async {
    t.view.physicalSize = size * 2;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await pumpScreen(t, _host(CatalogScreen(kind: kind), rail),
        size: null, locale: locale);
  }

  Future<void> openPhone(WidgetTester t) async {
    t.view.physicalSize = const Size(390, 844) * 2;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await pumpScreen(
        t, const Scaffold(body: CatalogScreen(kind: CatalogKind.movies)),
        size: null);
  }

  CatalogController controller(WidgetTester t) =>
      t.widget<CatalogGrid>(find.byType(CatalogGrid)).controller;

  Future<void> seed({int movies = 700, bool tv = true}) async {
    await setUpHarness(tv: tv);
    CatalogFocusMemory.reset();
    await loadFonts();
    rail = FocusNode();
    AppState.currentPlaylist = catalogPlaylist;
    if (movies > 0) {
      await seedCatalogCategories(harnessDb, movies: 4, series: 3);
      await harnessDb.insertVodStreams(syntheticMovies(movies, categories: 4));
      await harnessDb.insertSeriesStreams(syntheticSeries(60, categories: 3));
    }
    await UserPreferences.setCatalogView(
        const CatalogSettings(scope: CatalogScope(CatalogScopeType.all))
            .encode(),
        series: false);
  }

  tearDown(() async {
    ParentalService.instance.relock();
    rail.dispose();
    await tearDownHarness();
  });

  group('TV 960×540', () {
    setUp(seed);

    testWidgets('siete columnas exactas y foco en el primer póster', (t) async {
      await open(t);
      final top = t.getTopLeft(find.byKey(const ValueKey('f:catalogo:0'))).dy;
      final row = [
        for (final e in find.byType(RensiPosterCard).evaluate())
          if ((t.getTopLeft(find.byWidget(e.widget)).dy - top).abs() < 1)
            t.getRect(find.byWidget(e.widget)),
      ];
      expect(row, hasLength(7));
      expect(row.first.left, greaterThanOrEqualTo(64));
      expect(row.last.right, lessThanOrEqualTo(960 - 32 + 5.01));
      expect(_key(), 'f:catalogo:0');
      expect(t.takeException(), isNull);
      await shot(t, 'catalogo-tv.png');
    });

    testWidgets('la cruceta recorre, baja y no salta de fila', (t) async {
      await open(t);
      await right(t, times: 2);
      expect(_key(), 'f:catalogo:2');
      await down(t, times: 5);
      expect(_key(), 'f:catalogo:37');
      await up(t);
      expect(_key(), 'f:catalogo:30');
      await right(t, times: 4);
      expect(_key(), 'f:catalogo:34');
      // La fila enfocada es siempre la primera visible.
      final y = t.getTopLeft(find.byKey(const ValueKey('f:catalogo:34'))).dy;
      expect(y, closeTo(95, 6));
    });

    testWidgets('mantener ABAJO avanza rápido y el foco no se pierde',
        (t) async {
      await open(t);
      await t.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
      for (var i = 0; i < 25; i++) {
        await t.pump(const Duration(milliseconds: 100));
        await t.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      }
      expect(find.byType(CatalogLetterBubble), findsOneWidget);
      await t.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      await settle(t);
      expect(find.byType(CatalogLetterBubble), findsNothing);
      final i = controller(t).selected.value;
      expect(i, greaterThan(25 * 7));
      expect(_key(), 'f:catalogo:$i');
    });

    testWidgets('IZQ abre categorías; IZQ de nuevo cede el foco al raíl',
        (t) async {
      await open(t);
      await left(t);
      expect(_key(), 'f:categorias:all');
      await shot(t, 'catalogo-tv-panel.png');
      await left(t);
      expect(rail.hasFocus, isTrue);
    });

    testWidgets('cambiar de categoría previsualiza y DER entra', (t) async {
      await open(t);
      final all = controller(t).total;
      await left(t);
      await down(t, times: 2);
      expect(_key(), startsWith('f:categorias:c:'));
      expect(controller(t).total, lessThan(all));
      expect(controller(t).scope.type, CatalogScopeType.category);
      await right(t);
      expect(_key(), 'f:catalogo:0');
    });

    testWidgets('A–Z: la tira salta y ATRÁS vuelve al origen', (t) async {
      await open(t);
      await right(t, times: 7);
      expect(find.byType(CatalogLetterStrip), findsOneWidget);
      await down(t, times: 3);
      final c = controller(t);
      expect(c.selected.value, greaterThan(6));
      await shot(t, 'catalogo-tv-tira.png');
      await back(t);
      expect(find.byType(CatalogLetterStrip), findsNothing);
      expect(_key(), 'f:catalogo:6');
      await right(t);
      await down(t, times: 2);
      await ok(t);
      final i = c.selected.value;
      expect(_key(), 'f:catalogo:$i');
      expect(c.letters.any((l) => l.count > 0 && l.offset == i), isTrue);
    });

    testWidgets('OK largo → Ir a letra → letra', (t) async {
      await open(t);
      await dpad(t, LogicalKeyboardKey.contextMenu);
      expect(_key(), 'f:menu:0');
      await shot(t, 'catalogo-tv-menu.png');
      await down(t);
      await ok(t);
      expect(_key(), startsWith('f:letra:'));
      await shot(t, 'catalogo-tv-letras.png');
      await right(t, times: 2);
      final letter = _key()!.split(':').last;
      await ok(t);
      final c = controller(t);
      final mark = c.letters.firstWhere((l) => l.label == letter);
      expect(c.selected.value, mark.offset);
      expect(_key(), 'f:catalogo:${mark.offset}');
    });

    testWidgets('OK mantenido abre el menú y no elige solo', (t) async {
      await open(t);
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump(const Duration(milliseconds: 700));
      await t.sendKeyRepeatEvent(LogicalKeyboardKey.select);
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await settle(t);
      expect(_key(), 'f:menu:0');
      await ok(t);
      final e = controller(t).entryAt(0)!;
      expect(e.favorite, isTrue);
      expect(controller(t).personalCounts[CatalogScopeType.myList], 1);
      expect(_key(), 'f:catalogo:0');
      RensiToast.hide();
    });

    testWidgets('marcar visto se ve en la rejilla y filtra', (t) async {
      await open(t);
      final c = controller(t);
      final n = c.total;
      await dpad(t, LogicalKeyboardKey.contextMenu);
      await down(t, times: 2);
      await ok(t);
      expect(c.entryAt(0)!.watched, isTrue);
      RensiToast.hide();
      await c.setFilter(const CatalogFilter(state: CatalogWatchState.unwatched));
      await settle(t);
      expect(c.total, n - 1);
      expect(_key(), 'f:catalogo:0');
    });

    testWidgets('ordenar cambia la rejilla y se recuerda', (t) async {
      await open(t);
      await up(t);
      expect(_key(), 'f:catalogo:ordenar');
      await ok(t);
      await down(t, times: 2);
      await ok(t);
      final c = controller(t);
      expect(c.sort, CatalogSort.year);
      final years = [for (var i = 0; i < 20; i++) c.entryAt(i)!.year ?? 0];
      expect(years, [...years]..sort((a, b) => b.compareTo(a)));
      final saved = CatalogSettings.decode(
          await UserPreferences.getCatalogView(series: false));
      expect(saved.sort, CatalogSort.year);
      await down(t);
      expect(_key(), 'f:catalogo:0');
    });

    testWidgets('filtrar desde el panel', (t) async {
      await open(t);
      final n = controller(t).total;
      await up(t);
      await right(t);
      await ok(t);
      expect(_key(), startsWith('f:filtro:'));
      await shot(t, 'catalogo-tv-filtros.png');
      await ok(t);
      await down(t);
      await ok(t);
      final c = controller(t);
      expect(c.filter.isActive, isTrue);
      expect(c.total, lessThan(n));
    });

    testWidgets('la ficha se abre y al volver sigue el mismo póster',
        (t) async {
      await open(t);
      await down(t, times: 12);
      await right(t, times: 3);
      expect(_key(), 'f:catalogo:87');
      await ok(t);
      expect(find.byType(MovieScreen), findsOneWidget);
      Navigator.of(t.element(find.byType(MovieScreen))).pop();
      await settle(t);
      expect(_key(), 'f:catalogo:87');
    });

    testWidgets('la posición sobrevive a cerrar la sección', (t) async {
      await open(t);
      await down(t, times: 20);
      await right(t, times: 2);
      final id = controller(t).entryAt(142)!.id;
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
      await open(t);
      expect(_key(), 'f:catalogo:142');
      expect(controller(t).entryAt(142)!.id, id);
    });

    testWidgets('solo se guardan en memoria las páginas cercanas', (t) async {
      await open(t);
      final c = controller(t);
      for (final i in [0, 200, 400, 650]) {
        await c.jumpTo(i);
        await settle(t);
      }
      expect(c.loadedEntries,
          lessThanOrEqualTo(12 * CatalogController.pageSize));
      expect(find.byType(RensiPosterCard).evaluate().length, lessThan(50));
    });

    testWidgets('categoría protegida: candado, y no se ve en Todas',
        (t) async {
      await t.runAsync(() => ParentalService.instance.setPin('1234'));
      ParentalService.instance.relock();
      await open(t);
      final all = controller(t).total;
      final locked = controller(t).categories.first;
      await UserPreferences.setLockedCategories([locked.id]);
      await controller(t).reload();
      await settle(t);
      expect(controller(t).total, all - locked.count);
      await left(t);
      await down(t, times: 2);
      expect(_key(), 'f:categorias:c:${locked.id}');
      expect(find.byType(CatalogGrid), findsNothing);
      // OK pide el PIN: con el correcto, se entra en la categoría.
      await ok(t);
      await t.enterText(find.byType(TextField), '1234');
      await t.runAsync(() async {
        await t.testTextInput.receiveAction(TextInputAction.done);
        await Future<void>.delayed(const Duration(seconds: 3));
      });
      await settle(t);
      expect(controller(t).scope.categoryId, locked.id);
      expect(controller(t).total, locked.count);
      expect(_key(), startsWith('f:catalogo:'));
    });

    testWidgets('árabe: la cruceta se invierte sin desbordar', (t) async {
      await open(t, locale: const Locale('ar'));
      expect(t.takeException(), isNull);
      await left(t);
      expect(_key(), 'f:catalogo:1');
      await right(t, times: 2);
      expect(_key(), startsWith('f:categorias:'));
    });

    testWidgets('series usa su propio catálogo', (t) async {
      await UserPreferences.setCatalogView(
          const CatalogSettings(scope: CatalogScope(CatalogScopeType.all))
              .encode(),
          series: true);
      await open(t, kind: CatalogKind.series);
      expect(controller(t).total, 60);
    });
  });

  testWidgets('«Ver todo» de una categoría abre el catálogo en ella y ATRÁS '
      'cierra', (t) async {
    await t.runAsync(seed);
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await pumpScreen(
        t,
        Builder(
          builder: (context) => TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => CategoryDetailScreen(
                category: CategoryViewModel(
                  category: Category(
                      categoryId: 'v2',
                      categoryName: 'Películas 2',
                      parentId: 0,
                      playlistId: catalogPlaylist.id,
                      type: CategoryType.vod),
                  contentItems: const [],
                ),
              ),
            )),
            child: const Text('abrir'),
          ),
        ),
        size: null);
    await ok(t);
    expect(controller(t).scope, const CatalogScope.category('v2'));
    expect(_key(), 'f:catalogo:0');
    // No cambia lo que la sección recuerda.
    expect(
        CatalogSettings.decode(
                await UserPreferences.getCatalogView(series: false))
            .scope
            .type,
        CatalogScopeType.all);
    await t.binding.handlePopRoute();
    await settle(t);
    expect(find.text('abrir'), findsOneWidget);
  });

  testWidgets('ATRÁS en la rejilla abre las categorías', (t) async {
    await t.runAsync(seed);
    await open(t);
    await t.binding.handlePopRoute();
    await settle(t);
    expect(_key(), 'f:categorias:all');
  });

  group('estados', () {
    testWidgets('lista sin sincronizar', (t) async {
      await t.runAsync(() => seed(movies: 0));
      await open(t);
      expect(find.text('Tu lista aún se está sincronizando'), findsOneWidget);
      await seedCatalogCategories(harnessDb, movies: 4, series: 3);
      await harnessDb.insertVodStreams(syntheticMovies(30, categories: 4));
      await t.pump(const Duration(seconds: 5));
      await settle(t);
      expect(controller(t).total, 30);
      expect(_key(), 'f:catalogo:0');
    });

    testWidgets('Mi lista vacía ofrece ver todo', (t) async {
      await t.runAsync(seed);
      await open(t);
      await left(t);
      await up(t, times: 2);
      expect(_key(), 'f:categorias:myList');
      expect(find.text('Tu lista está vacía'), findsOneWidget);
      await right(t);
      await ok(t);
      expect(find.byType(CatalogGrid), findsOneWidget);
      expect(_key(), startsWith('f:catalogo:'));
    });

    testWidgets('error con reintento', (t) async {
      await t.runAsync(seed);
      await harnessDb.customStatement(
          'ALTER TABLE vod_streams RENAME TO vod_streams_x');
      await open(t);
      expect(find.text('No se pudo cargar el catálogo'), findsOneWidget);
      await harnessDb.customStatement(
          'ALTER TABLE vod_streams_x RENAME TO vod_streams');
      await ok(t);
      expect(controller(t).total, 700);
      expect(_key(), 'f:catalogo:0');
    });
  });

  group('teléfono 390×844', () {
    setUp(() => seed(tv: false));

    testWidgets('tres columnas, chips y ficha al tocar', (t) async {
      await openPhone(t);
      final top = t.getTopLeft(find.byKey(const ValueKey('f:catalogo:0'))).dy;
      expect(
          find.byType(RensiPosterCard).evaluate().where((e) =>
              (t.getTopLeft(find.byWidget(e.widget)).dy - top).abs() < 1),
          hasLength(3));
      expect(t.takeException(), isNull);
      await shot(t, 'catalogo-movil.png');
      await t.tap(find.byKey(const ValueKey('f:catalogo:1')));
      await settle(t);
      expect(find.byType(MovieScreen), findsOneWidget);
    });

    testWidgets('toque largo abre acciones y la tira salta', (t) async {
      await openPhone(t);
      await t.longPress(find.byKey(const ValueKey('f:catalogo:1')));
      await settle(t);
      expect(find.text('Añadir a Mi lista'), findsOneWidget);
      await t.tapAt(const Offset(200, 40));
      await settle(t);
      final strip = t.getRect(find.byType(CatalogLetterStrip));
      final g = await t.startGesture(strip.center,
          kind: PointerDeviceKind.touch);
      await t.pump();
      await g.moveBy(const Offset(0, 40));
      await t.pump();
      await g.up();
      await settle(t);
      expect(controller(t).selected.value, greaterThan(50));
    });

    testWidgets('todas las categorías, con buscador', (t) async {
      await openPhone(t);
      await t.tap(find.byKey(const ValueKey('f:catalogo:categorias')));
      await settle(t);
      await shot(t, 'catalogo-movil-categorias.png');
      final target = controller(t).categories.last;
      await t.enterText(find.byType(TextField), target.name);
      await settle(t);
      await t.tap(find.descendant(
          of: find.byType(RensiListRow), matching: find.text(target.name)));
      await settle(t);
      expect(controller(t).scope.categoryId, target.id);
      expect(controller(t).total, target.count);
    });
  });
}
