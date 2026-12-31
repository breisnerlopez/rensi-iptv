import 'package:drift/drift.dart';

import '../../database/database.dart';
import '../../models/content_type.dart';
import '../../models/favorite.dart';
import '../../models/watch_history.dart';
import '../../repositories/prefs/pref_key.dart';
import '../../repositories/prefs/prefs_registry.dart';
import '../../utils/resume_position.dart';
import '../../utils/source_privacy.dart';
import 'backup_format.dart';

typedef SqlRow = Map<String, Object?>;

/// Lee y escribe tablas enteras por su nombre SQL y sus columnas reales, así
/// que una columna nueva viaja sola y una que ya no existe se ignora.
class BackupTables {
  BackupTables(this.db);
  final AppDatabase db;

  late final Map<String, TableInfo<Table, dynamic>> _byName = {
    for (final t in db.allTables) t.actualTableName: t,
  };

  /// Tablas que viajan enteras. `playlists` va aparte, con sus credenciales.
  Iterable<String> get travelling => PrefsRegistry.tables
      .where((t) =>
          t.scope == PrefScope.backup &&
          t.name != 'playlists' &&
          _byName.containsKey(t.name))
      .map((t) => t.name);

  /// Catálogo de las listas cargadas desde un archivo.
  Iterable<String> get filePlaylistTables => PrefsRegistry.tables
      .where((t) => t.keepForFilePlaylists && _byName.containsKey(t.name))
      .map((t) => t.name);

  /// Filas por trozo: ~200 kB de JSON con el catálogo más ancho.
  static const pageSize = 500;

  Future<List<SqlRow>> read(String table) async =>
      [await for (final page in pages(table)) ...page.rows];

  /// La tabla entera, o solo las filas de [playlists], por trozos. Avanza por
  /// `rowid`, así que lo que otra parte de la app escriba entre dos trozos no
  /// repite ni salta filas.
  Stream<RowPage> pages(String table, {List<String>? playlists}) async* {
    if (playlists != null && playlists.isEmpty) return;
    final only = playlists == null
        ? ''
        : ' AND playlist_id IN (${_marks(playlists.length)})';
    var last = -1;
    while (true) {
      final rows = await db.customSelect(
        'SELECT rowid AS _rowid_, * FROM "$table" WHERE rowid > ?$only '
        'ORDER BY rowid LIMIT $pageSize',
        variables: [Variable(last), for (final id in playlists ?? const []) Variable<String>(id)],
      ).get();
      // Vacía también se dice: al reemplazar, hay que vaciarla.
      if (rows.isEmpty) {
        if (last < 0) yield (table: table, rows: const []);
        return;
      }
      last = rows.last.data['_rowid_'] as int;
      yield (
        table: table,
        rows: [for (final r in rows) Map.of(r.data)..remove('_rowid_')],
      );
      if (rows.length < pageSize) return;
    }
  }

  /// Identificadores que en una lista M3U son la dirección del vídeo.
  static const _ids = {'stream_id', 'episode_id'};
  static const _titles = {'title', 'name'};

  /// [row] tal como puede salir sin cifrar ([SourcePrivacy]), o null si no se
  /// entiende sin una de sus direcciones.
  SqlRow? withoutAddresses(String table, SqlRow row) {
    final out = Map.of(row);
    for (final column in _byName[table]!.$columns) {
      final name = column.name, value = row[name];
      if (value is! String) continue;
      if (name == 'image_path') {
        out[name] = SourcePrivacy.image(value);
      } else if (table == 'favorites' && _ids.contains(name)) {
        out[name] = SourcePrivacy.reference(value);
      } else if (SourcePrivacy.hasAddress(value)) {
        if (_titles.contains(name)) {
          out[name] = '';
        } else if (column.$nullable) {
          out[name] = null;
        } else {
          return null;
        }
      }
    }
    return out;
  }

  static String _marks(int count) => List.filled(count, '?').join(',');

