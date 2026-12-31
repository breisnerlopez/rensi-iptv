import 'dart:ffi';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/repositories/search_repository.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/open.dart';
import 'package:sqlite3/sqlite3.dart';

/// Una base 18 real en la que ya se había usado la búsqueda anterior: trae la
/// tabla auxiliar `search_index_v1`, que ninguna migración conoce.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('migra a 19, retira el índice viejo y se reindexa', () async {
    open.overrideFor(
        OperatingSystem.linux, () => DynamicLibrary.open('libsqlite3.so.0'));
    final dir = Directory.systemTemp.createTempSync('busqueda19');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = p.join(dir.path, 'rensi-iptv.sqlite');
    sqlite3.open(path)
      ..execute(File('test/fixtures/schema_v18.sql').readAsStringSync())
      ..execute('CREATE TABLE search_index_v1 (id INTEGER PRIMARY KEY, '
          'src INTEGER NOT NULL, pl TEXT NOT NULL, item TEXT NOT NULL, '
          't TEXT NOT NULL, b TEXT, x TEXT NOT NULL, tm INTEGER, sig TEXT, '
          'UNIQUE (src, pl, item))')
      ..execute('INSERT INTO search_index_v1 (id, src, pl, item, t, x) '
          "VALUES (1, 1, 'x', '1', ' fantasma ', '')")
      ..dispose();

    await getIt.reset();
    PlaylistService.invalidateCache();
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final db = AppDatabase(NativeDatabase(File(path)));
    getIt.registerSingleton<AppDatabase>(db);
    addTearDown(getIt.reset);

    final repo = SearchRepository.instance;
    await repo.warmUp();
    final name = (await db
            .customSelect('SELECT name AS n FROM vod_streams LIMIT 1')
            .getSingle())
        .read<String>('n');
    Future<List<String>> find(String q) async => [
          for (final m in (await repo.search(q, type: ContentType.vod)).items)
            m.content.name,
        ];
    expect(await find(name), contains(name),
        reason: 'aunque el catálogo aún no haya rellenado sus claves');
    expect(await find('fantasma'), isEmpty);
    await db.close();

    final after = sqlite3.open(path);
    expect(after.userVersion, AppDatabase.currentSchema);
    expect(
      [
        for (final t in after.select(
            "SELECT name FROM sqlite_master WHERE name LIKE 'search_index_v_'"))
          t['name'],
      ],
      ['search_index_v2'],
    );
    expect(after.select('SELECT COUNT(*) n FROM vod_streams').first['n'], 120);
    after.dispose();
  });
}
