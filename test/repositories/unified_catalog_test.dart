import 'package:drift/drift.dart' show Variable;
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/repositories/unified_catalog.dart';
import 'package:rensi_iptv/services/app_state.dart';

import '../helpers/catalog_seed.dart';
import '../helpers/test_database.dart';

final _b = Playlist(
    id: 'b',
    name: 'Lista B',
    type: PlaylistType.xtream,
    url: 'http://b.test',
    username: 'ub',
    password: 'pb',
    createdAt: DateTime(2026));
final _m3u = Playlist(
    id: 'c', name: 'Lista C', type: PlaylistType.m3u, createdAt: DateTime(2026));

VodStream _movie(Playlist p, String id, String name,
        {int? tmdb, String category = 'x'}) => VodStream(
    streamId: id,
    name: name,
    streamIcon: '',
    categoryId: category,
    rating: '7',
    rating5based: 0,
    containerExtension: 'mkv',
    playlistId: p.id,
    createdAt: DateTime(2026),
    tmdbId: tmdb);

void main() {
  late AppDatabase db;
  const all = CatalogQuery(scope: CatalogScope(CatalogScopeType.all));

  setUp(() {
    db = createTestDatabase();
    AppState.currentPlaylist = catalogPlaylist;
  });
  tearDown(() async {
    AppState.currentPlaylist = null;
    await db.close();
  });

  UnifiedCatalog unified(List<Playlist> playlists) => UnifiedCatalog([
        for (final p in playlists)
          CatalogRepository(playlist: p, series: false, database: db),
      ], database: db);

  test('mezcla Xtream y M3U: un duplicado exacto sale una vez, de la primera',
      () async {
    final a = catalogPlaylist;
    await db.insertVodStreams([
      _movie(a, '1', 'Coco (2017) 4K'),
      _movie(a, '2', 'Dune', tmdb: 438631),
      _movie(a, '3', 'El Zorro'),
    ]);
    await db.insertVodStreams([
      _movie(_b, '1', 'Coco (2017) 4K'),
      _movie(_b, '9', 'DUNE'),
      _movie(_b, '8', 'Coco (1999)'),
    ]);
    await db.insertM3uItems([
      M3uItem(
          id: 'i',
          playlistId: 'c',
          url: 'http://c.test/x',
          contentType: ContentType.vod,
          name: 'Barbie'),
    ]);
    final u = unified([a, _b, _m3u]);
    await u.prepare(all);
    expect(await u.count(all), 5);
    final page = await u.page(all, offset: 0, limit: 10);
    expect([for (final e in page) '${e.playlist.id}:${e.title}'],
        ['c:Barbie', 'cat-pl:Coco', 'b:Coco', 'cat-pl:Dune', 'cat-pl:El Zorro']);
    final letters = await u.letters(all);
    expect(letters.firstWhere((l) => l.label == 'D').offset, 3);
    expect(await u.indexOf(all, page[3].key), 3);
    expect(await u.indexOf(all, 'nadie|1'), isNull);

    // La URL sale de SU lista, no de la activa.
    final item = await (u.sources[1]).resolve(page[2]);
    expect(item!.url, contains('b.test'));
    expect(AppState.currentPlaylist, a);
    await u.dispose();
  });

  test('las versiones de una obra se ven todas, con su etiqueta', () async {
    final a = catalogPlaylist;
    await db.insertVodStreams([
      _movie(a, '1', 'Dune (2021) 4K'),
      _movie(a, '2', 'Dune (2021) LATINO'),
      _movie(a, '3', 'Dune (2021) VOSE'),
      _movie(a, '4', 'Dune (2021)'),
      _movie(a, '5', 'Dune (2021)'),
      _movie(a, '6', 'El Rey León', tmdb: 8587),
    ]);
    await db.insertVodStreams([
      _movie(_b, '1', 'Dune (2021) 4K HDR'),
      _movie(_b, '2', '4K | Dune (2021)'),
      _movie(_b, '3', 'Dune (2021) CASTELLANO'),
      _movie(_b, '4', 'Dune (2021)'),
      _movie(_b, '5', 'El Rey León', tmdb: 420818),
    ]);
    final u = unified([a, _b]);
    final page = await u.page(all, offset: 0, limit: 20);
    expect([
      for (final e in page) '${e.playlist.id == 'b' ? 'b' : 'a'}${e.id} ${e.version}',
    ], [
      'a1 4K', 'a2 LAT', 'a3 VOSE', 'a4 null', 'a5 null', //
      'b1 4K HDR', 'b3 ES',
      // Mismo nombre y distinta obra según TMDb.
      'a6 null', 'b5 null',
    ]);
    expect(await u.count(all), page.length);
  });

  test('una página pedida al cerrar no deja la tabla temporal', () async {
    await db.insertVodStreams([_movie(catalogPlaylist, '1', 'Uno')]);
    final u = unified([catalogPlaylist, _b]);
    await Future.wait([
      u.page(all, offset: 0, limit: 5),
      u.dispose(),
      u.page(all, offset: 0, limit: 5).then((p) => expect(p, isEmpty)),
    ]);
    expect(await u.indexOf(all, 'cat-pl|1'), isNull);
    expect(await db.customSelect('SELECT name FROM sqlite_temp_master').get(),
        isEmpty);
  });

  test('Mi lista e Historial juntan las fuentes, lo último delante', () async {
    await db.insertVodStreams(
        [_movie(catalogPlaylist, '1', 'Uno'), _movie(catalogPlaylist, '2', 'Dos')]);
    await db.insertVodStreams([_movie(_b, '1', 'Tres')]);
    for (final (pl, id, at) in [('cat-pl', '1', 100), ('b', '1', 200)]) {
      await db.customStatement(
          'INSERT INTO watch_histories (playlist_id, content_type, stream_id, '
          'watch_duration, total_duration, last_watched, title) '
          "VALUES (?, 1, ?, 600000, 6000000, ?, 'x')",
          [pl, id, at]);
    }
    final u = unified([catalogPlaylist, _b]);
    const history = CatalogQuery(scope: CatalogScope(CatalogScopeType.history));
    expect([
      for (final e in await u.page(history, offset: 0, limit: 5)) e.title,
    ], ['Tres', 'Uno']);

    // Vaciar solo borra las películas de esa fuente.
    await db.customStatement(
        'INSERT INTO watch_histories (playlist_id, content_type, stream_id, '
        "watch_duration, total_duration, last_watched, title) "
        "VALUES ('b', 0, 'canal', 1, 1, 1, 'x')");
    await u.sources[1].clearHistory();
    final left = await db.customSelect(
        'SELECT playlist_id p, content_type t FROM watch_histories ORDER BY p',
        variables: const <Variable>[]).get();
    expect([for (final r in left) '${r.read<String>('p')}${r.read<int>('t')}'],
        ['b0', 'cat-pl1']);
    u.invalidate();
    expect(await u.page(history, offset: 0, limit: 5), hasLength(1));
  });

  Category cat(Playlist p, String id, String name) => Category(
      categoryId: id,
      categoryName: name,
      parentId: 0,
      playlistId: p.id,
      type: CategoryType.vod);

  test('las categorías que se llaman igual en dos listas son una', () async {
    final a = catalogPlaylist;
    await db.insertCategories([
      cat(a, 'x', 'Acción'),
      cat(a, 'z', 'Terror'),
      cat(_b, 'x', 'ACCION'),
    ]);
    await db.insertVodStreams([
      _movie(a, '1', 'Dune', tmdb: 438631),
      _movie(a, '2', 'El Zorro'),
      _movie(a, '3', 'It', category: 'z'),
    ]);
    await db.insertVodStreams([
      _movie(_b, '1', 'Dune', tmdb: 438631),
      _movie(_b, '2', 'Heat'),
    ]);
    final u = unified([a, _b]);
    final found = await u.categories({});
    expect([for (final c in found) (c.name, c.count)],
        [('Acción', null), ('Terror', 1)]);
    Future<List<String>> titles(CatalogCategory c) async => [
          for (final e in await u.page(
              CatalogQuery(scope: CatalogScope.category(c.id)),
              offset: 0,
              limit: 9))
            e.title,
        ];
    expect(await titles(found.first), ['Dune', 'Heat', 'El Zorro']);
    expect(await titles(found.last), ['It']);
    expect(u.members(found.first.id), ['x', 'x']);
    // Control parental: lo bloqueado en una lista no sale por la otra.
    await db.insertCategories([cat(_b, 'y', 'Terror')]);
    await db.insertVodStreams([_movie(_b, '3', 'Saw', category: 'y')]);
    u.invalidate();
    final terror = (await u.categories({})).last;
    expect(await titles(terror), ['It', 'Saw']);
    CatalogQuery locked(Set<String> ids) => CatalogQuery(
        scope: CatalogScope.category(terror.id), excludedCategoryIds: ids);
    Future<List<String>> visible(Set<String> ids) async => [
          for (final e in await u.page(locked(ids), offset: 0, limit: 9)) e.title,
        ];
    expect(await visible({'z'}), ['Saw']);
    expect(await u.count(locked({'z'})), 1);
    expect(await visible({'z', 'y'}), isEmpty);
    expect(
        await u.count(
            const CatalogQuery(scope: CatalogScope.category('u:no existe'))),
        0);
  });

  test('el rótulo limpio no funde categorías distintas', () async {
    final a = catalogPlaylist;
    await db.insertCategories(
        [cat(a, 'x', '★VOD-ACCION★'), cat(a, 'y', 'ACCION'), cat(_b, 'z', 'ACCION')]);
    await db.insertVodStreams([
      _movie(a, '1', 'Uno', category: 'x'),
      _movie(a, '2', 'Dos', category: 'y'),
      _movie(_b, '3', 'Tres', category: 'z'),
    ]);
    final u = unified([a, _b]);
    final found = await u.categories({});
    expect([for (final c in found) c.name], ['★VOD-ACCION★', 'ACCION']);
    expect(u.members(found.first.id), ['x']);
    expect(u.members(found.last.id), ['y', 'z']);
  });

  test('consultas solapadas no se pisan la tabla', () async {
    await db.insertVodStreams(syntheticMovies(500, categories: 4));
    final u = unified([catalogPlaylist, _b]);
    const byYear = CatalogQuery(
        scope: CatalogScope(CatalogScopeType.all), sort: CatalogSort.year);
    final expected = [
      for (final e in await u.page(byYear, offset: 0, limit: 30)) e.id,
    ];
    final results = await Future.wait([
      for (var i = 0; i < 20; i++)
        u.page(i.isEven ? all : byYear, offset: 0, limit: 30),
    ]);
    for (var i = 1; i < 20; i += 2) {
      expect([for (final e in results[i]) e.id], expected);
    }
  });

  test('45 000 títulos en dos fuentes: medidas', () async {
    await db.insertVodStreams(syntheticMovies(40000));
    await db.insertVodStreams([
      for (var i = 0; i < 5000; i++) _movie(_b, '$i', 'Otra $i (2001)'),
    ]);
    final u = unified([catalogPlaylist, _b]);
    Future<T> timed<T>(String what, Future<T> Function() f) async {
      final w = Stopwatch()..start();
      final r = await f();
      // ignore: avoid_print
      print('[medida] $what: ${w.elapsedMicroseconds / 1000} ms');
      return r;
    }

    await timed('preparar «Todas las fuentes»', () => u.prepare(all));
    final n = await timed('recuento', () => u.count(all));
    expect(n, greaterThan(40000));
    await timed('primera página', () => u.page(all, offset: 0, limit: 70));
    final w = Stopwatch()..start();
    await timed('última página', () => u.page(all, offset: n - 70, limit: 70));
    expect(w.elapsedMilliseconds, lessThan(150));
    await timed('letras', () => u.letters(all));
  });
}