  /// Solo las columnas que existen, o null si a la fila le falta parte de su
  /// clave, trae un tipo que no toca o la app no podría leerla después.
  ///
  /// Una columna obligatoria que la copia no conocía (la añadió una versión
  /// posterior) se rellena con el vacío de su tipo: mejor un dato vacío que
  /// tirar el historial entero de una copia antigua. [known] son las columnas
  /// que traen las filas de esa tabla en la copia: si otras filas sí la tienen,
  /// la que no la trae está dañada.
  SqlRow? validate(String tableName, Object? raw, {Set<String>? known}) {
    final table = _byName[tableName];
    if (table == null || raw is! Map) return null;
    final row = <String, Object?>{};
    for (final column in table.$columns) {
      if (!raw.containsKey(column.name)) {
        if (!column.requiredDuringInsert) continue;
        final blank = _blankFor(column);
        if (known == null ||
            known.contains(column.name) ||
            table.$primaryKey.contains(column) ||
            blank == null) {
          return null;
        }
        row[column.name] = blank;
        continue;
      }
      final value = raw[column.name];
      final ok = value == null
          ? column.$nullable
          : switch (column.type) {
              DriftSqlType.string => value is String,
              DriftSqlType.int || DriftSqlType.dateTime => value is int,
              DriftSqlType.bool => value == 0 || value == 1,
              DriftSqlType.double => value is num,
              _ => false,
            };
      if (!ok) return null;
      if (column.name == 'content_type' &&
          value is int &&
          (value < 0 || value >= ContentType.values.length)) {
        return null;
      }
      row[column.name] = value;
    }
    try {
      // Pasa por los conversores: un valor que no entienden haría fallar cada
      // lectura de la tabla a partir de entonces. Las columnas ausentes las
      // rellena la base de datos, así que solo se prueba la fila entera.
      if (row.length == table.$columns.length) table.map(row);
    } catch (_) {
      return null;
    }
    return row;
  }

  static Object? _blankFor(GeneratedColumn<Object> column) =>
      switch (column.type) {
        DriftSqlType.string => '',
        DriftSqlType.int || DriftSqlType.dateTime || DriftSqlType.bool => 0,
        DriftSqlType.double => 0.0,
        _ => null,
      };

  /// Filas de una copia de formato 1, que iban con la forma de los modelos.
  SqlRow? fromV1(String tableName, Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    try {
      final Insertable<dynamic> companion = tableName == 'favorites'
          ? Favorite.fromJson(raw).toRestoreCompanion()
          : WatchHistory.fromJson(raw).toDriftCompanion();
      final row = companion.toColumns(true).map((name, expression) => MapEntry(
            name,
            db.typeMapping
                .mapToSqlVariable((expression as Variable<Object>).value),
          ));
      return validate(tableName, row);
    } catch (_) {
      return null;
    }
  }

  /// Clave primaria de una fila, para saber si ya existe aquí.
  String keyOf(String tableName, SqlRow row) => _byName[tableName]!
      .$primaryKey
      .map((c) => '${row[c.name]}')
      .join('\u0000');

  Future<void> deleteAll(String table, {Iterable<String>? playlists}) async {
    final ids = playlists?.toList();
    final where = ids == null
        ? ''
        : ' WHERE playlist_id IN (${_marks(ids.length)})';
    await db.customUpdate(
      'DELETE FROM "$table"$where',
      variables: [for (final id in ids ?? const <String>[]) Variable(id)],
      updates: {_byName[table]!},
      updateKind: UpdateKind.delete,
    );
  }

  Future<void> insert(String tableName, List<SqlRow> rows) async {
    if (rows.isEmpty) return;
    final table = _byName[tableName]!;
    await db.batch((batch) {
      for (final row in rows) {
        final names = row.keys.map((k) => '"$k"').join(',');
        final marks = _marks(row.length);
        batch.customStatement(
          'INSERT OR REPLACE INTO "$tableName" ($names) VALUES ($marks)',
          row.values.toList(),
          [TableUpdate.onTable(table, kind: UpdateKind.insert)],
        );
      }
    });
  }

