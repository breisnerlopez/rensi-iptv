import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/category_view_model.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/series.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/home/home_customize_screen.dart';
import 'package:rensi_iptv/navigation/home/home_rows.dart';
import 'package:rensi_iptv/navigation/home_shell.dart';
import 'package:rensi_iptv/redesign/home_redesign.dart';
import 'package:rensi_iptv/redesign/list_redesign.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/repositories/favorites_repository.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/settings/settings_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_home_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/discovery/discovery_service.dart';
import 'package:rensi_iptv/services/discovery/discovery_storage.dart';
import 'package:rensi_iptv/services/live/live_rules.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/tmdb_credentials_service.dart';
import 'package:rensi_iptv/services/tmdb_service.dart';
import 'package:rensi_iptv/services/tmdb_wishlist_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';

import '../integration/seed.dart';
import 'nav_harness.dart';

const _long = 'Un farero recoge a una náufraga que no recuerda su nombre. '
    'Mientras el pueblo la busca, él descubre que la tormenta que la trajo '
    'todavía no ha terminado, y que alguien apagó la luz a propósito aquella '
    'noche para que ningún barco pudiera volver a puerto.';

/// Descubrimiento con las filas puestas a mano.
class _Discovery extends DiscoveryService {
  _Discovery(this.rows) : super(storage: MemoryDiscoveryStorage());
  final List<BecauseRow> rows;
  @override
  List<BecauseRow> get because => rows;
  @override
  bool get ready => true;
  @override
  Future<void> start() async {}
  @override
  Future<void> loadBecause(Locale locale) async {}
}

CatalogEntry _entry(String id, String title, {int? year, String? genre}) =>
    CatalogEntry(
        playlist: fakePlaylist,
        id: id,
        rawName: title,
        title: title,
        image: '',
        year: year,
        genre: genre,
        rating: 7.4);

enum _Pin { none, closed, open }

Widget _home(
        {List<WatchHistory> watching = const [],
        List<CategoryViewModel> movies = const [],
        List<String>? log}) =>
    HomeShell(
      playlist: fakePlaylist,
      sections: AppSection.values,
      onSearch: () {},
      onDownloads: () {},
      pageBuilder: (_, s) => s != AppSection.home
          ? const SizedBox()
          : RedesignHome(
              movieCategories: movies,
              seriesCategories: const [],
              continueWatching: watching,
              onOpen: (_) {},
              onPlay: (_) {},
              onResume: (h) => log?.add('resume ${h.streamId}'),
              onRemove: (h) => log?.add('remove ${h.streamId}'),
            ),
    );

/// La base contesta en tiempo real y la franja espera con el reloj simulado.
Future<void> _still(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump(const Duration(milliseconds: 200));
  }
}

/// Lo que quede a medias acaba, también la limpieza de la caché de imágenes.
Future<void> _close(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await _still(t);
  await t.pump(const Duration(seconds: 11));
}

final _strip = find.byKey(const ValueKey('home_context'));
Finder _inStrip(String text) =>
    find.descendant(of: _strip, matching: find.textContaining(text));

RenderParagraph _paragraph(WidgetTester t, Finder text) =>
    t.renderObject<RenderParagraph>(
        find.descendant(of: text, matching: find.byType(RichText)));

VodStream _movie(String id, String name, {int? tmdb}) => VodStream(
    streamId: id,
    name: name,
    streamIcon: '',
    categoryId: 'c',
    rating: '7',
    rating5based: 3.5,
    containerExtension: 'mp4',
    playlistId: 'p1',
    tmdbId: tmdb,
    createdAt: DateTime(2026));

