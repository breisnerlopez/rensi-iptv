import 'dart:ffi';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/database/pre_upgrade_snapshot.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:sqlite3/open.dart';
import 'package:sqlite3/sqlite3.dart';

import '../helpers/catalog_seed.dart';

/// Base REAL del esquema 18: `test/fixtures/schema_v18.sql` se volcó con el
/// código de esa versión, no quitándole columnas a la actual.
void main() {
  late Directory dir;
  late String path;

  setUp(() {
    open.overrideFor(
        OperatingSystem.linux, () => DynamicLibrary.open('libsqlite3.so.0'));
    dir = Directory.systemTemp.createTempSync('mig19');
    path = p.join(dir.path, 'rensi-iptv.sqlite');
    AppState.currentPlaylist = catalogPlaylist;
  });
  tearDown(() {
    AppState.currentPlaylist = null;
    dir.deleteSync(recursive: true);
  });

  void buildV18([String extra = '']) {
    final raw = sqlite3.open(path)
      ..execute(File('test/fixtures/schema_v18.sql').readAsStringSync());
    if (extra.isNotEmpty) raw.execute(extra);
    expect(raw.userVersion, 18);
    raw.dispose();
  }

  AppDatabase openDb() => AppDatabase(NativeDatabase(File(path)));

  Future<void> migrate() async {
    final db = openDb();
    try {
      await db.customSelect('SELECT 1').get();
    } finally {
      await db.close();
    }
  }

  T read<T>(T Function(Database) f) {
    final raw = sqlite3.open(path);
    try {
      return f(raw);
    } finally {
      raw.dispose();
    }
  }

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

  /// Todas las filas de todas las tablas, con las columnas que ya había en 18.
  Map<String, List<String>> data(Database db, Map<String, Set<String>> v18) => {
        for (final t in v18.keys)
          t: [
            for (final r in db.select(
                'SELECT ${v18[t]!.map((c) => '"${c.split(' ').first}"').join(',')} '
                'FROM $t'))
              r.values.toString(),
          ],
      };

  test('18 -> 19: todas las filas intactas y mismo esquema que una base nueva',
      () async {
    buildV18();
    final old = read(schema);
    final before = read((d) => data(d, old));
    expect(before['vod_streams'], hasLength(120));
    expect(before['favorites'], hasLength(1));
    expect(before['watch_histories'], hasLength(1));

    final db = openDb();
    final repo = CatalogRepository(
        playlist: catalogPlaylist, series: false, database: db);
    expect(await repo.pendingKeys(), 120,
        reason: 'la migración no calcula claves: no bloquea el arranque');
    expect(await db.hasCatalogIndexes, isFalse,
        reason: 'ni crea los índices del catálogo');
    // Antes del relleno el catálogo ya se puede explorar.
    const all = CatalogQuery(
        scope: CatalogScope(CatalogScopeType.all), provisional: true);
    expect(await repo.page(all, offset: 0, limit: 50), hasLength(50));
    await repo.backfill(total: 120);
    await db.createCatalogIndexes();
    expect(await repo.pendingKeys(), 0);
    await db.close();

    expect(read((d) => d.userVersion), 19);
    expect(read((d) => data(d, old)), before);

    final fresh = File(p.join(dir.path, 'nueva.sqlite'));
    final created = AppDatabase(NativeDatabase(fresh));
    await created.customSelect('SELECT 1').get();
    await created.close();
    final raw = sqlite3.open(fresh.path);
    expect(read(schema), schema(raw));
    expect(read(indexes), indexes(raw));
    raw.dispose();
  });

  test('un fallo a mitad deja el 18 entero, y el siguiente arranque termina',
      () async {
    // La última tabla que toca la migración no está: el ALTER falla cuando las
    // otras tres ya tienen sus columnas.
    buildV18('ALTER TABLE m3u_series RENAME TO m3u_series_x;');
    final before = read(schema);
    await expectLater(migrate(), throwsA(anything));
    expect(read((d) => d.userVersion), 18);
    expect(read(schema), before, reason: 'ninguna columna a medias');

    read((d) => d.execute('ALTER TABLE m3u_series_x RENAME TO m3u_series'));
    await migrate();
    expect(read((d) => d.userVersion), 19);
    expect(read(schema)['m3u_series'], contains('sort_name TEXT 0'));
  });

  test('el registro de esquemas acaba en la versión del código', () {
    final last =
        File('drift_schemas/REGISTRO.tsv').readAsLinesSync().last.split('\t');
    expect(int.parse(last.first), AppDatabase.currentSchema);
  });

  group('copia previa a la actualización', () {
    Directory root() => Directory(p.join(dir.path, 'pre-upgrade'));

    test('guarda la base antes de migrar, legible y con sus datos', () async {
      buildV18();
      final copy = await snapshotBeforeUpgrade(File(path), 19);
      expect(copy!.path, p.join(root().path, '18'));
      await migrate();
      final raw = sqlite3.open(p.join(copy.path, 'rensi-iptv.sqlite'));
      expect(raw.userVersion, 18);
      expect(raw.select('SELECT COUNT(*) n FROM vod_streams').first['n'], 120);
      raw.dispose();
      // Ya migrada, no hay nada que copiar, y la copia se conserva.
      expect(await snapshotBeforeUpgrade(File(path), 19), isNull);
      expect(copy.existsSync(), isTrue);
    });

    test('incluye lo que aún está en el -wal', () async {
      buildV18();
      final live = sqlite3.open(path)
        ..execute('PRAGMA journal_mode = WAL')
        ..execute('PRAGMA wal_autocheckpoint = 0')
        ..execute("DELETE FROM vod_streams WHERE stream_id = 'm1'");
      final copy = await snapshotBeforeUpgrade(File(path), 19);
      live.dispose();
      final raw = sqlite3.open(p.join(copy!.path, 'rensi-iptv.sqlite'));
      expect(raw.select('SELECT COUNT(*) n FROM vod_streams').first['n'], 119);
      raw.dispose();
    });

    test('solo conserva la última', () async {
      Directory(p.join(root().path, '17')).createSync(recursive: true);
      Directory(p.join(root().path, 'partial')).createSync();
      buildV18();
      await snapshotBeforeUpgrade(File(path), 19);
      expect([for (final e in root().listSync()) p.basename(e.path)], ['18']);
    });

    test('instalación nueva o archivo ilegible: ni copia ni error', () async {
      expect(await snapshotBeforeUpgrade(File(path), 19), isNull);
      File(path).writeAsStringSync('no es una base');
      expect(await snapshotBeforeUpgrade(File(path), 19), isNull);
      expect(root().existsSync(), isFalse);
    });

    test('si no se puede copiar, no impide actualizar', () async {
      buildV18();
      // Un archivo ocupa el sitio de la carpeta.
      File(root().path).writeAsStringSync('');
      expect(await snapshotBeforeUpgrade(File(path), 19), isNull);
      await migrate();
      expect(read((d) => d.userVersion), 19);
    });
  });
}