  /// Combina [incoming] con lo que ya hay y devuelve cuántas filas entraron.
  /// Si una fila existe en los dos sitios queda la de aquí con [keepLocal] y la
  /// que llega sin él. En el historial, [newerHistoryWins] deja la vista más
  /// tarde: lo visto después de hacer la copia no retrocede. La marca de visto va
  /// aparte: al combinar queda la más reciente de las dos, sea cual sea la fila.
  /// Una copia sin cifrar ([open]) no lleva direcciones: valen las que ya haya
  /// aquí.
  Future<int> merge(
    String name,
    List<SqlRow> incoming, {
    required bool keepLocal,
    required bool newerHistoryWins,
    bool open = false,
  }) async {
    final byDate = newerHistoryWins && name == 'watch_histories';
    int date(SqlRow row) => row['last_watched'] as int? ?? 0;

    final seen = byDate && !keepLocal;
    final marks = <String, int>{};
    final keys = <String, int>{};
    final favorites = <String>{};
    final here = <String, SqlRow>{};
    for (final row in await read(name)) {
      if (open) here[keyOf(name, row)] = row;
      keys[keyOf(name, row)] = byDate ? date(row) : 0;
      if (seen) {
        if (_seenAt(row) case final at?) marks[keyOf(name, row)] = at;
      }
      if (name == 'favorites') favorites.add(_favoriteTarget(row));
    }
    final rows = <SqlRow>[];
    for (final raw in incoming) {
      final local = keys[keyOf(name, raw)];
      final enters = local == null
          // El mismo título marcado aquí y en el otro aparato tiene dos ids
          // distintos: no se repite en «Mi lista».
          ? name != 'favorites' || !favorites.contains(_favoriteTarget(raw))
          : byDate
              ? (keepLocal ? date(raw) > local : date(raw) >= local)
              : !keepLocal;
      final row = _filled(raw, here[keyOf(name, raw)]);
      if (seen && local != null) {
        final mine = marks[keyOf(name, row)];
        final theirs = _seenAt(raw);
        final at = mine == null || (theirs != null && theirs > mine)
            ? theirs
            : mine;
        if (enters) {
          rows.add({...row, 'watched_at': at});
        } else if (at != null && at != mine) {
          await db.customUpdate(
            'UPDATE watch_histories SET watched_at = ? '
            'WHERE playlist_id = ? AND stream_id = ?',
            variables: [
              Variable(at),
              Variable(row['playlist_id']),
              Variable(row['stream_id']),
            ],
            updates: {db.watchHistories},
            updateKind: UpdateKind.update,
          );
        }
        continue;
      }
      if (enters) rows.add(row);
    }
    await insert(name, rows);
    return rows.length;
  }

  /// [row] con lo que la copia no trae (vacío o solo la huella) tomado de [mine].
  static SqlRow _filled(SqlRow row, SqlRow? mine) => mine == null
      ? row
      : {
          for (final e in row.entries)
            e.key: e.value == null ||
                    (e.value is String &&
                        SourcePrivacy.isReference(e.value as String))
                ? mine[e.key] ?? e.value
                : e.value,
        };

  /// Cuándo se vio: la marca o, en filas anteriores al esquema 20, la fecha de lo
  /// que está terminado por su posición.
  static int? _seenAt(SqlRow row) =>
      row['watched_at'] as int? ??
      (isFinished(row['watch_duration'] as int? ?? 0,
              row['total_duration'] as int? ?? 0)
          ? row['last_watched'] as int?
          : null);

  static String _favoriteTarget(SqlRow row) => [
        for (final c in const [
          'playlist_id',
          'content_type',
          'stream_id',
          'episode_id',
          'm3u_item_id',
        ])
          '${row[c]}',
      ].join('\u0000');
}