void main() {
  setUpAll(loadFonts);
  setUp(resetNavigation);
  setUp(() async {
    await setUpHarness();
    MovieDetail.forget();
    // Su tarjeta ocupa el sitio de la franja en la primera fila.
    await UserPreferences.setSetupCardDismissed(true);
    // Lo sembrado también sale en «Añadido recientemente», que va antes.
    await UserPreferences.setHomeRows(['-recent_movies', '-recent_series']);
    await harnessDb.insertPlaylist(fakePlaylist);
    AppState.currentPlaylist = fakePlaylist;
  });
  tearDown(() async {
    MovieDetail.tmdb = TmdbService.new;
    TmdbCredentialsService.debugDefaultOverride = null;
    await tearDownHarness();
  });

  group('franja del Inicio', () {
    testWidgets('«Porque viste…» de series: año, nota, género y sinopsis '
        'guardada', (t) async {
      await harnessDb.insertSeriesStreams([
        for (var i = 0; i < 5; i++)
          SeriesStream(
              playlistId: 'p1',
              seriesId: 's$i',
              name: 'Serie $i',
              categoryId: 'c',
              plot: 'Sinopsis $i',
              backdropPath: const ['http://img/fondo.jpg']),
      ]);
      DiscoveryService.instance = _Discovery([
        BecauseRow(seed: 'Otra', id: 's:1', items: [
          for (var i = 0; i < 5; i++)
            _entry('s$i', 'Serie $i', year: 2010 + i, genre: 'Drama, Crimen'),
        ]),
      ]);
      await pumpAt(t, _home(), tv960);
      await _still(t);
      expect(focusedKey(), startsWith('f:home:because:'));
      expect(_inStrip('2010 · Drama'), findsOneWidget);
      expect(_inStrip('7,4'), findsOneWidget);
      expect(_inStrip('Sinopsis 0'), findsOneWidget);
      await key(t, kRight);
      await _still(t);
      expect(_inStrip('2011 · Drama'), findsOneWidget);
      expect(_inStrip('Sinopsis 1'), findsOneWidget);
      expect(t.takeException(), isNull);
      await _close(t);
    });

    testWidgets('«Porque viste…» de películas: lo que falte, de TMDb por su id '
        'y una sola vez', (t) async {
      await harnessDb.insertVodStreams(
          [for (var i = 0; i < 5; i++) _movie('m$i', 'Peli $i')]);
      final asked = <Uri>[];
      TmdbCredentialsService.debugDefaultOverride = 'clave';
      MovieDetail.tmdb = () => TmdbService(client: MockClient((r) async {
            asked.add(r.url);
            return http.Response.bytes(
                utf8.encode(jsonEncode({
                  'id': 603,
                  'title': 'Peli',
                  'overview': _long,
                  'release_date': '1999-03-31',
                  'genres': [
                    {'id': 1, 'name': 'Misterio'}
                  ],
                  'vote_average': 8,
                })),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'});
          }));
      final items = [for (var i = 0; i < 5; i++) _entry('m$i', 'Peli $i')];
      DiscoveryService.instance = _Discovery([
        BecauseRow(
            seed: 'Otra',
            id: 'm:1',
            items: items,
            tmdb: {items.first.key: 603}),
      ]);
      await pumpAt(t, _home(), tv960);
      final before = t.getTopLeft(_inStrip('Peli 0'));
      await _still(t);
      expect(asked.where((u) => u.path.endsWith('/movie/603')), hasLength(1),
          reason: 'la franja y el fondo comparten la petición');
      expect(asked.every((u) => !u.queryParameters.containsKey('query')),
          isTrue);
      expect(_inStrip('1999 · Misterio'), findsOneWidget);
      expect(t.getTopLeft(_inStrip('Peli 0')), before,
          reason: 'la sinopsis llega sin mover el título');
      // Varias líneas, no una.
      final synopsis = find.byKey(const ValueKey('home_synopsis'));
      expect(t.getSize(synopsis).height, greaterThanOrEqualTo(3 * 20 - 1));
      expect(
          t.getRect(synopsis).bottom,
          lessThanOrEqualTo(
              t.getRect(find.textContaining('Porque viste')).top));
      await shot(t, 'nav_home_porque_viste.png');
      await _close(t);
    });

    for (final scale in [1.0, 1.3]) {
      testWidgets('un título largo sale entero en dos líneas (letra ×$scale)',
          (t) async {
        const title = 'La extraordinaria y larguísima historia del faro que '
            'nadie quiso encender';
        await harnessDb.insertSeriesStreams([
          SeriesStream(
              playlistId: 'p1',
              seriesId: 's0',
              name: title,
              categoryId: 'c',
              plot: _long,
              backdropPath: const ['http://img/fondo.jpg']),
        ]);
        DiscoveryService.instance = _Discovery([
          BecauseRow(
              seed: 'Otra', id: 's:1', items: [_entry('s0', title, year: 2010)]),
        ]);
        t.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        await pumpAt(t, _home(), tv960);
        await _still(t);
        expect(_paragraph(t, _inStrip(title)).didExceedMaxLines, isFalse);
        expect(t.takeException(), isNull);
        await _close(t);
      });
    }

    testWidgets('«Seguir viendo»: episodio en los datos y sinopsis de la serie',
        (t) async {
      await harnessDb.insertSeriesStreams([
        SeriesStream(
            playlistId: 'p1',
            seriesId: 's',
            name: 'Faros',
            categoryId: 'c',
            plot: 'Una serie de faros.',
            backdropPath: const ['http://img/fondo.jpg']),
      ]);
      DiscoveryService.instance = _Discovery(const []);
      await pumpAt(t, _home(watching: [_watch('e3', series: 's')]), tv960);
      await _still(t);
      expect(_inStrip('Quedan 34 min'), findsOneWidget);
      expect(_inStrip('Una serie de faros.'), findsOneWidget);
      await _close(t);
    });

    test('la franja: sin estrella final, ni la plataforma como género', () {
      final item = HomeSpotlight.item(ContentItem(
          '1', '★ Una Obra ★ (1984)', '', ContentType.vod,
          vodStream: _movie('1', '★ Una Obra ★ (1984)')));
      expect(item.title, 'Una Obra');
      final entry = HomeSpotlight.entry(
          _entry('2', 'Una Serie', year: 1990, genre: 'AMZN | Series'),
          series: true,
          resolve: () async => null);
      expect(entry.meta, ['1990']);
    });

    test('de una categoría protegida no sale nada hacia TMDb', () async {
      await harnessDb.insertVodStreams([_movie('m', 'Peli', tmdb: 603)]);
      final h = _watch('m');
      expect((await spotlightOfWatched(h))!.tmdbId, 603);
      await UserPreferences.setHiddenCategories(['c']);
      expect(await spotlightOfWatched(h), isNull);
      await UserPreferences.setHiddenCategories([]);
      await UserPreferences.setLockedCategories(['c']);
      // Sin PIN puesto, o con él abierto, se ve; pero no se pregunta por ella.
      addTearDown(ParentalService.instance.relock);
      for (final pin in [false, true]) {
        if (pin) await ParentalService.instance.setPin('1234');
        final open = (await spotlightOfWatched(h))!;
        expect(open.tmdbId, isNull);
        expect(open.movie, isNotNull);
      }
      ParentalService.instance.relock();
      expect(await spotlightOfWatched(h), isNull);
    });
  });

  group('nada privado asoma en el Inicio sin el PIN:', () {
    /// Una película, una serie y un canal de la categoría «z», a medias y en Mi
    /// lista. Devuelve lo que se pidió a TMDb.
    Future<List<Uri>> open(WidgetTester t, String how, ContentType type,
        {_Pin pin = _Pin.closed}) async {
      late Playlist p;
      final asked = <Uri>[];
      TmdbCredentialsService.debugDefaultOverride = 'clave';
      MovieDetail.tmdb = () => TmdbService(client: MockClient((r) async {
            asked.add(r.url);
            return http.Response('{}', 404);
          }));
      DiscoveryService.instance = _Discovery(const []);
      await UserPreferences.setHomeRows([]);
      await t.runAsync(() async {
        await harnessDb.deletePlaylistById('p1');
        p = await seedXtreamHome(harnessDb);
        AppState.currentPlaylist = p;
        await harnessDb.insertCategories([
          for (final k in CategoryType.values)
            Category(
                categoryId: 'z',
                categoryName: how == 'adultos' ? 'XXX Adultos' : 'Zeta',
                parentId: 0,
                playlistId: p.id,
                type: k),
        ]);
        final repo = FavoritesRepository();
        switch (type) {
          case ContentType.vod:
            await harnessDb.insertVodStreams([
              VodStream(
                  streamId: 'zz',
                  name: 'Prohibida',
                  streamIcon: '',
                  categoryId: 'z',
                  rating: '7',
                  rating5based: 3.5,
                  containerExtension: 'mp4',
                  playlistId: p.id,
                  tmdbId: 5,
                  createdAt: DateTime(2027)),
            ]);
          case ContentType.series:
            await harnessDb.insertSeriesStreams([
              SeriesStream(
                  playlistId: p.id,
                  seriesId: 'zz',
                  name: 'Prohibida',
                  categoryId: 'z',
                  plot: 'SINOPSIS PROHIBIDA',
                  tmdbId: 5,
                  lastModified: '1900000000',
                  backdropPath: const ['http://img/prohibido.jpg']),
            ]);
          case ContentType.liveStream:
            await harnessDb.insertLiveStreams([
              LiveStream(
                  streamId: 'zz',
                  name: 'Prohibida',
                  streamIcon: '',
                  categoryId: 'z',
                  epgChannelId: '',
                  playlistId: p.id),
            ]);
        }
        await repo.addFavorite(ContentItem('zz', 'Prohibida', '', type));
        await WatchHistoryService().saveWatchHistory(WatchHistory(
            playlistId: p.id,
            contentType: type,
            streamId: type == ContentType.series ? 'ze' : 'zz',
            seriesId: type == ContentType.series ? 'zz' : null,
            title: 'Prohibida a medias',
            watchDuration: const Duration(minutes: 30),
            totalDuration: const Duration(minutes: 64),
            lastWatched: DateTime(2026)));
        if (how == 'bloqueada') await UserPreferences.setLockedCategories(['z']);
        if (how == 'oculta') await UserPreferences.setHiddenCategories(['z']);
        if (how == 'canal bloqueado' || how == 'canal oculto') {
          final item = (await FavoritesRepository().resolveFavorite(
                  (await FavoritesRepository().getAllFavorites()).single))!
              .content;
          await (how == 'canal bloqueado'
              ? LiveRules.setLocked
              : LiveRules.setHidden)(p.id, [LiveRules.keyOf(item)], true);
        }
        if (pin != _Pin.none) await ParentalService.instance.setPin('1234');
        if (pin == _Pin.closed) ParentalService.instance.relock();
      });
      addTearDown(ParentalService.instance.relock);
      // Alta, para que se construyan todas las filas de arriba.
      await pumpAt(t, XtreamCodeHomeScreen(playlist: p), const Size(960, 2400));
      await _still(t);
      return asked;
    }

    final title = find.textContaining('Prohibida', skipOffstage: false);
    final plot = find.textContaining('SINOPSIS', skipOffstage: false);
    final art = find.byKey(const ValueKey('http://img/prohibido.jpg'),
        skipOffstage: false);

    for (final type in ContentType.values) {
      testWidgets('${type.name}: sin restricción sí se ve', (t) async {
        await open(t, 'nada', type);
        expect(title, findsWidgets);
        if (type == ContentType.series) expect(plot, findsWidgets);
        await _close(t);
      });

      for (final how in [
        'bloqueada', 'oculta', 'adultos', //
        if (type == ContentType.liveStream) ...['canal bloqueado', 'canal oculto'],
      ]) {
        testWidgets('${type.name}, $how', (t) async {
          final asked = await open(t, how, type);
          expect(find.byType(RedesignHome), findsOneWidget);
          expect(title, findsNothing);
          expect(plot, findsNothing);
          expect(art, findsNothing);
          expect(asked.where((u) => u.path.endsWith('/5')), isEmpty);
          await _close(t);
        });
      }
    }

    for (final (type, how) in [
      for (final type in ContentType.values)
        for (final how in ['bloqueada', 'adultos']) (type, how),
      (ContentType.liveStream, 'canal bloqueado'),
    ]) {
      testWidgets('${type.name}, $how: sin PIN puesto se ve entero en todas '
          'las filas, como en el catálogo, sin preguntar a TMDb', (t) async {
        final asked = await open(t, how, type, pin: _Pin.none);
        expect(title, findsWidgets);
        // La franja de cada fila que lo tiene.
        var seen = 0; // una por fila: la misma clave se repite
        for (var i = 0; i < 12; i++) {
          if (_inStrip('Prohibida').evaluate().isNotEmpty) {
            seen++;
            if (type == ContentType.series) {
              expect(_inStrip('SINOPSIS PROHIBIDA'), findsOneWidget,
                  reason: focusedKey());
              expect(art, findsWidgets, reason: focusedKey());
            }
          }
          await key(t, kDown);
          await _still(t);
        }
        // Los canales solo tienen fila en Mi lista.
        expect(seen,
            type == ContentType.liveStream ? 1 : greaterThanOrEqualTo(3));
        expect(asked.where((u) => u.path.endsWith('/5')), isEmpty);
        await _close(t);
      });
    }

    testWidgets('sin PIN puesto, lo oculto sigue oculto', (t) async {
      await open(t, 'oculta', ContentType.series, pin: _Pin.none);
      expect(title, findsNothing);
      await _close(t);
    });

    testWidgets('el PIN caduca en segundo plano: al volver no queda nada',
        (t) async {
      await open(t, 'bloqueada', ContentType.series, pin: _Pin.open);
      expect(title, findsWidgets);
      final b = t.binding;
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        b.handleAppLifecycleStateChanged(s);
      }
      ParentalService.instance.relock();
      for (final s in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        b.handleAppLifecycleStateChanged(s);
      }
      await _still(t);
      await _still(t);
      expect(title, findsNothing);
      expect(plot, findsNothing);
      await _close(t);
    });

    for (final tv in [true, false]) {
      testWidgets('todo bloqueado (${tv ? 'TV' : 'teléfono'}): lo dice, y con '
          'el PIN aparece', (t) async {
        await t.runAsync(() async {
          await harnessDb.insertVodStreams([_movie('m', 'Prohibida')]);
          await UserPreferences.setLockedCategories(['c']);
          await ParentalService.instance.setPin('1234');
          ParentalService.instance.relock();
        });
        addTearDown(ParentalService.instance.relock);
        DiscoveryService.instance = _Discovery(const []);
        final movie = ContentItem('m', 'Prohibida', '', ContentType.vod,
            vodStream: _movie('m', 'Prohibida'));
        await pumpAt(
            t,
            _home(movies: [
              CategoryViewModel(
                  category: Category(
                      categoryId: 'c',
                      categoryName: 'Zeta',
                      parentId: 0,
                      playlistId: 'p1',
                      type: CategoryType.vod),
                  contentItems: [movie]),
            ]),
            tv ? tv960 : const Size(390, 844));
        await _still(t);
        expect(find.text('Hay contenido protegido con PIN'), findsOneWidget);
        expect(find.textContaining('Todavía no hay'), findsNothing);
        expect(title, findsNothing);
        final button = find.text('Introduce el PIN');
        if (tv) {
          expect(focusedLabel(), 'Introduce el PIN');
          await key(t, kOk);
        } else {
          await t.tap(button);
        }
        await _still(t);
        expect(find.byType(Dialog), findsOneWidget);
        // El teclado del PIN ya tiene sus pruebas: aquí, que al darlo se ve.
        await t.runAsync(() => ParentalService.instance.verifyPin('1234'));
        t.state<NavigatorState>(find.byType(Navigator).last).pop(true);
        await _still(t);
        await _still(t);
        expect(find.text('Hay contenido protegido con PIN'), findsNothing);
        expect(title, findsWidgets);
        expect(t.takeException(), isNull);
        await _close(t);
      });
    }

    testWidgets('con el PIN abierto se ve lo bloqueado, sin preguntar a TMDb; '
        'al cerrarlo se va', (t) async {
      final asked = await open(t, 'bloqueada', ContentType.series,
          pin: _Pin.open);
      expect(title, findsWidgets);
      expect(plot, findsWidgets);
      expect(asked.where((u) => u.path.endsWith('/5')), isEmpty);
      ParentalService.instance.relock();
      // Como al volver de Ajustes: el Inicio deja de verse y vuelve.
      final navigator = t.state<NavigatorState>(find.byType(Navigator).first);
      navigator.push(MaterialPageRoute<void>(builder: (_) => const Material()));
      await _still(t);
      navigator.pop();
      await _still(t);
      await _still(t);
      expect(title, findsNothing);
      expect(plot, findsNothing);
      await _close(t);
    });
  });

  group('«Más opciones» de Seguir viendo', () {
    Future<List<String>> open(WidgetTester t, WatchHistory h) async {
      final log = <String>[];
      DiscoveryService.instance = _Discovery(const []);
      await pumpAt(t, _home(watching: [h], log: log), tv960);
      await _still(t);
      await t.sendKeyDownEvent(kOk);
      await t.pump(const Duration(milliseconds: 600));
      await t.sendKeyUpEvent(kOk);
      await _still(t);
      return log;
    }

    testWidgets('película: reanudar, desde el inicio, ficha, visto y quitar',
        (t) async {
      await harnessDb.insertVodStreams([_movie('m', 'Peli')]);
      await t.runAsync(() => WatchHistoryService().saveWatchHistory(_watch('m')));
      final log = await open(t, _watch('m'));
      for (final s in [
        'Reanudar', 'Desde el inicio', 'Ir a la ficha', //
        'Marcar como visto', 'Quitar del historial',
      ]) {
        expect(find.text(s), findsOneWidget, reason: s);
      }
      expect(focusedKey(), 'f:menu:0');
      expect(log, isEmpty, reason: 'mantener OK no reanuda');
      // La última, «Quitar del historial», se alcanza bajando; y se vuelve.
      await key(t, kDown, times: 4);
      expect(focusedKey(), 'f:menu:4');
      await key(t, kUp, times: 4);
      expect(focusedKey(), 'f:menu:0');
      await key(t, kDown, times: 3);
      await key(t, kOk);
      await _still(t);
      final row = (await t.runAsync(
          () => WatchHistoryService().getWatchHistory('p1', 'm')))!;
      expect(row.isFinished, isTrue);
      expect(log, isEmpty);
      await t.pump(const Duration(seconds: 6));
      await _close(t);
    });

    testWidgets('MENU dos veces seguidas abre un solo menú', (t) async {
      await harnessDb.insertVodStreams([_movie('m', 'Peli')]);
      DiscoveryService.instance = _Discovery(const []);
      await pumpAt(t, _home(watching: [_watch('m')]), tv960);
      await _still(t);
      await t.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await t.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await _still(t);
      expect(find.text('Reanudar'), findsOneWidget);
      await androidBack(t);
      await _still(t);
      expect(find.text('Reanudar'), findsNothing);
      // Y cerrado, vuelve a abrirse.
      await t.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await _still(t);
      expect(find.text('Reanudar'), findsOneWidget);
      await _close(t);
    });

    testWidgets('lo que ya no está en la lista solo se reanuda, marca o quita; '
        'quitar pregunta', (t) async {
      final log = await open(t, _watch('perdida'));
      expect(find.text('Ir a la ficha'), findsNothing);
      expect(find.text('Desde el inicio'), findsNothing);
      await key(t, kDown, times: 2);
      await key(t, kOk);
      expect(find.text('Cancelar'), findsOneWidget);
      await key(t, kOk);
      expect(log, isEmpty, reason: 'el foco nace en Cancelar');
      await _still(t);
      expect(focusedKey(), 'f:home:continue:perdida');
      await _close(t);
    });
  });

  group('«Quitar del historial» pregunta, y se contesta con la cruceta', () {
    bool focused(WidgetTester t, String label) =>
        Focus.of(t.element(find.text(label))).hasPrimaryFocus;

    Future<List<String>> ask(WidgetTester t) async {
      final log = <String>[];
      DiscoveryService.instance = _Discovery(const []);
      await pumpAt(t, _home(watching: [_watch('perdida')], log: log), tv960);
      await _still(t);
      await t.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await _still(t);
      await key(t, kDown, times: 2);
      await key(t, kOk);
      await _still(t);
      expect(find.text('Eliminar'), findsOneWidget);
      expect(focused(t, 'Cancelar'), isTrue, reason: 'nace en la acción segura');
      return log;
    }

    testWidgets('la cruceta llega a «Eliminar» y vuelve, sin salirse; ATRÁS '
        'cierra', (t) async {
      final log = await ask(t);
      await key(t, kRight);
      expect(focused(t, 'Eliminar'), isTrue, reason: 'DERECHA');
      await key(t, kRight);
      expect(focused(t, 'Eliminar'), isTrue, reason: 'sin vuelta circular');
      for (final arrow in [kUp, kDown]) {
        await key(t, arrow);
        expect(focused(t, 'Eliminar'), isTrue, reason: arrow.keyLabel);
      }
      await key(t, kLeft);
      expect(focused(t, 'Cancelar'), isTrue, reason: 'IZQUIERDA');
      for (final arrow in [kLeft, kUp, kDown]) {
        await key(t, arrow);
        expect(focused(t, 'Cancelar'), isTrue, reason: arrow.keyLabel);
      }
      expect(log, isEmpty);
      await key(t, kRight);
      await androidBack(t);
      await _still(t);
      expect(find.text('Eliminar'), findsNothing, reason: 'ATRÁS cierra');
      expect(log, isEmpty, reason: 'ATRÁS no quita');
      expect(focusedKey(), 'f:home:continue:perdida');
      await _close(t);
    });

    testWidgets('DERECHA y OK la quita', (t) async {
      final log = await ask(t);
      await key(t, kRight);
      await key(t, kOk);
      await _still(t);
      expect(find.text('Eliminar'), findsNothing);
      expect(log, ['remove perdida']);
      await _close(t);
    });
  });

  testWidgets('Ajustes › Apariencia abre «Personalizar Inicio» con el mando',
      (t) async {
    await pumpAt(t,
        const SettingsScreen(initial: SettingsCategory.appearance), tv960);
    await settle(t);
    final row = find.text('Personalizar Inicio');
    await t.ensureVisible(row);
    for (var i = 0; i < 12 && focusedLabel() != 'Personalizar Inicio'; i++) {
      await key(t, i == 0 ? kRight : kDown);
    }
    expect(focusedLabel(), 'Personalizar Inicio');
    await key(t, kOk);
    await settle(t);
    expect(find.byType(HomeCustomizeScreen), findsOneWidget);
    expect(focusedKey(), 'f:reorder:continue');
    await androidBack(t);
    await settle(t);
    expect(find.byType(HomeCustomizeScreen), findsNothing);
    expect(focusedLabel(), 'Personalizar Inicio');
  });

  group('Mi lista', () {
    late Playlist p;
    Future<void> open(WidgetTester t, int movies, {bool channel = false}) async {
      await t.runAsync(() async {
        await harnessDb.deletePlaylistById('p1');
        p = await seedXtreamHome(harnessDb);
        AppState.currentPlaylist = p;
        final repo = FavoritesRepository();
        for (var i = 0; i < movies; i++) {
          await repo.addFavorite(
              ContentItem('vod_1_movie_$i', 'Título $i', '', ContentType.vod));
        }
        if (channel) {
          await repo.addFavorite(ContentItem(
              'live_1_stream_0', 'ESPN', '', ContentType.liveStream));
        }
      });
      await pumpAt(
          t, Scaffold(body: ListRedesign(onOpen: (_) async {})), tv960);
      await settle(t);
    }

    Future<List<String>> names(WidgetTester t) async =>
        (await t.runAsync(() async => [
              for (final f in await FavoritesRepository()
                  .getAllFavoritesAcrossPlaylists())
                f.name,
            ]))!;

    testWidgets('«1 título guardado», en singular', (t) async {
      await open(t, 1);
      expect(find.text('1 título guardado'), findsOneWidget);
    });

    testWidgets('«Mover al principio» desde el menú, y el foco la sigue',
        (t) async {
      await open(t, 4);
      final before = await names(t);
      await key(t, kRight, times: 2);
      final moved = focusedKey();
      await t.sendKeyDownEvent(kOk);
      await t.pump(const Duration(milliseconds: 600));
      await t.sendKeyUpEvent(kOk);
      await settle(t);
      for (var i = 0; i < 5 && focusedLabel() != 'Mover al principio'; i++) {
        await key(t, kDown);
      }
      await key(t, kOk);
      await settle(t);
      expect(await names(t), [before[2], before[0], before[1], before[3]]);
      expect(focusedKey(), moved);
    });

    testWidgets('vaciar solo lo que deja ver el filtro, y preguntando',
        (t) async {
      await open(t, 3, channel: true);
      await t.runAsync(() => TmdbWishlistService.toggle(const TmdbSearchResult(
          id: 9, mediaType: TmdbMediaType.movie, title: 'Deseo', voteAverage: 0)));
      await settle(t);
      expect(find.text('5 títulos guardados'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('f:list:chip:movies')));
      await settle(t);
      expect(find.text('4 títulos guardados'), findsOneWidget);
      Future<void> clear() async {
        final chip = find.byKey(const ValueKey('f:list:chip:clear'));
        await t.ensureVisible(chip);
        await t.tap(chip);
        await settle(t);
      }

      await clear();
      expect(find.text('Se quitarán 4 títulos de Mi lista.'), findsOneWidget);
      expect(focusedLabel(), 'Cancelar');
      await key(t, kOk);
      expect(await names(t), hasLength(4));

      await clear();
      await t.tap(find.text('Eliminar'));
      await settle(t);
      expect(await names(t), ['ESPN']);
      expect(await t.runAsync(TmdbWishlistService.getItems), isEmpty);
      expect(find.byKey(const ValueKey('f:list:chip:clear')), findsNothing);
      expectFocusVisible(t, 'tras vaciar');
    });
  });
}

WatchHistory _watch(String id, {String? series}) => WatchHistory(
      playlistId: 'p1',
      contentType: series == null ? ContentType.vod : ContentType.series,
      streamId: id,
      seriesId: series,
      title: 'A medias $id',
      watchDuration: const Duration(minutes: 30),
      totalDuration: const Duration(minutes: 64),
      lastWatched: DateTime(2026),
    );
