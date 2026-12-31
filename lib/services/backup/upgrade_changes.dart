import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:drift/drift.dart' show Variable;
import 'package:drift/native.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import '../../database/database.dart';
import '../../repositories/prefs/pref_key.dart';
import '../../repositories/prefs/prefs_registry.dart';

/// Lo que el usuario cambia en una base que no es la definitiva, y cómo se lleva
/// después a la definitiva: altas, cambios y bajas de cada tabla.
///
/// Las filas tocadas de `t` se apuntan, por su clave, en `_c_t`, dentro de la
/// propia base. No hace falta saber qué pasó con cada una: si la fila sigue
/// ahí es un alta o un cambio, y si no está, una baja.
///
/// Límite: un valor que la migración transforme (no una columna nueva, que se
/// respeta) llega tal como lo dejó la app en las filas que el usuario tocó.
abstract final class UpgradeChanges {
  static const _touched = '_c_';

  /// Listas que se traen enteras, tabla a tabla: si ya no tienen filas en el
  /// origen, se vacían.
  static const _lists = '_rensi_listas';
  static const _added = '_rensi_columnas';
  static const _meta = '_rensi_meta';

  static String _q(String name) => '"${name.replaceAll('"', '""')}"';

  /// Lo que el usuario creó, y las descargas, que son archivos de aquí.
  static Set<String> get userTables => {
        for (final t in PrefsRegistry.tables)
          if (t.scope == PrefScope.backup || t.scope == PrefScope.device) t.name,
      };

  /// Catálogo que en una lista de archivo no se puede volver a descargar.
  static Set<String> get fileTables => {
        for (final t in PrefsRegistry.tables)
          if (t.keepForFilePlaylists) t.name,
      };

  // ── Copia de trabajo ─────────────────────────────────────────────────────

  /// Las tablas tal como las crea esta versión.
  static Future<Map<String, NewTable>> newSchema() async {
    final db = AppDatabase(NativeDatabase.memory());
    try {
      final out = <String, NewTable>{};
      for (final r in await db
          .customSelect("SELECT name, sql FROM sqlite_master WHERE type = "
              "'table' AND name NOT LIKE 'sqlite_%'")
          .get()) {
        final name = r.data['name'] as String;
        out[name] = NewTable(r.data['sql'] as String, [
          for (final c
              in await db.customSelect('PRAGMA table_info(${_q(name)})').get())
            SqlColumn(c.data),
        ]);
      }
      return out;
    } finally {
      await db.close();
    }
  }

  /// Añade a [file], vacío, lo que esta versión espera, y empieza a apuntar lo
  /// que se toque. Todo o nada; se puede repetir con una versión posterior.
  static void prepareWorking(File file, Map<String, NewTable> schema, int to) {
    final db = sql.sqlite3.open(file.path);
    try {
      db.execute('BEGIN IMMEDIATE');
      _createBooks(db);
      for (final MapEntry(key: name, value: table) in schema.entries) {
        final has = {for (final c in _columns(db, name)) c.name};
        if (has.isEmpty) {
          db.execute(table.ddl);
        } else {
          for (final c in table.columns.where((c) => !has.contains(c.name))) {
            db
              ..execute('ALTER TABLE ${_q(name)} ADD COLUMN ${_q(c.name)} '
                  '${c.type}${c.required ? ' NOT NULL' : ''} '
                  'DEFAULT ${c.blank}')
              ..execute('INSERT OR IGNORE INTO $_added VALUES (?, ?)',
                  [name, c.name]);
          }
        }
        _watch(db, name);
      }
      db
        ..userVersion = to
        ..execute("INSERT OR REPLACE INTO $_meta VALUES ('lista', 1)")
        ..execute('COMMIT');
    } finally {
      db.dispose();
    }
  }

  /// [file] está completo y sirve de origen para [bringBack].
  static bool isReady(File file) => _metaOf(file, 'lista') != null;

