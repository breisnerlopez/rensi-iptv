import 'package:drift/drift.dart' show Value, Variable;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/services/app_state.dart';

import '../helpers/catalog_seed.dart';
import '../helpers/test_database.dart';

const all = CatalogScope(CatalogScopeType.all);

void main() {
  late AppDatabase db;

  setUp(() {
    db = createTestDatabase();
    AppState.currentPlaylist = catalogPlaylist;
  });
  tearDown(() async {
    AppState.currentPlaylist = null;
    await db.close();
  });

  CatalogRepository repo({bool series = false}) => CatalogRepository(
      playlist: catalogPlaylist, series: series, database: db);

  Future<List<String>> titles(CatalogRepository r, CatalogQuery q) async =>
      [for (final e in await r.page(q, offset: 0, limit: 100)) e.title];

  VodStream movie(String id, String name,
          {String cat = 'v0', String rating = '0', int day = 1, String? genre}) =>
      VodStream(
        streamId: id,
        name: name,
        streamIcon: '',
        categoryId: cat,
        rating: rating,
        rating5based: 0,
        containerExtension: 'mp4',
        playlistId: catalogPlaylist.id,
        createdAt: DateTime(2026, 1, day),
        genre: genre,
      );

  WatchHistory watched(String id, int seconds, int total,
          {String? seriesId, int day = 1}) =>
      WatchHistory(
        playlistId: catalogPlaylist.id,
        contentType: seriesId == null ? ContentType.vod : ContentType.series,
        streamId: id,
        seriesId: seriesId,
        watchDuration: Duration(seconds: seconds),
        totalDuration: Duration(seconds: total),
        lastWatched: DateTime(2026, 2, day),
        title: 'x',
      );

  Future<void> save(WatchHistory h) =>
      db.into(db.watchHistories).insertOnConflictUpdate(h.toDriftCompanion());

  group('catálogo pequeño', () {
    setUp(() async {
      await seedCatalogCategories(db, movies: 3, series: 1);
      await db.insertVodStreams([
        movie('1', 'TOP 1 - El Zorro (1998)', rating: '7.1', day: 5,
            genre: 'Acción, Aventura'),
        movie('2', '[4K] Aurora (2020)', rating: '9', day: 2, genre: 'Drama'),
        movie('3', 'ES | La Montaña (1995)', cat: 'v1', rating: '5', day: 9,
            genre: 'Melodrama'),
        movie('4', '7 días', cat: 'v2', day: 1),
        movie('5', '   ', cat: 'v1', day: 28),
        movie('6', 'Маска', cat: 'v1', day: 3),
      ]);
    });

    test('orden alfabético sin adornos ni artículos; sin filas vacías', () async {
      expect(await titles(repo(), const CatalogQuery(scope: all)),
          ['7 días', 'Aurora', 'La Montaña', 'El Zorro', 'Маска']);
    });

    test('órdenes por añadido, año, nota y proveedor', () async {
      Future<List<String>> by(CatalogSort s) =>
          titles(repo(), CatalogQuery(scope: all, sort: s));
      expect((await by(CatalogSort.added)).first, 'La Montaña');
      expect((await by(CatalogSort.year)).take(3),
          ['Aurora', 'El Zorro', 'La Montaña']);
      expect((await by(CatalogSort.rating)).take(3),
          ['Aurora', 'El Zorro', 'La Montaña']);
      expect((await by(CatalogSort.provider)).take(2), ['El Zorro', 'Aurora']);
    });

    test('letras: # delante, no latinas detrás, desplazamientos correctos',
        () async {
      final r = repo();
      const q = CatalogQuery(scope: all);
      final letters = {for (final l in await r.letters(q)) l.label: l};
      expect(letters['#']!.count, 1);
      expect(letters['B']!.count, 0);
      expect(letters.keys.last, 'М');
      for (final (label, title) in [
        ('A', 'Aurora'), ('M', 'La Montaña'), ('Z', 'El Zorro'), ('М', 'Маска'),
      ]) {
        final page =
            await r.page(q, offset: letters[label]!.offset, limit: 1);
        expect(page.single.title, title, reason: label);
      }
    });

    test('categorías con recuento; ocultas fuera de lista, total y rejilla',
        () async {
      final r = repo();
      expect([for (final c in await r.categories({})) (c.id, c.count)],
          [('v0', 2), ('v1', 3), ('v2', 1)]);
      expect([for (final c in await r.categories({'v1'})) c.id], ['v0', 'v2']);
      const q = CatalogQuery(scope: all, excludedCategoryIds: {'v1'});
      expect(await titles(r, q), ['7 días', 'Aurora', 'El Zorro']);
      expect(await r.count(q), 3);
    });

    test('filtros: género exacto, década, nota', () async {
      Future<List<String>> f(CatalogFilter filter) =>
          titles(repo(), CatalogQuery(scope: all, filter: filter));
      expect(await f(const CatalogFilter(genre: 'drama')), ['Aurora']);
      expect(await f(const CatalogFilter(decade: 1990)),
          ['La Montaña', 'El Zorro']);
      expect(await f(const CatalogFilter(minRating: 7)), ['Aurora', 'El Zorro']);
      final facets = await repo().facets(const {});
      expect(facets.genres['accion'], 'Acción');
      expect(facets.decades, [2020, 1990]);
    });

    test('estado del usuario: marcas, filtros, Continuar viendo e Historial',
        () async {
      final r = repo();
      await save(watched('1', 600, 6000, day: 1));
      // Vista antes y abierta otra vez un momento: sigue vista.
      await save(watched('2', 40, 6000, day: 2)..watchedAt = DateTime(2026));
      final page = await r.page(const CatalogQuery(scope: all),
          offset: 0, limit: 10);
      final byId = {for (final e in page) e.id: e};
      expect(byId['1']!.progress, closeTo(0.1, 0.001));
      expect(byId['2']!.watched, isTrue);

      Future<List<String>> st(CatalogWatchState s) => titles(
          r, CatalogQuery(scope: all, filter: CatalogFilter(state: s)));
      expect(await st(CatalogWatchState.started), ['El Zorro']);
      expect(await st(CatalogWatchState.watched), ['Aurora']);
      expect((await st(CatalogWatchState.unwatched)).length, 3);
      Future<List<String>> sc(CatalogScopeType t) =>
          titles(r, CatalogQuery(scope: CatalogScope(t)));
      expect(await sc(CatalogScopeType.continueWatching), ['El Zorro']);
      expect(await sc(CatalogScopeType.history), ['Aurora', 'El Zorro']);
    });

    test('marcar y desmarcar vista conserva la duración conocida', () async {
      final r = repo();
      await save(watched('1', 600, 6000));
      const q = CatalogQuery(scope: all);
      Future<CatalogEntry> zorro() async =>
          (await r.page(q, offset: 0, limit: 10)).firstWhere((e) => e.id == '1');
      final item = (await r.resolve(await zorro()))!;
      expect(item.vodStream!.containerExtension, 'mp4');
      await r.setMovieWatched(item, true);
      expect((await zorro()).watched, isTrue);
      final row = await db.select(db.watchHistories).getSingle();
      expect(row.totalDuration, 6000000);
      await r.setMovieWatched(item, false);
      expect((await zorro()).watched, isFalse);
      expect((await zorro()).progress, isNull);
    });

    test('«vista» guarda el título original, no el limpio', () async {
      const raw = 'La Muestra [60 FPS] (DUAL) (2024)';
      await db.insertVodStreams([
        VodStream(
            streamId: 'cruda',
            name: raw,
            streamIcon: '',
            categoryId: 'v1',
            rating: '',
            rating5based: 0,
            containerExtension: 'mkv',
            playlistId: catalogPlaylist.id,
            createdAt: DateTime(2026)),
      ]);
      final r = repo();
      final e = (await r.entriesById(['cruda']))['cruda']!;
      expect(e.title, 'La Muestra');
      await r.setMovieWatched((await r.resolve(e))!, true);
      expect((await db.select(db.watchHistories).getSingle()).title, raw);
    });

    test('título e insignia de la tarjeta, sin tocar la columna', () async {
      VodStream movie(String id, String name) => VodStream(
          streamId: id,
          name: name,
          streamIcon: '',
          categoryId: 'v1',
          rating: '',
          rating5based: 0,
          containerExtension: 'mkv',
          playlistId: catalogPlaylist.id,
          createdAt: DateTime(2026));
      await db.insertVodStreams([
        movie('lucha', 'WWE | RAW (2019)'),
        movie('cine', 'La Muestra LATINO HDTS (1982)'),
      ]);
      final found = await repo().entriesById(['lucha', 'cine']);
      expect(found['lucha']!.title, 'WWE | RAW');
      expect(found['cine']!.title, 'La Muestra');
      expect(found['cine']!.version, startsWith('HDTS'));
      final stored = await db
          .customSelect("SELECT clean_title AS t FROM vod_streams "
              "WHERE stream_id = 'lucha'")
          .getSingle();
      expect(stored.read<String>('t'), 'RAW');
    });

    test('posición de un título', () async {
      expect(await repo().indexOf(const CatalogQuery(scope: all), '${catalogPlaylist.id}|1'), 3);
      expect(await repo().indexOf(const CatalogQuery(scope: all), '${catalogPlaylist.id}|no'), isNull);
    });

    test('las filas anteriores al esquema 19 se rellenan por lotes', () async {
      await db.customStatement('UPDATE vod_streams SET sort_name = NULL, '
          'clean_title = NULL, release_year = NULL, rating_value = NULL, '
          'genre_key = NULL');
      final r = repo();
      final total = await r.pendingKeys();
      expect(total, 6);
      final progress = <double>[];
      await r.backfill(total: total, batchSize: 4, onProgress: progress.add);
      expect(progress.last, 1);
      expect(await r.pendingKeys(), 0);
      expect((await titles(r, const CatalogQuery(scope: all))).last, 'Маска');
      expect(
          await titles(r,
              const CatalogQuery(scope: all, filter: CatalogFilter(genre: 'drama'))),
          ['Aurora']);
    });
  });

  test('Mi lista: orden manual y luego lo más nuevo', () async {
    await db.insertVodStreams([movie('1', 'A'), movie('2', 'B'), movie('3', 'C')]);
    for (final (i, id) in ['1', '2', '3'].indexed) {
      await db.into(db.favorites).insert(FavoritesCompanion.insert(
            id: 'f$id',
            playlistId: catalogPlaylist.id,
            contentType: ContentType.vod.index,
            streamId: id,
            name: id,
            createdAt: Value(DateTime(2026, 1, 1 + i)),
            sortOrder: Value(id == '1' ? 0 : null),
          ));
    }
    final page = await repo().page(
        const CatalogQuery(scope: CatalogScope(CatalogScopeType.myList)),
        offset: 0,
        limit: 10);
    expect([for (final e in page) e.title], ['A', 'C', 'B']);
    expect(page.every((e) => e.favorite), isTrue);
  });

  test('series: añadido en dos formatos, vista cuando lo están sus episodios',
      () async {
    await seedCatalogCategories(db, movies: 1, series: 1);
    await db.insertSeriesStreams(syntheticSeries(4, categories: 1));
    final r = repo(series: true);
    const recent = CatalogQuery(scope: CatalogScope(CatalogScopeType.recent));
    final rows = await db
        .customSelect('SELECT added_at FROM series_streams')
        .get();
    expect(rows.every((x) => x.read<int>('added_at') > 1600000000), isTrue);
    expect((await r.page(recent, offset: 0, limit: 10)).length, 4);

    expect(await r.setSeriesWatched('s0', true), isFalse,
        reason: 'sin episodios conocidos no hay nada que marcar');
    for (var i = 1; i <= 2; i++) {
      await db.insertEpisode(EpisodesCompanion.insert(
        seriesId: 's0',
        episodeId: 'e$i',
        episodeNum: i,
        title: 'E$i',
        season: 1,
        playlistId: catalogPlaylist.id,
      ));
    }
    await save(watched('e1', 100, 100, seriesId: 's0'));
    Future<CatalogEntry> s0() async =>
        (await r.page(recent, offset: 0, limit: 10))
            .firstWhere((e) => e.id == 's0');
    expect((await s0()).progress, 0.5);
    Future<int> n(CatalogWatchState s) => r.count(
        CatalogQuery(scope: all, filter: CatalogFilter(state: s)));
    expect(await n(CatalogWatchState.started), 1);
    expect(await r.setSeriesWatched('s0', true), isTrue);
    expect((await s0()).watched, isTrue);
    expect(await n(CatalogWatchState.watched), 1);
    expect(await n(CatalogWatchState.started), 0);
    expect(await n(CatalogWatchState.unwatched), 3);
  });

  test('M3U: mismas consultas sobre sus tablas', () async {
    final pl = Playlist(
        id: 'm3u', name: 'M', type: PlaylistType.m3u, createdAt: DateTime(2026));
    AppState.currentPlaylist = pl;
    await db.insertM3uItems([
      for (final (i, n) in ['ES | Zafiro (2001)', 'El Bosque', 'Canal'].indexed)
        M3uItem(
          id: 'i$i',
          playlistId: 'm3u',
          url: 'http://x.test/$i',
          name: n,
          contentType: i == 2 ? ContentType.liveStream : ContentType.vod,
          categoryId: 'g',
        ),
    ]);
    await db.insertM3uSeries([
      const M3uSeriesCompanion(
        playlistId: Value('m3u'),
        seriesId: Value('q'),
        name: Value('[4K] La Quimera'),
      ),
    ]);
    final r = CatalogRepository(playlist: pl, series: false, database: db);
    for (final sort in CatalogSort.values) {
      expect((await titles(r, CatalogQuery(scope: all, sort: sort))).length, 2);
    }
    final page =
        await r.page(const CatalogQuery(scope: all), offset: 0, limit: 5);
    expect([for (final e in page) e.title], ['El Bosque', 'Zafiro']);
    final item = (await r.resolve(page.first))!;
    expect(item.url, 'http://x.test/1');
    await r.setMovieWatched(item, true);
    expect((await r.page(const CatalogQuery(scope: all), offset: 0, limit: 5))
        .first.watched, isTrue);
    expect((await r.facets(const {})).decades, [2000]);
    final s = CatalogRepository(playlist: pl, series: true, database: db);
    for (final sort in CatalogSort.values) {
      expect(await titles(s, CatalogQuery(scope: all, sort: sort)),
          ['La Quimera']);
    }
    expect(await s.categories({}), isEmpty);
  });

  test('ninguna página de «Todas» o de una categoría recorre la tabla entera',
      () async {
    await db.insertVodStreams(syntheticMovies(200, categories: 5));
    await db.insertSeriesStreams(syntheticSeries(200, categories: 5));
    for (final series in [false, true]) {
      final r = repo(series: series);
      for (final scope in [
        const CatalogScope(CatalogScopeType.recent), all, //
        CatalogScope.category(series ? 'w1' : 'v1'),
      ]) {
        for (final sort in CatalogSort.values) {
          final (sql, args) = r.pageSql(
              CatalogQuery(
                  scope: scope, sort: sort, excludedCategoryIds: const {'v3'}),
              offset: 0,
              limit: 70);
          final plan = await db.customSelect('EXPLAIN QUERY PLAN $sql',
              variables: [for (final a in args) Variable(a)]).get();
          final text = [for (final p in plan) p.read<String>('detail')].join('\n');
          expect(text, contains('USING'), reason: '$scope $sort\n$text');
          expect(text, isNot(matches(RegExp(r'SCAN (t|vod_streams|series_streams)'))),
              reason: '${scope.key} $sort\n$text');
          if (scope == all && sort != CatalogSort.provider) {
            // El orden sale del índice: sin ordenar 40 000 filas por página.
            expect(text, contains('COVERING INDEX'), reason: '$sort\n$text');
            expect('TEMP B-TREE'.allMatches(text).length, lessThanOrEqualTo(1),
                reason: '$sort\n$text');
          }
        }
      }
    }
  });

  test('rendimiento con 40 000 películas y 5 000 series', () async {
    await seedCatalogCategories(db);
    final log = StringBuffer('CATALOGO 40k+5k\n');
    Future<int> time(String what, Future<void> Function() f, {int n = 5}) async {
      final runs = <int>[];
      for (var i = 0; i < n; i++) {
        final w = Stopwatch()..start();
        await f();
        runs.add(w.elapsedMicroseconds);
      }
      runs.sort();
      final median = runs[runs.length ~/ 2];
      log.writeln('  ${what.padRight(44)} '
          '${(median / 1000).toStringAsFixed(1)} ms');
      return median;
    }

    final movies = syntheticMovies(40000);
    await time('insertar 40 000 películas (con claves)',
        () => db.insertVodStreams(movies), n: 1);
    await db.insertSeriesStreams(syntheticSeries(5000));

    final limits = <String, int>{};
    for (final series in [false, true]) {
      final r = repo(series: series);
      final total = series ? 5000 : 40000;
      final kind = series ? 'series' : 'películas';
      for (final sort in CatalogSort.values) {
        final q = CatalogQuery(scope: all, sort: sort);
        expect(await r.count(q), total);
        limits['$kind $sort primera'] = await time('$kind ${sort.name}: 1.ª página',
            () => r.page(q, offset: 0, limit: 70));
        limits['$kind $sort última'] = await time('$kind ${sort.name}: última página',
            () => r.page(q, offset: total - 70, limit: 70));
      }
      const q = CatalogQuery(scope: all);
      limits['$kind letras'] = await time('$kind: índice de letras', () async {
        await r.letters(q);
      });
      final m = (await r.letters(q)).firstWhere((l) => l.label == 'M');
      late List<CatalogEntry> page;
      limits['$kind M'] = await time('$kind: salto a la M', () async {
        page = await r.page(q, offset: m.offset, limit: 70);
      });
      expect(page.first.title.contains('Montaña'), isTrue);
      await time('$kind: recuento por categoría', () => r.categories({}));
      await time('$kind: posición de un título', () => r.indexOf(q, 's400'));
      final f = CatalogQuery(
          scope: all,
          filter: const CatalogFilter(genre: 'drama', decade: 1990));
      await time('$kind: género + década, 1.ª página',
          () => r.page(f, offset: 0, limit: 70));
      await time('$kind: no vistas, recuento', () => r.count(const CatalogQuery(
          scope: all, filter: CatalogFilter(state: CatalogWatchState.unwatched))));
      await time('$kind: facetas de filtro', () => r.facets(const {}));
    }
    debugPrint(log.toString());
    // Techo holgado (máquina compartida); el objetivo del plan es 50 ms.
    limits.forEach((k, us) => expect(us, lessThan(150000), reason: k));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
