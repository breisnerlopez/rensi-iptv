import 'dart:ffi';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/repositories/search_repository.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/open.dart';
import 'package:sqlite3/sqlite3.dart';

import '../helpers/catalog_seed.dart';

/// Columnas que añade el esquema 19, por tabla.
const _added = {
  'vod_streams': [
    'sort_name', 'clean_title', 'release_year', 'quality_tag', 'lang_tag', //
    'rating_value', 'genre_key',
  ],
  'series_streams': [
    'sort_name', 'clean_title', 'release_year', 'quality_tag', 'lang_tag', //
    'rating_value', 'genre_key', 'added_at',
  ],
  'm3u_items': [
    'sort_name', 'clean_title', 'release_year', 'quality_tag', 'lang_tag', //
  ],
  'm3u_series': [
    'sort_name', 'clean_title', 'release_year', 'quality_tag', 'lang_tag', //
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late String path;

  setUp(() {
    open.overrideFor(OperatingSystem.linux,
        () => DynamicLibrary.open('libsqlite3.so.0'));
    dir = Directory.systemTemp.createTempSync('mig19');
    path = p.join(dir.path, 'db.sqlite');
    AppState.currentPlaylist = catalogPlaylist;
  });
  tearDown(() {
    AppState.currentPlaylist = null;
    dir.deleteSync(recursive: true);
  });

  /// Columnas por tabla, sin contar el orden (ALTER las pone al final).
  Map<String, Set<String>> schema(Database db) => {
        for (final t in db.select(
            "SELECT name FROM sqlite_master WHERE type = 'table' "
            "AND name NOT LIKE 'sqlite_%'"))
          t['name'] as String: {
            for (final c in db.select('PRAGMA table_info(${t['name']})'))
              '${c['name']} ${c['type']} ${c['notnull']}',
          },
      };

  Set<String> indexes(Database db) => {
        for (final r in db.select(
            "SELECT name FROM sqlite_master WHERE type = 'index' "
            "AND name LIKE 'idx_%'"))
          r['name'] as String,
      };

  /// Deja el archivo como lo tenía el esquema 18, con datos.
  Future<(Map<String, Set<String>>, Set<String>)> buildV18() async {
    final db = AppDatabase(NativeDatabase(File(path)));
    await db.insertPlaylist(catalogPlaylist);
    await db.insertVodStreams(syntheticMovies(300));
    await db.insertSeriesStreams(syntheticSeries(100));
    await db.close();
    final raw = sqlite3.open(path);
    final fresh = (schema(raw), indexes(raw));
    for (final i in indexes(raw)) {
      raw.execute('DROP INDEX $i');
    }
    _added.forEach((table, cols) {
      for (final c in cols) {
        raw.execute('ALTER TABLE $table DROP COLUMN $c');
      }
    });
    raw.userVersion = 18;
    raw.dispose();
    return fresh;
  }

  test('18 -> 19: mismas filas, mismo esquema que una base nueva', () async {
    final (columns, indices) = await buildV18();
    final db = AppDatabase(NativeDatabase(File(path)));
    final repo = CatalogRepository(
        playlist: catalogPlaylist, series: false, database: db);
    expect(await repo.pendingKeys(), 300,
        reason: 'la migración no calcula claves: no bloquea el arranque');
    // Antes del relleno el catálogo ya se puede explorar.
    const recent = CatalogQuery(scope: CatalogScope(CatalogScopeType.recent));
    expect((await repo.page(recent, offset: 0, limit: 50)).length, 50);
    await repo.backfill(total: 300);
    expect(await repo.pendingKeys(), 0);
    final first = await repo.page(
        const CatalogQuery(scope: CatalogScope(CatalogScopeType.all)),
        offset: 0,
        limit: 1);
    expect(first.single.title, isNotEmpty);
    await db.close();

    final raw = sqlite3.open(path);
    expect(raw.userVersion, 19);
    expect(schema(raw), columns);
    expect(indexes(raw), indices);
    expect(raw.select('SELECT COUNT(*) n FROM vod_streams').first['n'], 300);
    expect(raw.select('SELECT COUNT(*) n FROM series_streams').first['n'], 100);
    raw.dispose();
  });

  test('una base 18 con el índice de búsqueda anterior migra y se reindexa',
      () async {
    await buildV18();
    final raw = sqlite3.open(path)
      ..execute('CREATE TABLE search_index_v1 (id INTEGER PRIMARY KEY, '
          'src INTEGER NOT NULL, pl TEXT NOT NULL, item TEXT NOT NULL, '
          't TEXT NOT NULL, b TEXT, x TEXT NOT NULL, tm INTEGER, sig TEXT, '
          'UNIQUE (src, pl, item))')
      ..execute("INSERT INTO search_index_v1 (id, src, pl, item, t, x) "
          "VALUES (1, 1, 'x', '1', ' fantasma ', '')");
    raw.dispose();
    await getIt.reset();
    PlaylistService.invalidateCache();
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final db = AppDatabase(NativeDatabase(File(path)));
    getIt.registerSingleton<AppDatabase>(db);
    addTearDown(getIt.reset);
    final repo = SearchRepository.instance;
    await repo.warmUp();
    final name = (await db.customSelect(
                'SELECT name AS n FROM vod_streams LIMIT 1')
            .getSingle())
        .read<String>('n');
    expect((await repo.search(name, type: ContentType.vod)).items, isNotEmpty,
        reason: 'busca aunque el catálogo no haya rellenado sus claves');
    expect((await repo.search('fantasma', type: ContentType.vod)).items,
        isEmpty);
    await db.close();
    final after = sqlite3.open(path);
    expect(after.userVersion, 19);
    final tables = [
      for (final t in after.select(
          "SELECT name FROM sqlite_master WHERE name LIKE 'search_index_v_'"))
        t['name'],
    ];
    expect(tables, ['search_index_v2']);
    after.dispose();
  });

  test('repetir la migración tras un corte no falla', () async {
    await buildV18();
    await _openAndClose(path);
    final raw = sqlite3.open(path)..userVersion = 18;
    raw.dispose();
    await _openAndClose(path);
    final after = sqlite3.open(path);
    expect(after.userVersion, 19);
    after.dispose();
  });
}

Future<void> _openAndClose(String path) async {
  final db = AppDatabase(NativeDatabase(File(path)));
  await db.customSelect('SELECT 1').get();
  await db.close();
}
