import 'package:drift/drift.dart';

import '../../database/database.dart';
import '../../models/content_type.dart';
import '../../models/favorite.dart';
import '../../models/watch_history.dart';
import '../../repositories/prefs/pref_key.dart';
import '../../repositories/prefs/prefs_registry.dart';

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

  Future<List<SqlRow>> read(String table, {Iterable<String>? playlists}) async {
    final ids = playlists?.toList();
    if (ids != null && ids.isEmpty) return const [];
    final where = ids == null
        ? ''
        : ' WHERE playlist_id IN (${List.filled(ids.length, '?').join(',')})';
    final rows = await db.customSelect(
      'SELECT * FROM "$table"$where',
      variables: [for (final id in ids ?? const <String>[]) Variable(id)],
    ).get();
    return [for (final r in rows) Map.of(r.data)];
  }

  /// Solo las columnas que existen, o null si a la fila le falta un dato
  /// obligatorio, trae un tipo que no toca o la app no podría leerla después.
  SqlRow? validate(String tableName, Object? raw) {
    final table = _byName[tableName];
    if (table == null || raw is! Map) return null;
    final row = <String, Object?>{};
    for (final column in table.$columns) {
      if (!raw.containsKey(column.name)) {
        if (column.requiredDuringInsert) return null;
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
        : ' WHERE playlist_id IN (${List.filled(ids.length, '?').join(',')})';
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
        final marks = List.filled(row.length, '?').join(',');
        batch.customStatement(
          'INSERT OR REPLACE INTO "$tableName" ($names) VALUES ($marks)',
          row.values.toList(),
          [TableUpdate.onTable(table, kind: UpdateKind.insert)],
        );
      }
    });
  }
}
