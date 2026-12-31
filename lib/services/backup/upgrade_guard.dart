import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Migrator, QueryExecutor;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart' as sql;
import 'package:sqlite3_flutter_libs/sqlite3_flutter_libs.dart';

import '../../database/database.dart';
import '../../repositories/prefs/copia_prefs.dart';
import '../../repositories/prefs/pref_key.dart';
import '../../repositories/prefs/prefs_registry.dart';
import '../../utils/credential_scrubber.dart';
import '../playlist_service.dart';
import '../service_locator.dart';
import 'backup_tables.dart';
import 'restore_hooks.dart';

/// La actualización de la base de datos falló.
class UpgradeFailure {
  const UpgradeFailure({
    required this.from,
    required this.to,
    required this.error,
  });

  final int from;
  final int to;

  /// Sin credenciales: se puede enseñar y enviar.
  final String error;
}

/// Estado guardado antes de una actualización.
typedef PreUpgradeState = ({int schema, DateTime date});

/// Red para las actualizaciones que cambian la base de datos (plan §5.4).
///
/// La copia de la base la hace `AppDatabase` al abrirse, en
/// `pre-upgrade/<esquema>/` (`pre_upgrade_snapshot.dart`, que también sabe
/// reponerla, pero perdiendo lo hecho desde entonces). Aquí está lo demás, siempre ANTES de abrirla:
///
/// * los ajustes de ese momento, en `upgrade/before-<esquema>.json`;
/// * volver a ese estado, pedido desde la pantalla de copias o por una versión
///   de retroceso (`--dart-define=RESTORE_PRE_UPGRADE=<compilación>`), sin
///   perder lo visto y marcado desde entonces;
/// * si la migración falla, abrir en **modo solo lectura**: los datos
///   originales no se tocan y la app trabaja sobre una copia provisional. Se ve
///   y se reproduce con normalidad; lo que se vea o marque se recoge cuando una
///   versión posterior consigue actualizar.
abstract final class UpgradeGuard {
  static const _dbName = 'rensi-iptv.sqlite';
  static const _restorePreUpgrade =
      int.fromEnvironment('RESTORE_PRE_UPGRADE');

  /// No nulo mientras la app trabaja en modo solo lectura.
  static final failure = ValueNotifier<UpgradeFailure?>(null);

  /// Cómo se abre la copia provisional.
  @visibleForTesting
  static QueryExecutor Function(File file) debugOpen =
      NativeDatabase.createInBackground;

  static Future<Directory> _support() => getApplicationSupportDirectory();

  static Future<File> _file(String path) async =>
      File('${(await _support()).path}/$path');

  static Future<File> _state(String name) async {
    final file = await _file('upgrade/$name');
    await file.parent.create(recursive: true);
    return file;
  }

  static Future<File> _snapshot(int schema) =>
      _file('pre-upgrade/$schema/$_dbName');

  // ── Arranque ─────────────────────────────────────────────────────────────