  /// Compilación que ya intentó recoger [file] sin conseguirlo del todo.
  static int? triedBy(File file) => _metaOf(file, 'intento');

  static void setTriedBy(File file, int build) {
    final db = sql.sqlite3.open(file.path);
    try {
      _createBooks(db);
      db.execute("INSERT OR REPLACE INTO $_meta VALUES ('intento', ?)", [build]);
    } finally {
      db.dispose();
    }
  }

  static int? _metaOf(File file, String key) {
    if (!file.existsSync()) return null;
    try {
      final db = sql.sqlite3.open(file.path);
      try {
        return db
            .select('SELECT valor FROM $_meta WHERE clave = ?', [key])
            .firstOrNull?['valor'] as int?;
      } finally {
        db.dispose();
      }
    } catch (_) {
      return null;
    }
  }

  static void _createBooks(sql.Database db) => db
    ..execute('CREATE TABLE IF NOT EXISTS $_meta '
        '(clave TEXT PRIMARY KEY, valor)')
    ..execute('CREATE TABLE IF NOT EXISTS $_added '
        '(tabla TEXT, columna TEXT, PRIMARY KEY (tabla, columna))')
    ..execute('CREATE TABLE IF NOT EXISTS $_lists '
        '(tabla TEXT, id TEXT, PRIMARY KEY (tabla, id))');

  static List<SqlColumn> _columns(sql.Database db, String table) => [
        for (final r in db.select('PRAGMA table_info(${_q(table)})'))
          SqlColumn(r),
      ];

  static List<String> _createTouched(sql.Database db, String table) {
    final keys = [
      for (final c in _columns(db, table))
        if (c.isKey) _q(c.name),
    ].join(', ');
    db.execute('CREATE TABLE IF NOT EXISTS ${_q('$_touched$table')} '
        '($keys, PRIMARY KEY ($keys))');
    return keys.split(', ');
  }

