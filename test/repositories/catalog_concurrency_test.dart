import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/title_cleaner.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/catalog/catalog_controller.dart';
import 'package:rensi_iptv/services/app_state.dart';

import '../helpers/catalog_seed.dart';
import '../integration/harness.dart';

void main() {
  const all = CatalogScope(CatalogScopeType.all);

  setUp(() async {
    await setUpHarness();
    CatalogFocusMemory.reset();
    AppState.currentPlaylist = catalogPlaylist;
  });
  tearDown(tearDownHarness);

  Future<void> forgetKeys() => harnessDb.customStatement(
      'UPDATE vod_streams SET sort_name = NULL, clean_title = NULL, '
      'release_year = NULL, genre_key = NULL, rating_value = NULL');

  Future<int> wrongTitles() async {
    final rows = await harnessDb
        .customSelect('SELECT name, clean_title AS t FROM vod_streams')
        .get();
    return rows
        .where((r) =>
            r.readNullable<String>('t') !=
            deriveKeys(CatalogRaw(name: r.read<String>('name'))).title)
        .length;
  }

  test('H1: sincronizar durante el relleno no cruza títulos', () async {
    final movies = syntheticMovies(6000);
    await harnessDb.insertVodStreams(movies);
    // Con distintos momentos: antes de leer, calculando y escribiendo.
    for (final wait in [0, 20, 60, 120]) {
      await forgetKeys();
      final repo = CatalogRepository(playlist: catalogPlaylist, series: false);
      final filling = repo.backfill(total: 6000);
      await Future<void>.delayed(Duration(milliseconds: wait));
      await harnessDb.replaceVodStreams(
          catalogPlaylist.id, movies.reversed.toList());
      await filling;
      expect(await wrongTitles(), 0, reason: 'a los $wait ms');
      expect(await repo.pendingKeys(), 0);
    }
  });

  test('H1: filas nuevas sin clave con el rowid de otra', () async {
    // El peor caso: quien reinserta tampoco escribe la clave.
    final movies = syntheticMovies(3000);
    await harnessDb.insertVodStreams(movies);
    await forgetKeys();
    final repo = CatalogRepository(playlist: catalogPlaylist, series: false);
    final filling = repo.backfill(total: 3000);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await harnessDb.transaction(() async {
      await harnessDb.deleteVodStreamsByPlaylistId(catalogPlaylist.id);
      await harnessDb.batch((b) => b.insertAll(harnessDb.vodStreams, [
            for (final m in movies.reversed)
              m.toDriftCompanion().copyWith(sortName: const Value(null)),
          ]));
    });
    await filling;
    expect(await wrongTitles(), 0);
    expect(await repo.pendingKeys(), 0, reason: 'y no se deja ninguna');
  });

  test('H2: al cambiar de categoría no se cuela una página de la anterior',
      () async {
    await seedCatalogCategories(harnessDb, movies: 4, series: 1);
    await harnessDb.insertVodStreams(syntheticMovies(4000, categories: 4));
    await UserPreferences.setCatalogView(
        const CatalogSettings(scope: all).encode(),
        series: false);
    for (var d = 0; d < 60; d++) {
      CatalogFocusMemory.reset();
      final c = CatalogController(series: false);
      await c.init();
      c.showRange(0, 27);
      final change = c.setScope(const CatalogScope.category('v2'));
      for (var i = 0; i < d; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      c.showRange(700, 727);
      await change;
      c.showRange(0, 27);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      final foreign = [
        for (var i = 0; i < c.total; i++)
          if (c.entryAt(i) case final e? when e.categoryId != 'v2') i,
      ];
      expect(foreign, isEmpty, reason: 'retardo $d');
      expect(c.entryAt(0), isNotNull);
      c.dispose();
    }
  });

  test('H3: la sincronización no calcula las claves con la base tomada',
      () async {
    await harnessDb.insertVodStreams(syntheticMovies(10));
    var insideTransaction = true;
    final writing = harnessDb
        .replaceVodStreams(catalogPlaylist.id, syntheticMovies(20000))
        .then((_) => insideTransaction = false);
    // Mientras se calculan (en otro isolate) la base sigue respondiendo con el
    // catálogo anterior.
    final n = await harnessDb
        .customSelect('SELECT COUNT(*) AS n FROM vod_streams')
        .getSingle();
    expect(n.read<int>('n'), 10);
    expect(insideTransaction, isTrue);
    await writing;
  });

  test('H6: durante el relleno se ve en el orden de la lista, sin letras ni '
      'filtros, y al acabar vuelve el orden por nombre', () async {
    await seedCatalogCategories(harnessDb, movies: 4, series: 1);
    await harnessDb.insertVodStreams(syntheticMovies(5000, categories: 4));
    await forgetKeys();
    await UserPreferences.setCatalogView(
        const CatalogSettings(
          scope: all,
          filter: CatalogFilter(minRating: 9),
        ).encode(),
        series: false);
    final c = CatalogController(series: false);
    await c.init();
    expect(c.indexing, isNotNull);
    expect(c.total, 5000, reason: 'el filtro guardado espera');
    expect(c.entryAt(0)!.id, 'm0');
    expect((c.canSort, c.canFilter, c.canJumpToLetter), (false, false, false));
    expect(c.letters, isEmpty);
    while (c.indexing != null) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(c.indexing, isNull);
    expect(c.total, lessThan(5000));
    expect(c.letters, isNotEmpty);
    expect((c.canSort, c.canFilter, c.canJumpToLetter), (true, true, true));
    c.dispose();
  });

  test('H7: los índices que falten los crea el catálogo, con su avance',
      () async {
    await harnessDb.insertVodStreams(syntheticMovies(50));
    await harnessDb.customStatement('DROP INDEX idx_vod_streams_year');
    final c = CatalogController(series: false);
    await c.init();
    expect(c.indexing, isNotNull);
    while (c.indexing != null) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(await harnessDb.hasCatalogIndexes, isTrue);
    c.dispose();
  });

  test('H8: saltar con la lista vacía no hace nada', () async {
    final c = CatalogController(series: false);
    await c.init();
    expect(c.total, 0);
    await c.jumpTo(5);
    expect(c.selected.value, 0);
    c.dispose();
  });

  test('H10: los géneros de una categoría protegida no salen en Filtrar',
      () async {
    final movies = syntheticMovies(40, categories: 4);
    await harnessDb.insertVodStreams(movies);
    await harnessDb.customStatement(
        "UPDATE vod_streams SET genre = 'Prohibido', genre_key = '|prohibido|', "
        "release_year = 1911 WHERE category_id = 'v1'");
    final repo = CatalogRepository(playlist: catalogPlaylist, series: false);
    expect((await repo.facets({})).genres, contains('prohibido'));
    final f = await repo.facets({'v1'});
    expect(f.genres, isNot(contains('prohibido')));
    expect(f.decades, isNot(contains(1910)));
  });
}