  /// Se llama una vez, con [AppDatabase] registrada y sin abrir.
  static Future<void> onAppStart({
    int restorePreUpgrade = _restorePreUpgrade,
    int? build,
  }) async {
    if (Platform.isAndroid) {
      await applyWorkaroundToOpenSqlite3OnOldAndroidVersions();
    }
    final db = await _file(_dbName);
    final current = getIt<AppDatabase>().schemaVersion;
    final thisBuild = build ?? await _build();

    final request = await _state('request');
    var target = await request.exists()
        ? int.tryParse(await request.readAsString())
        : null;
    if (target == null &&
        restorePreUpgrade > 0 &&
        await upgradeRolledBackBy.read() != thisBuild) {
      target = await _schemaOfBuild(restorePreUpgrade, current);
      if (target != null) await request.writeAsString('$target', flush: true);
    }
    if (target != null) {
      try {
        await _rollBack(target, db);
      } catch (e) {
        // Sin sitio para la copia: la base de ahora sigue en su lugar.
        debugPrint('UpgradeGuard: no se pudo volver: ${scrubCredentials(e)}');
      }
    }
    if (await request.exists()) await request.delete();
    if (restorePreUpgrade > 0) await upgradeRolledBackBy.write(thisBuild);

    final from = _schemaOf(db);
    final upgrading = from != null && from > 0 && from < current;
    if (upgrading) await _saveSettings(from, thisBuild);

    final rescued = await _state('rescued.json');
    final provisional = await _state('provisional.sqlite');
    if (upgrading || await rescued.exists() || await provisional.exists()) {
      try {
        await getIt<AppDatabase>().customSelect('SELECT 1').get();
      } catch (e) {
        await _openProvisional(db, provisional, from ?? 0, e);
        return;
      }
      if (await provisional.exists()) {
        await _bringBack(_rowsOf(provisional));
        await _deleteDatabase(provisional);
      }
      if (await rescued.exists()) {
        await _bringBack(jsonDecode(await rescued.readAsString()) as Map);
        await rescued.delete();
      }
    }
    await upgradeLastBuild.write(thisBuild);
    await _forgetSettings();
  }

  static Future<int> _build() async {
    try {
      return int.parse((await PackageInfo.fromPlatform()).buildNumber);
    } catch (_) {
      return 0;
    }
  }

  /// `user_version` de [file], o null si no es una base legible.
  static int? _schemaOf(File file) {
    if (!file.existsSync()) return null;
    try {
      final db = sql.sqlite3.open(file.path);
      try {
        return db.userVersion;
      } finally {
        db.dispose();
      }
    } catch (_) {
      return null;
    }
  }

  // ── Ajustes de antes ─────────────────────────────────────────────────────

  static Future<void> _saveSettings(int schema, int build) async {
    try {
      final file = await _state('before-$schema.json');
      // Un segundo intento con la misma versión ya no es «antes».
      if (await file.exists() && await upgradeLastBuild.read() == build) return;
      final prefs = await SharedPreferences.getInstance();
      final secrets = await SecretPref.storage.readAll();
      await _writeWhole(file, jsonEncode({
        'build': await upgradeLastBuild.read(),
        'at': DateTime.now().millisecondsSinceEpoch,
        'prefs': {
          for (final name in prefs.getKeys())
            if (_travels(name)) name: prefs.get(name),
        },
        'secrets': {
          for (final e in secrets.entries)
            if (_ownSecret(e.key)) e.key: e.value,
        },
      }));
    } catch (e) {
      debugPrint('UpgradeGuard: sin copia de ajustes: ${scrubCredentials(e)}');
    }
  }

  /// Los ajustes de antes no sobreviven a la copia de la base que acompañan
  /// (caduca a los pocos días): llevan credenciales.
  static Future<void> _forgetSettings() async {
    final kept = await _snapshots();
    final dir = (await _state('request')).parent;
    await for (final file in dir.list()) {
      final schema = RegExp(r'/before-(\d+)\.json$').firstMatch(file.path)?[1];
      if (schema != null && !kept.contains(int.parse(schema))) {
        await file.delete();
      }
    }
  }

  static bool _travels(String name) =>
      PrefsRegistry.find(name)?.scope.travels ?? false;

  static bool _ownSecret(String name) =>
      name.startsWith('playlist.') ||
      (PrefsRegistry.findSecret(name)?.scope.travels ?? false);