  static void _watch(sql.Database db, String table) {
    final keys = _createTouched(db, table);
    final book = _q('$_touched$table');
    // Sin `OR IGNORE`: dentro de un trigger manda la política de la orden que lo
    // dispara, y un upsert lo convertiría en error.
    for (final (event, rows) in const [
      ('INSERT', ['NEW']),
      ('UPDATE', ['OLD', 'NEW']),
      ('DELETE', ['OLD']),
    ]) {
      final trigger = _q('$_touched${table}_$event');
      db
        ..execute('DROP TRIGGER IF EXISTS $trigger')
        ..execute('CREATE TRIGGER $trigger AFTER $event ON ${_q(table)} BEGIN '
            '${[
          for (final row in rows)
            'INSERT INTO $book SELECT ${keys.map((k) => '$row.$k').join(', ')} '
                'WHERE NOT EXISTS (SELECT 1 FROM $book WHERE '
                '${keys.map((k) => '$k = $row.$k').join(' AND ')});',
        ].join(' ')} END');
    }
  }

  // ── Volver al estado anterior ────────────────────────────────────────────

  /// Huella de lo que hay en [file], para saber después qué cambió.
  static Map<String, dynamic> stateOf(File file) {
    final db = sql.sqlite3.open(file.path, mode: sql.OpenMode.readOnly);
    try {
      return _stateOf(db, const {});
    } finally {
      db.dispose();
    }
  }

  static Map<String, dynamic> _stateOf(
      sql.Database db, Map<String, dynamic> columnsOf) {
    final tables = <String, dynamic>{};
    for (final name in userTables) {
      final all = _columns(db, name);
      if (all.isEmpty) continue;
      // Una columna que añada otra actualización no cuenta como cambio.
      final columns = (columnsOf[name] as List?)?.cast<String>() ??
          [for (final c in all) c.name];
      tables[name] = {
        'columns': columns,
        'rows': {
          for (final r in db.select('SELECT * FROM ${_q(name)}'))
            jsonEncode([
              for (final c in all)
                if (c.isKey) r[c.name],
            ]): crypto.sha256
                .convert(utf8.encode(jsonEncode([
                  for (final c in columns)
                    r.containsKey(c) ? r[c] : null,
                ])))
                .toString()
                .substring(0, 16),
        },
      };
    }
    final lists = <String, Map<String, dynamic>>{
      if (_columns(db, 'playlists').isNotEmpty)
        for (final r in db.select('SELECT id FROM playlists'))
          r['id'] as String: {},
    };
    for (final name in fileTables) {
      final keys = [
        for (final c in _columns(db, name))
          if (c.isKey) _q(c.name),
      ];
      if (keys.isEmpty) continue;
      for (final r in db.select('SELECT playlist_id, count(*)'
          '${keys.map((k) => ', min($k), max($k)').join()} '
          'FROM ${_q(name)} GROUP BY playlist_id')) {
        lists[r['playlist_id']]?[name] = '${r.values.skip(1).toList()}';
      }
    }
    return {'tables': tables, 'lists': lists};
  }

  /// Apunta en [file] lo que cambió desde [since] ([stateOf]).
  static void markSince(File file, Map<String, dynamic> since) {
    final db = sql.sqlite3.open(file.path);
    try {
      db.execute('BEGIN IMMEDIATE');
      _createBooks(db);
      final old = since['tables'] as Map<String, dynamic>;
      final now = _stateOf(
          db, {for (final e in old.entries) e.key: (e.value as Map)['columns']});
      for (final MapEntry(key: name, :value)
          in (now['tables'] as Map<String, dynamic>).entries) {
        final keys = _createTouched(db, name);
        final before = ((old[name] as Map?)?['rows'] as Map?) ?? const {};
        final after = (value as Map)['rows'] as Map;
        final insert = db.prepare(
            'INSERT OR IGNORE INTO ${_q('$_touched$name')} VALUES '
            '(${List.filled(keys.length, '?').join(', ')})');
        for (final key in {...before.keys, ...after.keys}) {
          if (before[key] != after[key]) {
            insert.execute((jsonDecode('$key') as List).cast<Object?>());
          }
        }
        insert.dispose();
      }

      final oldLists = since['lists'] as Map<String, dynamic>;
      final newLists = now['lists'] as Map<String, dynamic>;
      for (final table in PrefsRegistry.tables) {
        if (!_columns(db, table.name).any((c) => c.name == 'playlist_id')) {
          continue;
        }
        for (final id in {...oldLists.keys, ...newLists.keys}) {
          final gone = !newLists.containsKey(id);
          final whole = gone ||
              !userTables.contains(table.name) &&
                  (!oldLists.containsKey(id) ||
                      table.keepForFilePlaylists &&
                          jsonEncode(oldLists[id]) != jsonEncode(newLists[id]));
          if (whole) {
            _createTouched(db, table.name);
            db.execute('INSERT OR IGNORE INTO $_lists VALUES (?, ?)',
                [table.name, id]);
          }
        }
      }
      db
        ..execute("INSERT OR REPLACE INTO $_meta VALUES ('lista', 1)")
        ..execute('COMMIT');
    } finally {
      db.dispose();
    }
  }

  // ── Recoger ──────────────────────────────────────────────────────────────

  /// Lleva a [db] lo apuntado en [source] y devuelve las tablas que no se
  /// pudieron recoger. Cada tabla entra entera o no entra; lo recogido se tacha
  /// y no se repite.
  static Future<Set<String>> bringBack(AppDatabase db, File source) async {
    final failed = <String>{};
    await db.customStatement('ATTACH ? AS rensi_src', [source.path]);
    try {
      final books = await db
          .customSelect("SELECT name FROM rensi_src.sqlite_master "
              "WHERE type = 'table' AND substr(name, 1, 3) = '$_touched'")
          .get();
      for (final r in books) {
        final table = (r.data['name'] as String).substring(_touched.length);
        try {
          await db.transaction(() => _bringTable(db, table));
        } catch (_) {
          // El error de SQLite puede llevar datos: basta con saber cuál.
          failed.add(table);
        }
      }
    } finally {
      await db.customStatement('DETACH rensi_src');
    }
    return failed;
  }

  static Future<void> _bringTable(AppDatabase db, String name) async {
    final book = 'rensi_src.${_q('$_touched$name')}';
    final from = 'rensi_src.${_q(name)}';
    final to = 'main.${_q(name)}';
    final whole = "SELECT id FROM rensi_src.$_lists WHERE tabla = "
        "'${name.replaceAll("'", "''")}'";
    final pending = await db
        .customSelect('SELECT EXISTS (SELECT 1 FROM $book) '
            'OR EXISTS ($whole) AS p')
        .getSingle();
    if (pending.data['p'] == 0) return;

    Future<List<SqlColumn>> columns(String schema) async => [
          for (final r in await db
              .customSelect('PRAGMA $schema.table_info(${_q(name)})')
              .get())
            SqlColumn(r.data),
        ];
    final target = await columns('main');
    if (target.isEmpty) throw StateError('la tabla ya no existe');
    final source = {for (final c in await columns('rensi_src')) c.name: c};
    final added = {
      for (final r in await db.customSelect(
          'SELECT columna FROM rensi_src.$_added WHERE tabla = ?',
          variables: [Variable(name)]).get())
        r.data['columna'],
    };
    final keys = [
      for (final c in target)
        if (c.isKey) _q(c.name),
    ];
    String same(String a, String b) =>
        keys.map((k) => '$a.$k = $b.$k').join(' AND ');

    final values = [
      for (final c in target)
        switch (source[c.name]) {
          null => 'CASE WHEN t.rowid IS NULL THEN ${c.blank} '
              'ELSE t.${_q(c.name)} END',
          // Vacía en la copia de trabajo: vale lo que puso la migración.
          final s when added.contains(c.name) =>
            'CASE WHEN t.rowid IS NOT NULL AND s.${_q(c.name)} IS (${s.blank}) '
                'THEN t.${_q(c.name)} ELSE s.${_q(c.name)} END',
          _ => 's.${_q(c.name)}',
        },
    ].join(', ');
    final into = 'INSERT OR REPLACE INTO $to '
        '(${target.map((c) => _q(c.name)).join(', ')}) SELECT $values';

    // Bajas.
    await db.customStatement('DELETE FROM $to WHERE rowid IN ('
        'SELECT t.rowid FROM $book c JOIN $to t ON ${same('t', 'c')} '
        'WHERE NOT EXISTS (SELECT 1 FROM $from s WHERE ${same('s', 'c')}))');
    if (target.any((c) => c.name == 'playlist_id')) {
      await db.customStatement(
          'DELETE FROM $to WHERE playlist_id IN ($whole)');
      await db.customStatement('$into FROM $from s '
          'LEFT JOIN $to t ON ${same('t', 's')} WHERE s.playlist_id IN ($whole)');
    }
    // Altas y cambios.
    final only = switch (name) {
      'watch_histories' =>
        ' WHERE t.rowid IS NULL OR s.last_watched >= t.last_watched',
      // El mismo título marcado en los dos sitios no se repite en «Mi lista».
      'favorites' => ' WHERE t.rowid IS NOT NULL OR NOT EXISTS '
          '(SELECT 1 FROM $to f WHERE ${const [
            'playlist_id',
            'content_type',
            'stream_id',
            'episode_id',
            'm3u_item_id',
          ].map((c) => 'f.$c IS s.$c').join(' AND ')})',
      _ => '',
    };
    await db.customStatement('$into FROM $book c '
        'JOIN $from s ON ${same('s', 'c')} '
        'LEFT JOIN $to t ON ${same('t', 'c')}$only');

    await db.customStatement('DELETE FROM $book');
    await db.customStatement(
        'DELETE FROM rensi_src.$_lists WHERE tabla = ?', [name]);
  }

  // ── Solo lectura ─────────────────────────────────────────────────────────

  /// Órdenes que dejan ver una base de un esquema anterior con la forma de
  /// [schema] sin escribir un byte en ella: el catálogo, que puede ocupar mucho,
  /// se lee donde está y no cambia; lo demás se copia a memoria, y lo que se
  /// escriba ahí dura hasta cerrar la app.
  static List<String> readOnlyView(File file, Map<String, NewTable> schema) {
    final db = sql.sqlite3.open(_readOnlyUri(file),
        mode: sql.OpenMode.readOnly, uri: true);
    try {
      return [
        'PRAGMA temp_store = MEMORY',
        for (final MapEntry(key: name, value: table) in schema.entries)
          ..._viewOf(name, table, {for (final c in _columns(db, name)) c.name}),
      ];
    } finally {
      db.dispose();
    }
  }

  /// Las demás van a memoria: abrir una serie guarda su ficha y la vuelve a leer.
  static const _readInPlace = {
    'categories',
    'live_streams',
    'vod_streams',
    'series_streams',
    'm3u_items',
    'm3u_series',
    'm3u_episodes',
    'epg_programs',
  };

  static Iterable<String> _viewOf(
      String name, NewTable table, Set<String> has) sync* {
    final select = 'SELECT ${table.columns.map((c) => has.contains(c.name) ? _q(c.name) : '${c.blank} AS ${_q(c.name)}').join(', ')}';
    if (has.isEmpty || !_readInPlace.contains(name)) {
      yield table.ddl
          .replaceFirst(RegExp('^CREATE TABLE ', caseSensitive: false),
              'CREATE TEMP TABLE ');
      if (has.isNotEmpty) {
        yield 'INSERT INTO temp.${_q(name)} '
            '(${table.columns.map((c) => _q(c.name)).join(', ')}) '
            '$select FROM main.${_q(name)}';
      }
      return;
    }
    yield 'CREATE TEMP VIEW ${_q(name)} AS '
        '$select, rowid AS rowid FROM main.${_q(name)}';
    for (final event in const ['INSERT', 'UPDATE', 'DELETE']) {
      yield 'CREATE TEMP TRIGGER ${_q('${name}_$event')} INSTEAD OF $event '
          'ON temp.${_q(name)} BEGIN SELECT 1; END';
    }
  }

  static String _readOnlyUri(File file) {
    // `immutable` evita crear auxiliares, que sin espacio fallaría; con cambios
    // aún en el `-wal` no los vería.
    final wal = File('${file.path}-wal');
    final clean = !wal.existsSync() || wal.lengthSync() == 0;
    return Uri.file(file.path).replace(queryParameters: {
      'mode': 'ro',
      if (clean) 'immutable': '1',
    }).toString();
  }

  /// Abre [file] en el isolate donde se llame.
  static NativeDatabase openReadOnly(File file, List<String> view) {
    final db = sql.sqlite3.open(_readOnlyUri(file),
        mode: sql.OpenMode.readOnly, uri: true);
    try {
      view.forEach(db.execute);
    } catch (_) {
      db.dispose();
      rethrow;
    }
    return NativeDatabase.opened(db, enableMigrations: false);
  }
}

class NewTable {
  const NewTable(this.ddl, this.columns);
  final String ddl;
  final List<SqlColumn> columns;
}

/// Una fila de `PRAGMA table_info`.
class SqlColumn {
  SqlColumn(Map<String, dynamic> row)
      : name = row['name'] as String,
        type = row['type'] as String,
        required = row['notnull'] == 1,
        isKey = (row['pk'] as int) > 0,
        _default = row['dflt_value'] as String?;

  final String name;
  final String type;
  final bool required;
  final bool isKey;
  final String? _default;

  /// Su valor por defecto o, si es obligatoria y no lo tiene, el vacío de su
  /// tipo. Como expresión SQL.
  String get blank =>
      _default ??
      (!required
          ? 'NULL'
          : type.toUpperCase().contains('TEXT')
              ? "''"
              : '0');
}
