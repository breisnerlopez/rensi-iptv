import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/input/input.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/category_view_model.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/catalog/catalog_card.dart';
import 'package:rensi_iptv/screens/catalog/catalog_controller.dart';
import 'package:rensi_iptv/screens/catalog/catalog_grid.dart';
import 'package:rensi_iptv/screens/catalog/catalog_letters.dart';
import 'package:rensi_iptv/screens/catalog/catalog_panel.dart';
import 'package:rensi_iptv/screens/catalog/catalog_screen.dart';
import 'package:rensi_iptv/screens/category_detail_screen.dart';
import 'package:rensi_iptv/screens/movies/movie_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';

import '../../helpers/catalog_seed.dart';
import '../../integration/harness.dart';

/// Un raíl de mentira a la izquierda, con el ancho del armazón.
Widget _host(Widget child, FocusNode rail) => Scaffold(
      body: Row(children: [
        SizedBox(
          width: RensiPanelWidth.rail,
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
      expect(row.first.left, greaterThanOrEqualTo(RensiPanelWidth.rail));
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
      await shot(t, 'catalogo-tv-mantenida.png');
      await t.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      await settle(t);
      expect(find.byType(CatalogLetterBubble), findsNothing);
      final i = controller(t).selected.value;
      expect(i, greaterThan(25 * 7));
      expect(_key(), 'f:catalogo:$i');
    });

    /// Mantiene ABAJO [repeats] repeticiones y NO la suelta.
    Future<void> hold(WidgetTester t, int repeats) async {
      await t.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
      for (var i = 0; i < repeats; i++) {
        await t.pump(const Duration(milliseconds: 100));
        await t.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      }
      await t.pump();
    }

    testWidgets('OK sin soltar ABAJO abre el título que se ve', (t) async {
      await open(t);
      await hold(t, 10);
      final c = controller(t);
      expect(c.held.value, isTrue);
      final id = c.entryAt(c.selected.value)!.id;
      await ok(t);
      expect(t.widget<MovieScreen>(find.byType(MovieScreen)).contentItem.id, id);
      await t.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      expect(c.held.value, isFalse);
      Navigator.of(t.element(find.byType(MovieScreen))).pop();
      await settle(t);
      expect(_key(), 'f:catalogo:${c.selected.value}');
      expect(c.entryAt(c.selected.value)!.id, id);
    });

    testWidgets('MENU sin soltar ABAJO: el menú del título que se ve',
        (t) async {
      await open(t);
      await hold(t, 10);
      final c = controller(t);
      final i = c.selected.value;
      final title = c.entryAt(i)!.title;
      await dpad(t, LogicalKeyboardKey.contextMenu);
      expect(_key(), 'f:menu:0');
      await ok(t);
      RensiToast.hide();
      await t.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      await settle(t);
      expect(c.entryAt(i)!.title, title);
      expect(c.entryAt(i)!.favorite, isTrue);
      expect(_key(), 'f:catalogo:$i');
    });

    testWidgets('la rejilla se va con la tecla mantenida: nada queda a medias',
        (t) async {
      await open(t);
      final c = controller(t);
      final locked = c.categories.first.id;
      await UserPreferences.setLockedCategories([locked]);
      await t.runAsync(() => ParentalService.instance.setPin('1234'));
      ParentalService.instance.relock();
      await c.reload();
      await settle(t);
      await hold(t, 5);
      expect(c.held.value, isTrue);
      await c.setScope(CatalogScope.category(locked));
      await settle(t);
      expect(find.byType(CatalogGrid), findsNothing);
      expect(c.held.value, isFalse);
      expect(t.takeException(), isNull);
      await t.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      await c.setScope(const CatalogScope(CatalogScopeType.all));
      await settle(t);
      t.state<CatalogGridState>(find.byType(CatalogGrid)).focusSelected();
      await settle(t);
      await right(t);
      expect(c.settled.value, c.selected.value);
    });

    testWidgets('si se pierde el «soltar» tras una sola repetición, se cierra '
        'solo', (t) async {
      await open(t);
      await hold(t, 1);
      final c = controller(t);
      expect(c.held.value, isTrue);
      await t.pump(const Duration(milliseconds: 800));
      await settle(t);
      expect(c.held.value, isFalse);
      expect(find.byType(CatalogLetterBubble), findsNothing);
      expect(_key(), 'f:catalogo:${c.selected.value}');
      await t.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    });

    testWidgets('mantener ABAJO con el interceptor de teclas de la app',
        (t) async {
      RemoteKeyInterceptor.instance.install();
      addTearDown(RemoteKeyInterceptor.instance.uninstall);
      await open(t);
      await hold(t, 20);
      final c = controller(t);
      expect(c.held.value, isTrue);
      expect(c.selected.value, greaterThan(20 * 7));
      await t.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      await settle(t);
      expect(c.held.value, isFalse);
      expect(_key(), 'f:catalogo:${c.selected.value}');
      // Y ATRÁS desde la tira, con su tecla y su ATRÁS de ruta.
      final from = c.selected.value;
      await right(t, times: 7 - from % 7);
      expect(find.byType(CatalogLetterStrip), findsOneWidget);
      final origin = c.selected.value;
      await down(t, times: 2);
      await t.sendKeyDownEvent(LogicalKeyboardKey.goBack,
          physicalKey: PhysicalKeyboardKey.escape);
      await t.sendKeyUpEvent(LogicalKeyboardKey.goBack,
          physicalKey: PhysicalKeyboardKey.escape);
      await t.binding.handlePopRoute();
      await settle(t);
      expect(find.byType(CatalogLetterStrip), findsNothing);
      expect(_key(), 'f:catalogo:$origin');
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
      await right(t, times: 6);
      final art = find.descendant(
          of: find.byKey(const ValueKey('f:catalogo:6')),
          matching: find.byType(RensiArtwork));
      final wide = t.getRect(art);
      await right(t);
      expect(find.byType(CatalogLetterStrip), findsOneWidget);
      // La última columna se aparta de la tira y luego vuelve a su sitio.
      expect(t.getRect(art).right,
          lessThan(t.getRect(find.byType(CatalogLetterStrip)).left));
      await down(t, times: 3);
      final c = controller(t);
      expect(c.selected.value, greaterThan(6));
      await shot(t, 'catalogo-tv-tira.png');
      await back(t);
      expect(find.byType(CatalogLetterStrip), findsNothing);
      expect(_key(), 'f:catalogo:6');
      expect(t.getRect(art), wide);
      await right(t);
      await down(t, times: 2);
      await ok(t);
      final i = c.selected.value;
      expect(_key(), 'f:catalogo:$i');
      expect(c.letters.any((l) => l.count > 0 && l.offset == i), isTrue);
    });

    testWidgets('A–Z: legible, solo el alfabeto de la app, y el ATRÁS del mando '
        'vuelve al póster', (t) async {
      await t.runAsync(() => harnessDb.insertVodStreams([
            for (final (i, name) in const [
              'Мастер', 'أفلام', 'हिन्दी', 'தமிழ்', 'かぐや', '中国', //
            ].indexed)
              VodStream(
                  streamId: 'x$i',
                  name: name,
                  streamIcon: '',
                  categoryId: 'v1',
                  rating: '',
                  rating5based: 0,
                  containerExtension: 'mkv',
                  playlistId: catalogPlaylist.id,
                  createdAt: DateTime(2026)),
          ]));
      await open(t);
      final c = controller(t);
      expect(c.letters.map((l) => l.label).join(),
          '#ABCDEFGHIJKLMNÑOPQRSTUVWXYZ');
      await right(t, times: 7);
      final strip = find.byType(CatalogLetterStrip);
      for (final l in t.widgetList<Text>(find.descendant(
          of: find.descendant(of: strip, matching: find.byType(Column)),
          matching: find.byType(Text)))) {
        expect(l.style!.fontSize, greaterThanOrEqualTo(14));
      }
      // Nada se ha encogido para caber.
      final m = find.descendant(
          of: find.descendant(of: strip, matching: find.byType(Column)),
          matching: find.text('M'));
      expect(t.getRect(m).height, greaterThanOrEqualTo(14));
      await down(t, times: 12);
      expect(c.selected.value, greaterThan(200));
      // Android: primero la tecla, que nadie consume, y luego el ATRÁS de ruta.
      await t.sendKeyDownEvent(LogicalKeyboardKey.goBack,
          physicalKey: PhysicalKeyboardKey.escape);
      expect(strip, findsOneWidget);
      await t.sendKeyUpEvent(LogicalKeyboardKey.goBack,
          physicalKey: PhysicalKeyboardKey.escape);
      await t.binding.handlePopRoute();
      await settle(t);
      expect(strip, findsNothing);
      expect(_key(), 'f:catalogo:6');
      expect(c.selected.value, 6);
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

    testWidgets('los filtros no sobreviven a cerrar, y vacío dice cuáles son',
        (t) async {
      await open(t);
      final c = controller(t);
      await c.setFilter(const CatalogFilter(
          genre: 'no hay', state: CatalogWatchState.watched));
      await settle(t);
      expect(c.total, 0);
      expect(find.textContaining('no hay · Vist'), findsOneWidget);
      expect(find.text('Quitar filtros'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
      await open(t);
      expect(controller(t).filter.isActive, isFalse);
      expect(controller(t).total, greaterThan(0));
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
      expect(controller(t).total, all - locked.count!);
      await left(t);
      await down(t, times: 2);
      expect(_key(), 'f:categorias:c:${locked.id}');
      expect(find.byType(CatalogGrid), findsNothing);
      // OK pide el PIN: con el correcto, se entra en la categoría.
      await ok(t);
      // El diálogo del PIN es de «navegacion»: con campo de texto o con las
      // teclas numéricas del mando.
      final field = find.byType(TextField);
      final typed = field.evaluate().isNotEmpty;
      if (typed) {
        await t.enterText(field, '1234');
      } else {
        for (final d in const [
          LogicalKeyboardKey.digit1,
          LogicalKeyboardKey.digit2,
          LogicalKeyboardKey.digit3,
          LogicalKeyboardKey.digit4,
        ]) {
          await t.sendKeyEvent(d);
          await t.pump();
        }
      }
      await t.runAsync(() async {
        typed
            ? await t.testTextInput.receiveAction(TextInputAction.done)
            : await t.tap(find.byIcon(Icons.check).last);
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

  group('segunda vuelta', () {
    final other = Playlist(
        id: 'otra',
        name: 'Otra lista',
        type: PlaylistType.xtream,
        url: 'http://otra.test',
        username: 'u2',
        password: 'p2',
        createdAt: DateTime(2026));

    Future<void> seedTwo() async {
      await seed();
      await PlaylistService.savePlaylist(catalogPlaylist);
      await PlaylistService.savePlaylist(other);
      await harnessDb.insertVodStreams([
        VodStream(
            streamId: 'z1',
            name: '000 Solo en la otra',
            streamIcon: '',
            categoryId: 'q',
            rating: '8',
            rating5based: 0,
            containerExtension: 'mkv',
            playlistId: other.id,
            createdAt: DateTime(2026)),
      ]);
    }

    testWidgets('«Todas las fuentes»: se elige en el panel, se recuerda, y la '
        'ficha usa la lista del título', (t) async {
      await t.runAsync(seedTwo);
      await open(t);
      expect(controller(t).total, 700);
      await left(t);
      await up(t, times: 9);
      expect(_key(), 'f:categorias:fuente');
      await ok(t);
      await shot(t, 'catalogo-tv-fuentes.png');
      await up(t, times: 3);
      await ok(t);
      final c = controller(t);
      expect(c.isUnified, isTrue);
      expect(c.total, 701);
      expect(_key(), 'f:categorias:fuente');
      await right(t);
      expect(_key(), 'f:catalogo:0');
      expect(c.entryAt(0)!.playlist.id, 'otra');

      await dpad(t, LogicalKeyboardKey.contextMenu);
      await ok(t);
      RensiToast.hide();
      final fav =
          await harnessDb.customSelect('SELECT playlist_id p FROM favorites').get();
      expect(fav.single.read<String>('p'), 'otra');
      expect(AppState.currentPlaylist!.id, catalogPlaylist.id);

      await ok(t);
      expect(find.byType(MovieScreen), findsOneWidget);
      expect(AppState.currentPlaylist!.id, 'otra');
      Navigator.of(t.element(find.byType(MovieScreen))).pop();
      await settle(t);
      expect(AppState.currentPlaylist!.id, catalogPlaylist.id);
      expect(_key(), 'f:catalogo:0');

      final saved = CatalogSettings.decode(
          await UserPreferences.getCatalogView(series: false));
      expect(saved.source, CatalogSettings.allSources);
    });

    testWidgets('mezcladas: la etiqueta de versión se ve, y vaciar el historial '
        'avisa de que es en todas las listas', (t) async {
      await t.runAsync(() async {
        await seedTwo();
        await harnessDb.insertVodStreams([
          for (final (id, name) in [('v1', '000 A 4K HDR'), ('v2', '000 A VOSE')])
            VodStream(
                streamId: id,
                name: name,
                streamIcon: '',
                categoryId: 'q',
                rating: '',
                rating5based: 0,
                containerExtension: 'mkv',
                playlistId: other.id,
                createdAt: DateTime(2026)),
        ]);
      });
      await open(t);
      final c = controller(t);
      await c.setSource(CatalogSettings.allSources);
      await settle(t);
      expect(c.total, 703);
      expect(find.text('4K HDR'), findsOneWidget);
      expect(find.text('VOSE'), findsOneWidget);
      await dpad(t, LogicalKeyboardKey.contextMenu);
      await down(t, times: 2);
      await ok(t);
      RensiToast.hide();
      await c.setScope(const CatalogScope(CatalogScopeType.history));
      await settle(t);
      await t.tap(find.byKey(const ValueKey('f:catalogo:vaciar')));
      await settle(t);
      expect(find.textContaining('TODAS tus listas'), findsOneWidget);
      await ok(t);
    });

    testWidgets('una lista borrada vuelve a la activa', (t) async {
      await t.runAsync(seedTwo);
      await UserPreferences.setCatalogView(
          const CatalogSettings(
                  scope: CatalogScope(CatalogScopeType.all), source: 'no-existe')
              .encode(),
          series: false);
      await open(t);
      expect(controller(t).source, isNull);
      expect(controller(t).total, 700);
    });

    testWidgets('vista con ficha: una fila, y el botón conserva el foco',
        (t) async {
      await t.runAsync(seed);
      await open(t);
      await up(t);
      await right(t, times: 3);
      expect(_key(), 'f:catalogo:vista');
      await ok(t);
      expect(_key(), 'f:catalogo:vista');
      expect(find.byType(CatalogCard), findsOneWidget);
      expect(t.takeException(), isNull);
      await down(t);
      expect(_key(), 'f:catalogo:0');
      expect(t.getTopLeft(find.byKey(const ValueKey('f:catalogo:0'))).dy, 255);
      await down(t, times: 3);
      expect(_key(), 'f:catalogo:21');
      expect(t.getTopLeft(find.byKey(const ValueKey('f:catalogo:21'))).dy,
          closeTo(255, 1));
      final title = controller(t).entryAt(21)!.title;
      expect(
          find.descendant(
              of: find.byType(CatalogCard), matching: find.text(title)),
          findsWidgets);
      await shot(t, 'catalogo-tv-ficha.png');
      expect(
          CatalogSettings.decode(
                  await UserPreferences.getCatalogView(series: false))
              .withCard,
          isTrue);
    });

    testWidgets('vaciar historial pregunta, con Cancelar enfocado', (t) async {
      await t.runAsync(seed);
      await open(t);
      final c = controller(t);
      await dpad(t, LogicalKeyboardKey.contextMenu);
      await down(t, times: 2);
      await ok(t);
      RensiToast.hide();
      await c.setScope(const CatalogScope(CatalogScopeType.history));
      await settle(t);
      expect(c.total, 1);
      // Una persona llega por la barra: Buscar · A–Z… no aplican aquí.
      await up(t);
      await right(t, times: 3);
      expect(_key(), 'f:catalogo:vaciar');
      await ok(t);
      expect(_key(), 'f:dialogo:0');
      await ok(t);
      expect(c.total, 1, reason: 'Cancelar no borra');
      await ok(t);
      await right(t);
      await ok(t);
      RensiToast.hide();
      await settle(t);
      expect(c.personalCounts[CatalogScopeType.history], 0);
      expect(find.text('Aún no has visto nada'), findsOneWidget);
    });

    testWidgets('teclado numérico: 6 = M, 66 = N', (t) async {
      await t.runAsync(seed);
      await open(t);
      final c = controller(t);
      int start(String l) => c.letters.firstWhere((x) => x.label == l).offset;
      await t.sendKeyEvent(LogicalKeyboardKey.digit6);
      await t.pump(const Duration(milliseconds: 100));
      expect(c.selected.value, start('M'));
      await t.sendKeyEvent(LogicalKeyboardKey.digit6);
      await settle(t);
      expect(c.selected.value, start('N'));
      expect(_key(), 'f:catalogo:${start('N')}');
    });

    testWidgets('CH▼ y CH▲ avanzan una pantalla', (t) async {
      await t.runAsync(seed);
      await open(t);
      await dpad(t, LogicalKeyboardKey.channelDown);
      expect(_key(), 'f:catalogo:14');
      await dpad(t, LogicalKeyboardKey.channelUp);
      expect(_key(), 'f:catalogo:0');
    });

    testWidgets('OK dos veces en Filtrar abre un solo panel', (t) async {
      await t.runAsync(seed);
      await open(t);
      await up(t);
      await right(t);
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await settle(t);
      expect(find.byKey(const ValueKey('f:filtro:estado')), findsOneWidget);
    });

    testWidgets('serie empezada: «N por ver»', (t) async {
      await t.runAsync(seed);
      final s = CatalogRepository(playlist: catalogPlaylist, series: true);
      const q = CatalogQuery(scope: CatalogScope(CatalogScopeType.all));
      final id = (await s.page(q, offset: 0, limit: 1)).single.id;
      for (var i = 0; i < 4; i++) {
        await harnessDb.customStatement(
            'INSERT INTO episodes (series_id, episode_id, episode_num, title, '
            'season, playlist_id) VALUES (?, ?, ?, ?, 1, ?)',
            [id, 'e$i', i, 'Ep $i', catalogPlaylist.id]);
      }
      await harnessDb.customStatement(
          'INSERT INTO watch_histories (playlist_id, content_type, stream_id, '
          'series_id, watch_duration, total_duration, last_watched, title) '
          "VALUES (?, 2, 'e0', ?, 100, 100, 1, 'x')",
          [catalogPlaylist.id, id]);
      await UserPreferences.setCatalogView(
          const CatalogSettings(scope: CatalogScope(CatalogScopeType.all))
              .encode(),
          series: true);
      await open(t, kind: CatalogKind.series);
      expect(find.text('3 POR VER'), findsOneWidget);
    });

    testWidgets('«Ver todo» de una lista M3U abre también el catálogo',
        (t) async {
      final m3u = Playlist(
          id: 'm3u',
          name: 'M3U',
          type: PlaylistType.m3u,
          createdAt: DateTime(2026));
      final group = Category(
          categoryId: 'g1',
          categoryName: 'Grupo 1',
          parentId: 0,
          playlistId: 'm3u',
          type: CategoryType.vod);
      await t.runAsync(() async {
        await seed(movies: 0);
        AppState.currentPlaylist = m3u;
        await harnessDb.insertCategories([group]);
        await harnessDb.insertM3uItems([
          for (var i = 0; i < 20; i++)
            M3uItem(
                id: 'i$i',
                playlistId: 'm3u',
                url: 'http://m.test/$i',
                contentType: ContentType.vod,
                name: 'Título $i',
                groupTitle: 'Grupo 1',
                categoryId: 'g1'),
        ]);
      });
      t.view.physicalSize = const Size(1920, 1080);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await pumpScreen(
          t,
          CategoryDetailScreen(
              category:
                  CategoryViewModel(category: group, contentItems: const [])),
          size: null);
      expect(controller(t).total, 20);
      expect(controller(t).scope.categoryId, 'g1');
      expect(_key(), 'f:catalogo:0');
    });
  });

  group('tableta', () {
    setUp(() => seed(tv: false));

    Future<void> openTablet(WidgetTester t, Size size) async {
      t.view.physicalSize = size * 2;
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await pumpScreen(
          t, const Scaffold(body: CatalogScreen(kind: CatalogKind.movies)),
          size: null);
      expect(t.takeException(), isNull);
    }

    int columns(WidgetTester t) {
      final top = t.getTopLeft(find.byKey(const ValueKey('f:catalogo:0'))).dy;
      return find
          .byType(RensiPosterCard)
          .evaluate()
          .where((e) =>
              (t.getTopLeft(find.byWidget(e.widget)).dy - top).abs() < 1)
          .length;
    }

    testWidgets('vertical: 5 columnas y chips', (t) async {
      await openTablet(t, const Size(800, 1280));
      expect(columns(t), 5);
      expect(find.byType(CatalogPanel), findsNothing);
    });

    testWidgets('apaisada: panel fijo, y tocar cambia de categoría', (t) async {
      await openTablet(t, const Size(1280, 800));
      expect(columns(t), 7);
      await shot(t, 'catalogo-tableta.png');
      await t.tap(find.byKey(const ValueKey('f:categorias:c:v1')));
      await settle(t);
      expect(controller(t).scope, const CatalogScope.category('v1'));
    });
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