  static Future<Map<String, dynamic>?> _settingsBefore(int schema) async {
    try {
      final file = await _state('before-$schema.json');
      return jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  static Future<void> _writeWhole(File file, String text) async {
    final draft = File('${file.path}.tmp');
    await draft.writeAsString(text, flush: true);
    await draft.rename(file.path);
  }

  // ── Volver atrás ─────────────────────────────────────────────────────────

  /// El estado al que se puede volver, o null. Solo cuenta si es anterior al
  /// esquema de esta versión.
  static Future<PreUpgradeState?> available() async {
    try {
      final all = (await _snapshots())
          .where((s) => s < getIt<AppDatabase>().schemaVersion);
      if (all.isEmpty) return null;
      final schema = all.first;
      final at = (await _settingsBefore(schema))?['at'];
      return (
        schema: schema,
        date: at is int
            ? DateTime.fromMillisecondsSinceEpoch(at)
            : await (await _snapshot(schema)).lastModified(),
      );
    } catch (_) {
      return null;
    }
  }

  /// Esquemas con instantánea, del más nuevo al más antiguo.
  static Future<List<int>> _snapshots() async {
    final root = Directory('${(await _support()).path}/pre-upgrade');
    if (!await root.exists()) return const [];
    final out = <int>[];
    await for (final entry in root.list()) {
      final schema = int.tryParse(entry.path.split('/').last);
      if (schema != null && await (await _snapshot(schema)).exists()) {
        out.add(schema);
      }
    }
    return out..sort((a, b) => b.compareTo(a));
  }

  static Future<int?> _schemaOfBuild(int build, int current) async {
    final all = (await _snapshots()).where((s) => s <= current).toList();
    for (final schema in all) {
      if ((await _settingsBefore(schema))?['build'] == build) return schema;
    }
    // El módulo que anota la compilación llegó con la propia actualización.
    return all.contains(build) ? build : all.firstOrNull;
  }

  /// Deja pedido volver a [state]. Se hace al abrir la app: la base de datos no
  /// se puede sustituir mientras está en uso. Quien llama la cierra.
  static Future<void> request(PreUpgradeState state) async =>
      _writeWhole(await _state('request'), '${state.schema}');

  /// Se puede repetir desde el principio si la app muere a mitad.
  static Future<void> _rollBack(int schema, File db) async {
    final snapshot = await _snapshot(schema);
    if (!await snapshot.exists()) return;
    final rescued = await _state('rescued.json');
    if (!await rescued.exists() && await db.exists()) {
      Map<String, List<SqlRow>> rows;
      try {
        rows = _rowsOf(db);
      } catch (e) {
        debugPrint('UpgradeGuard: base ilegible: ${scrubCredentials(e)}');
        rows = const {};
      }
      await _writeWhole(rescued, jsonEncode(rows));
    }
    await _putDatabase(snapshot, db);

    final before = await _settingsBefore(schema);
    if (before != null) {
      final prefs = await SharedPreferences.getInstance();
      final old = before['prefs'] as Map<String, dynamic>;
      for (final name in prefs.getKeys().toList()) {
        if (_travels(name) && !old.containsKey(name)) await prefs.remove(name);
      }
      for (final e in old.entries) {
        final value = PrefsRegistry.find(e.key)?.coerce(e.value);
        if (value != null) await PrefKey.writeRaw(prefs, e.key, value);
      }
      // Solo los que falten: una sesión renovada desde entonces vale más que la
      // de antes, que ya no sirve.
      final now = Map.of(await SecretPref.storage.readAll());
      for (final e in (before['secrets'] as Map<String, dynamic>).entries) {
        if ((now[e.key] ?? '').isEmpty) {
          await SecretPref.storage.write(key: e.key, value: '${e.value}');
        }
      }
    }
    PlaylistService.invalidateCache();
    await RestoreHooks.markRestored();
  }

  static const _companions = ['-wal', '-shm', '-journal'];

  /// Sustituye [db] por una copia de [source], con lo que tuviera en su `-wal`.
  static Future<void> _putDatabase(File source, File db) async {
    final draft = File('${db.path}.new');
    await source.copy(draft.path);
    for (final suffix in _companions) {
      final file = File('${db.path}$suffix');
      if (await file.exists()) await file.delete();
    }
    await draft.rename(db.path);
    final wal = File('${source.path}-wal');
    if (await wal.exists()) await wal.copy('${db.path}-wal');
  }

  static Future<void> _deleteDatabase(File db) async {
    for (final suffix in ['', ..._companions]) {
      final file = File('${db.path}$suffix');
      if (await file.exists()) await file.delete();
    }
  }

  /// Las filas que son del usuario en una base de cualquier esquema.
  static Map<String, List<SqlRow>> _rowsOf(File file) {
    final db = sql.sqlite3.open(file.path);
    try {
      final existing = {
        for (final r in db.select(
            "SELECT name FROM sqlite_master WHERE type = 'table'"))
          r['name'],
      };
      return {
        for (final t in PrefsRegistry.tables)
          if (t.scope == PrefScope.backup && existing.contains(t.name))
            t.name: [
              for (final row in db.select('SELECT * FROM "${t.name}"'))
                Map<String, Object?>.of(row),
            ],
      };
    } finally {
      db.dispose();
    }
  }

  /// Añade lo que falte y, en el historial, lo visto más tarde.
  static Future<void> _bringBack(Map<dynamic, dynamic> tables) async {
    final db = getIt<AppDatabase>();
    final target = BackupTables(db);
    final known = {for (final t in db.allTables) t.actualTableName};
    await db.transaction(() async {
      for (final entry in tables.entries) {
        final name = '${entry.key}';
        final raw = entry.value;
        if (!known.contains(name) || raw is! List) continue;
        final columns = {
          for (final r in raw)
            if (r is Map) ...r.keys.whereType<String>(),
        };
        await target.merge(name, [
          for (final r in raw)
            if (target.validate(name, r, known: columns) case final row?) row,
        ], keepLocal: true, newerHistoryWins: true);
      }
    });
    PlaylistService.invalidateCache();
  }

  // ── Modo solo lectura ────────────────────────────────────────────────────

  static Future<void> _openProvisional(
    File db,
    File provisional,
    int from,
    Object error,
  ) async {
    final broken = getIt<AppDatabase>();
    final to = broken.schemaVersion;
    debugPrint('UpgradeGuard: $from → $to: ${scrubCredentials(error)}');
    try {
      await broken.close();
    } catch (_) {/* no llegó a abrirse */}

    try {
      final snapshot = await _snapshot(from);
      if (await snapshot.exists()) await _putDatabase(snapshot, db);
    } catch (e) {
      // La migración va en una transacción: la base sigue siendo la de antes.
      debugPrint('UpgradeGuard: sin reponer: ${scrubCredentials(e)}');
    }

    AppDatabase? open;
    try {
      if (!await provisional.exists()) await _putDatabase(db, provisional);
      // Se da por actualizada y se le añade, vacío, lo que esta versión espera.
      final raw = sql.sqlite3.open(provisional.path);
      try {
        raw.userVersion = to;
      } finally {
        raw.dispose();
      }
      open = AppDatabase(debugOpen(provisional));
      final migrator = Migrator(open);
      for (final table in open.allTables) {
        final columns = {
          for (final r in await open
              .customSelect('PRAGMA table_info("${table.actualTableName}")')
              .get())
            r.data['name'],
        };
        if (columns.isEmpty) {
          await migrator.createTable(table);
          continue;
        }
        for (final column in table.$columns) {
          if (!columns.contains(column.name)) {
            await migrator.addColumn(table, column);
          }
        }
      }
    } catch (e) {
      debugPrint('UpgradeGuard: sin modo de lectura: ${scrubCredentials(e)}');
      await open?.close();
      open = null;
    }
    await getIt.unregister<AppDatabase>();
    getIt.registerSingleton<AppDatabase>(open ?? AppDatabase());
    PlaylistService.invalidateCache();
    failure.value = UpgradeFailure(
      from: from,
      to: to,
      // Los parámetros de la consulta son datos del usuario.
      error: scrubCredentials('$error'.split(RegExp(r',?\s*parameters:')).first),
    );
  }
}
