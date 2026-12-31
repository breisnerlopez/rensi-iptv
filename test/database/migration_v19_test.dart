import 'dart:ffi';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/database/connection/file_copy_native.dart';
import 'package:rensi_iptv/database/pre_upgrade_snapshot.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';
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
    // El volcado trae vacías las tablas que la siembra no toca: una fila en cada
    // una, para que «intactas» no se cumpla de balde.
    read((d) {
      for (final t in old.keys) {
        if (d.select('SELECT 1 FROM $t LIMIT 1').isNotEmpty) continue;
        final cols = d.select('PRAGMA table_info($t)');
        d.execute('INSERT INTO $t VALUES (${cols.map((_) => '?').join(',')})', [
          for (final c in cols)
            switch (c['type']) { 'INTEGER' => 1, 'REAL' => 7.5, _ => 'siete' },
        ]);
      }
    });
    final before = read((d) => data(d, old));
    expect(before.values, everyElement(isNotEmpty));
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

    expect(read((d) => d.userVersion), AppDatabase.currentSchema);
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
    expect(read((d) => d.userVersion), AppDatabase.currentSchema);
    expect(read(schema)['m3u_series'], contains('sort_name TEXT 0'));
  });

  for (final from in [18, 19]) {
    test('$from -> 20: lo visto antes de la marca sigue visto, y se puede poner',
        () async {
      buildV18("INSERT INTO watch_histories SELECT playlist_id, content_type, "
          "'media', series_id, 600000, total_duration, last_watched, image_path, "
          'title, container_extension, provider_id FROM watch_histories;');
      if (from == 19) {
        // El 19 no tocó esta tabla: es la del 18 con las claves del catálogo.
        final columns = read(schema)['watch_histories'];
        await migrate();
        read((d) => d
          ..execute('ALTER TABLE watch_histories DROP COLUMN watched_at')
          ..execute('PRAGMA user_version = 19'));
        expect(read(schema)['watch_histories'], columns);
      }
      final before = read((d) => d
          .select('SELECT * FROM watch_histories ORDER BY stream_id')
          .rows
          .toString());
      await migrate();
      // Segunda vuelta: una actualización cortada antes de apuntar la versión.
      read((d) => d.execute('PRAGMA user_version = $from'));
      await migrate();
      expect(read((d) => d.userVersion), 20);

      final db = openDb();
      final rows = {
        for (final r in await db.select(db.watchHistories).get())
          r.streamId: WatchHistory.fromDrift(r),
      };
      expect(rows.values.map((h) => h.watchedAt), everyElement(isNull));
      expect(rows['m4']!.isWatched, isTrue);
      expect(rows['media']!.isWatched, isFalse);
      await db.customStatement('UPDATE watch_histories SET watched_at = NULL');
      await db.close();
      expect(
          read((d) => [
                for (final r in d.select(
                    'SELECT * FROM watch_histories ORDER BY stream_id').rows)
                  r.sublist(0, 11),
              ].toString()),
          before);
    });
  }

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
      expect(copy, isNotNull);
      live.dispose();
      final raw = sqlite3.open(p.join(copy!.path, 'rensi-iptv.sqlite'));
      expect(raw.select('SELECT COUNT(*) n FROM vod_streams').first['n'], 119);
      raw.dispose();
    });

    test('la app murió escribiendo: la copia sale de lo último confirmado',
        () async {
      buildV18();
      final live = sqlite3.open(path)
        ..execute('CREATE TABLE relleno(a INTEGER PRIMARY KEY, b TEXT)')
        ..execute('WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x+1 FROM c '
            'WHERE x < 20000) INSERT INTO relleno SELECT x, hex(randomblob(100)) '
            'FROM c')
        ..execute('PRAGMA cache_size = 5') // desborda: escribe ya en el archivo
        ..execute('BEGIN')
        ..execute("UPDATE vod_streams SET name = 'A MEDIAS'")
        ..execute('DELETE FROM relleno WHERE a % 2 = 0')
        // Una migración cortada: la cabecera puede decir ya 19.
        ..execute('PRAGMA user_version = 19');
      final dead = Directory(p.join(dir.path, 'muerta'))..createSync();
      final crashed = p.join(dead.path, 'rensi-iptv.sqlite');
      for (final f in ['', '-journal']) {
        File('$path$f').copySync('$crashed$f');
      }
      live
        ..execute('ROLLBACK')
        ..dispose();
      expect(File('$crashed-journal').lengthSync(), greaterThan(0));

      final copy = await snapshotBeforeUpgrade(File(crashed), 19);
      for (final file in [p.join(copy!.path, 'rensi-iptv.sqlite'), crashed]) {
        final raw = sqlite3.open(file);
        expect(raw.userVersion, 18);
        expect(raw.select('PRAGMA integrity_check').first.values, ['ok']);
        expect(raw.select('SELECT COUNT(*) FROM relleno').first.values, [20000]);
        expect(
            raw
                .select("SELECT COUNT(*) FROM vod_streams WHERE name = 'A MEDIAS'")
                .first
                .values,
            [0]);
        raw.dispose();
      }
      expect(copy.listSync().where((f) => f.path.contains('-journal')), isEmpty);
    });

    test('sin sitio: sacrifica las copias viejas y, si no basta, sigue sin copia',
        () async {
      buildV18();
      final old = File(p.join(root().path, '17', 'rensi-iptv.sqlite'))
        ..createSync(recursive: true);
      var free = 1 << 40;
      expect(await snapshotBeforeUpgrade(File(path), 19, freeBytes: (_) => free),
          isNotNull);
      expect(old.existsSync(), isTrue);
      free = 60 << 20; // cabe dos veces la base, pero no el margen
      File(path).writeAsBytesSync(List.filled(12 << 20, 0), mode: FileMode.append);
      expect(await snapshotBeforeUpgrade(File(path), 19, freeBytes: (_) => free),
          isNull);
      expect(root().existsSync(), isFalse);
      await migrate();
      expect(read((d) => d.userVersion), AppDatabase.currentSchema);
    });

    test('mide el espacio libre de verdad', () {
      expect(freeBytesAt(dir.path), greaterThan(1 << 20));
      expect(freeBytesAt('/no/existe'), isNull);
    });

    test('conserva las dos últimas, y ninguna más de dos semanas', () async {
      File copyOf(int v, Duration age) =>
          File(p.join(root().path, '$v', 'rensi-iptv.sqlite'))
            ..createSync(recursive: true)
            ..setLastModifiedSync(DateTime.now().subtract(age));
      copyOf(15, const Duration(days: 1));
      copyOf(16, const Duration(days: 1));
      copyOf(17, const Duration(days: 1));
      Directory(p.join(root().path, 'partial')).createSync();
      List<String> kept() =>
          [for (final e in root().listSync()) p.basename(e.path)]..sort();
      buildV18();
      await prepareDatabaseFile(File(path), 19);
      expect(kept(), ['17', '18']);
      await migrate();
      copyOf(17, snapshotLife + const Duration(hours: 1));
      await prepareDatabaseFile(File(path), 19);
      expect(kept(), ['18']);
      // Copiada con el reloj sin poner en hora: el plazo empieza ahora.
      final odd = File(p.join(root().path, '18', 'rensi-iptv.sqlite'))
        ..setLastModifiedSync(DateTime(1970, 1, 2));
      await prepareDatabaseFile(File(path), 19);
      expect(odd.lastModifiedSync().year, DateTime.now().year);
    });

    group('restaurar', () {
      setUp(() {
        TestWidgetsFlutterBinding.ensureInitialized();
        SharedPreferences.setMockInitialValues(
            {'tema': 'oscuro', 'n': 3, 'x': 1.0, 'si': true, 'l': ['a']});
      });

      int titles() =>
          read((d) => d.select('SELECT COUNT(*) n FROM vod_streams').first['n']
              as int);

      test('vuelve a la base y las preferencias de antes, y se migra otra vez',
          () async {
        buildV18();
        await prepareDatabaseFile(File(path), 19);
        await migrate();
        read((d) => d.execute('DELETE FROM vod_streams'));
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('tema', 'claro');
        await prefs.setString('nueva', 'v19');
        await prefs.remove('l');

        final info = await preMigrationSnapshot(directory: dir);
        expect(info!.schema, 18);
        expect(info.bytes, greaterThan(0));
        expect(await restorePreMigrationSnapshot(directory: dir), isTrue);
        expect(titles(), 0, reason: 'nada cambia hasta el próximo arranque');

        // Un diario ajeno no debe aplicarse a la base restaurada.
        File('$path-journal').writeAsStringSync('resto');
        await prepareDatabaseFile(File(path), 19);
        expect(read((d) => d.userVersion), 18);
        expect(titles(), 120);
        expect(File('$path-journal').existsSync(), isFalse);
        expect(prefs.get('tema'), 'oscuro');
        expect(prefs.get('n'), 3);
        expect(prefs.get('x'), 1.0);
        expect(prefs.get('si'), true);
        expect(prefs.getStringList('l'), ['a']);
        expect(prefs.get('nueva'), 'v19');

        await migrate();
        expect(titles(), 120);
        await prepareDatabaseFile(File(path), 19);
        expect(titles(), 120, reason: 'se restaura una sola vez');
        expect(await preMigrationSnapshot(directory: dir), isNotNull,
            reason: 'la red sigue puesta');
        expect(Directory(p.join(root().path, 'sustituida')).existsSync(), isTrue);
      });

      test('un corte a mitad se termina en el siguiente arranque', () async {
        buildV18();
        await prepareDatabaseFile(File(path), 19);
        await migrate();
        await restorePreMigrationSnapshot(directory: dir);
        // La base ya se apartó, pero la copia aún no ocupa su sitio.
        File(path).renameSync(p.join(
            (Directory(p.join(root().path, 'sustituida'))..createSync()).path,
            'rensi-iptv.sqlite'));
        await prepareDatabaseFile(File(path), 19);
        expect(read((d) => d.userVersion), 18);
        expect(titles(), 120);
      });

      test('sin copia, o con la copia truncada, no toca nada', () async {
        expect(await restorePreMigrationSnapshot(directory: dir), isFalse);
        buildV18();
        await prepareDatabaseFile(File(path), 19);
        await migrate();
        expect(await restorePreMigrationSnapshot(directory: dir), isTrue);
        final copy = File(p.join(root().path, '18', 'rensi-iptv.sqlite'));
        copy.writeAsBytesSync(copy.readAsBytesSync().sublist(0, 5000));
        await prepareDatabaseFile(File(path), 19);
        expect(read((d) => d.userVersion), AppDatabase.currentSchema);
        expect(await preMigrationSnapshot(directory: dir), isNull);
        expect(await restorePreMigrationSnapshot(directory: dir), isFalse);
      });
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
      expect(read((d) => d.userVersion), AppDatabase.currentSchema);
    });
  });
}
