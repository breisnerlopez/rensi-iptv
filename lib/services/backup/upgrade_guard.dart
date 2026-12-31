import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/isolate.dart';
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
import 'restore_hooks.dart';
import 'upgrade_changes.dart';

/// Con qué trabaja la app mientras la actualización no sale bien.
enum UpgradeMode {
  /// Una copia: todo funciona y lo que se haga se recoge después.
  provisional,

  /// No hubo sitio para la copia: se ve todo, pero nada de lo que se haga queda.
  readOnly,

  /// Ni siquiera se pueden leer los datos. No se ha borrado nada.
  unavailable,
}

/// La actualización de la base de datos falló.
class UpgradeFailure {
  const UpgradeFailure({
    required this.from,
    required this.to,
    required this.error,
    this.mode = UpgradeMode.provisional,
  });

  final int from;
  final int to;

  final UpgradeMode mode;

  /// Sin credenciales: se puede enseñar y enviar.
  final String error;
}

/// Estado guardado antes de una actualización.
typedef PreUpgradeState = ({int schema, DateTime date});

/// Red para las actualizaciones que cambian la base de datos (plan §5.4).
///
/// La copia de la base la hace `AppDatabase` al abrirse, en
/// `pre-upgrade/<esquema>/` (`pre_upgrade_snapshot.dart`). Aquí está lo demás,
/// siempre ANTES de abrirla:
///
/// * los ajustes de ese momento, en `upgrade/before-<esquema>.json`;
/// * volver a ese estado, pedido desde la pantalla de copias o por una versión
///   de retroceso (`--dart-define=RESTORE_PRE_UPGRADE=<compilación>`), sin
///   perder lo hecho desde entonces;
/// * si la migración falla, los datos originales no se tocan y la app trabaja
///   sobre una copia provisional ([UpgradeMode]); lo que se haga en ella se
///   lleva a la definitiva cuando una versión posterior consigue actualizar.
///
/// `restorePreMigrationSnapshot()`, de `pre_upgrade_snapshot.dart`, hace la
/// misma vuelta atrás pero tira todo lo hecho desde la actualización y no repone
/// las cuentas. **No enlazarla desde la interfaz**: la vía que se ofrece es
/// Ajustes → Copia de seguridad → «Restaurar el estado anterior a la
/// actualización», que usa [request].
abstract final class UpgradeGuard {
  static const _dbName = 'rensi-iptv.sqlite';
  static const _restorePreUpgrade =
      int.fromEnvironment('RESTORE_PRE_UPGRADE');

  /// No nulo mientras la app trabaja en modo solo lectura.
  static final failure = ValueNotifier<UpgradeFailure?>(null);

  /// Tablas con cambios que no se pudieron conservar en este arranque.
  static final notKept = ValueNotifier<Set<String>>(const {});

  /// Se pidió volver al estado anterior y no se pudo: todo sigue igual.
  static bool rollbackFailed = false;

  /// Lanza si lo que se cambie ahora no va a quedar. Para lo que además toca
  /// datos de fuera de la base (credenciales, archivos) y la dejaría coja.
  static void ensureWritable() {
    final mode = failure.value?.mode;
    if (mode != null && mode != UpgradeMode.provisional) {
      throw StateError('datos en modo de solo lectura');
    }
  }

  /// Dónde se abre la base de solo lectura.
  @visibleForTesting
  static Future<QueryExecutor> Function(DatabaseConnection Function() open)
      debugSpawn = _spawn;

  static Future<QueryExecutor> _spawn(
          DatabaseConnection Function() open) async =>
      (await DriftIsolate.spawn(open)).connect(singleClientMode: true);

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
    try {
      await _start(restorePreUpgrade, build);
    } catch (e) {
      // Sin sitio ni para la carpeta: actualizar así, sin red y sin decirlo,
      // sería lo peor. Se trata como cualquier otra falta de espacio.
      final db = await _file(_dbName);
      final from = _schemaOf(db) ?? 0;
      if (failure.value != null ||
          from <= 0 ||
          from >= getIt<AppDatabase>().schemaVersion) {
        rethrow;
      }
      await _openWithoutUpgrading(
          db, await _file('upgrade/provisional.sqlite'), from, e,
          untouched: true);
    }
  }

  static Future<void> _start(int restorePreUpgrade, int? build) async {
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
        // Sin sitio, o copia ilegible: la base de ahora sigue en su lugar.
        rollbackFailed = true;
        debugPrint('UpgradeGuard: no se pudo volver: ${scrubCredentials(e)}');
      }
    }
    if (await request.exists()) await request.delete();
    if (restorePreUpgrade > 0) await upgradeRolledBackBy.write(thisBuild);

    final from = _schemaOf(db);
    final upgrading = from != null && from > 0 && from < current;
    if (upgrading) await _saveSettings(from, thisBuild);

    final rescued = await _state('rescued.sqlite');
    final provisional = await _state('provisional.sqlite');
    final sources = [...await _leftovers(), rescued, provisional];
    if (upgrading || sources.any((f) => f.existsSync())) {
      final header = _headerOf(db);
      try {
        await getIt<AppDatabase>().customSelect('SELECT 1').get();
      } catch (e) {
        await _openWithoutUpgrading(db, provisional, from ?? 0, e,
            untouched: _schemaOf(db) == from && _headerOf(db) == header);
        return;
      }
      if (upgrading) await _saveState(from, db);
      for (final source in sources) {
        if (source.existsSync()) await _collect(source, thisBuild);
      }
      PlaylistService.invalidateCache();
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

  /// El contador de cambios de SQLite va en los primeros 100 bytes: si no se ha
  /// movido, una migración fallida no dejó nada escrito.
  static String? _headerOf(File db) {
    try {
      final file = db.openSync();
      try {
        final wal = File('${db.path}-wal');
        return '${file.readSync(100)} '
            '${wal.existsSync() ? wal.lengthSync() : 0}';
      } finally {
        file.closeSync();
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

  /// Cómo quedaron los datos nada más actualizar. Al volver atrás permite
  /// distinguir lo que borró el usuario de lo que perdió la actualización.
  static Future<void> _saveState(int schema, File db) async {
    try {
      final file = await _state('after-$schema.json');
      if (await file.exists()) await file.delete();
      if (!await (await _snapshot(schema)).exists()) return;
      await _writeWhole(file, jsonEncode(UpgradeChanges.stateOf(db)));
    } catch (e) {
      debugPrint('UpgradeGuard: sin huella: ${scrubCredentials(e)}');
    }
  }

  /// Los ajustes de antes no sobreviven a la copia de la base que acompañan
  /// (caduca a los pocos días): llevan credenciales.
  static Future<void> _forgetSettings() async {
    final kept = await _snapshots();
    final dir = (await _state('request')).parent;
    await for (final file in dir.list()) {
      final schema = RegExp(r'/(?:before|after)-(\d+)\.json$')
          .firstMatch(file.path)?[1];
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

  static Future<Map<String, dynamic>?> _settingsBefore(int schema) =>
      _read('before-$schema.json');

  static Future<Map<String, dynamic>?> _read(String name) async {
    try {
      final file = await _state(name);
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
    // Primero lo que puede fallar: hasta aquí no se ha tocado nada.
    final draft = await _draft(snapshot, db);
    if (_schemaOf(draft) != schema) {
      await _deleteDatabase(draft);
      throw StateError('la copia no es legible');
    }
    final rescued = await _state('rescued.sqlite');
    if (!await rescued.exists() && await db.exists()) {
      // Abrirla y cerrarla deja lo pendiente dentro del propio archivo.
      if (_schemaOf(db) != null) await _deleteCompanions(db);
      await db.rename(rescued.path);
    }
    await _deleteCompanions(db);
    await draft.rename(db.path);

    var gone = const <String>{};
    try {
      if (!UpgradeChanges.isReady(rescued) && await rescued.exists()) {
        final since = await _read('after-$schema.json') ??
            UpgradeChanges.stateOf(snapshot);
        UpgradeChanges.markSince(rescued, since);
        gone = (since['lists'] as Map<String, dynamic>)
            .keys
            .toSet()
            .difference(((UpgradeChanges.stateOf(rescued)['lists'])
                    as Map<String, dynamic>)
                .keys
                .toSet());
      }
    } catch (e) {
      // Se avisa al ir a recogerlo.
      debugPrint('UpgradeGuard: base ilegible: ${scrubCredentials(e)}');
    }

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
        if ((now[e.key] ?? '').isEmpty &&
            !gone.any((id) => e.key.startsWith('playlist.$id.'))) {
          await SecretPref.storage.write(key: e.key, value: '${e.value}');
        }
      }
    }
    PlaylistService.invalidateCache();
    await RestoreHooks.markRestored();
  }

  static const _companions = ['-wal', '-shm', '-journal'];

  /// Copia de [source] junto a [db], en un solo archivo. Si no cabe, no deja
  /// restos: ocuparían el sitio que falta.
  static Future<File> _draft(File source, File db) async {
    final draft = File('${db.path}.new');
    await _deleteDatabase(draft);
    try {
      await source.copy(draft.path);
      final wal = File('${source.path}-wal');
      if (await wal.exists()) {
        await wal.copy('${draft.path}-wal');
        final raw = sql.sqlite3.open(draft.path);
        try {
          raw.execute('PRAGMA wal_checkpoint(TRUNCATE)');
        } finally {
          raw.dispose();
        }
        await _deleteCompanions(draft);
      }
      return draft;
    } catch (_) {
      await _deleteDatabase(draft);
      rethrow;
    }
  }

  static Future<void> _putDatabase(File source, File db) async {
    final draft = await _draft(source, db);
    await _deleteCompanions(db);
    await draft.rename(db.path);
  }

  static Future<void> _deleteCompanions(File db) async {
    for (final suffix in _companions) {
      final file = File('${db.path}$suffix');
      if (await file.exists()) await file.delete();
    }
  }

  static Future<void> _deleteDatabase(File db) async {
    await _deleteCompanions(db);
    if (await db.exists()) await db.delete();
  }

  // ── Recoger lo hecho ─────────────────────────────────────────────────────

  /// Lo que una versión anterior no consiguió recoger del todo.
  static Future<List<File>> _leftovers() async {
    final dir = (await _state('request')).parent;
    return [
      await for (final f in dir.list())
        if (f is File && RegExp(r'/pending-\d+\.sqlite$').hasMatch(f.path)) f,
    ]..sort((a, b) => a.path.compareTo(b.path));
  }

  /// Lleva a la base lo apuntado en [source]. Si alguna tabla no entra se avisa
  /// ([notKept]) y se guarda para que lo intente otra vez, una sola, la versión
  /// siguiente.
  static Future<void> _collect(File source, int build) async {
    final tried = UpgradeChanges.triedBy(source);
    if (tried == build) return;
    var failed = UpgradeChanges.userTables;
    try {
      if (UpgradeChanges.isReady(source)) {
        failed = await UpgradeChanges.bringBack(getIt<AppDatabase>(), source);
      }
    } catch (e) {
      debugPrint('UpgradeGuard: sin recoger: ${scrubCredentials(e)}');
    }
    // El catálogo de una lista en línea se vuelve a descargar.
    final lost = failed.intersection(
        UpgradeChanges.userTables.union(UpgradeChanges.fileTables));
    if (lost.isNotEmpty) {
      debugPrint('UpgradeGuard: no se conserva: $lost');
      notKept.value = {...notKept.value, ...lost};
      if (tried == null) {
        try {
          UpgradeChanges.setTriedBy(source, build);
          if (!source.path.contains('/pending-')) {
            await _deleteCompanions(source);
            await source.rename((await _state(
                    'pending-${DateTime.now().millisecondsSinceEpoch}.sqlite'))
                .path);
          }
          return;
        } catch (_) {/* ilegible: guardarla no serviría de nada */}
      }
    }
    await _deleteDatabase(source);
  }

  // ── La actualización falla ───────────────────────────────────────────────

  static Future<void> _openWithoutUpgrading(
    File db,
    File provisional,
    int from,
    Object error, {
    required bool untouched,
  }) async {
    final broken = getIt<AppDatabase>();
    final to = broken.schemaVersion;
    debugPrint('UpgradeGuard: $from → $to: ${scrubCredentials(error)}');
    try {
      await broken.close();
    } catch (_) {/* no llegó a abrirse */}

    if (!untouched) {
      try {
        final snapshot = await _snapshot(from);
        if (await snapshot.exists()) await _putDatabase(snapshot, db);
      } catch (e) {
        // La migración va en una transacción: la base sigue siendo la de antes.
        debugPrint('UpgradeGuard: sin reponer: ${scrubCredentials(e)}');
      }
    }

    AppDatabase? open;
    var mode = UpgradeMode.provisional;
    Map<String, NewTable>? schema;
    try {
      schema = await UpgradeChanges.newSchema();
      if (!UpgradeChanges.isReady(provisional)) {
        // De un intento cortado a medias: nadie llegó a usarla.
        await _deleteDatabase(provisional);
        await debugBeforeCopy?.call();
        await _putDatabase(db, provisional);
      }
      UpgradeChanges.prepareWorking(provisional, schema, to);
      open = await _probed(_AsIs(debugOpen(provisional)));
    } catch (e) {
      debugPrint('UpgradeGuard: sin copia: ${scrubCredentials(e)}');
    }

    if (open == null && schema != null) {
      mode = UpgradeMode.readOnly;
      try {
        // La copia ya usada tiene lo último; una a medias solo quita sitio.
        final used = UpgradeChanges.isReady(provisional);
        if (!used) await _deleteDatabase(provisional);
        final source = used ? provisional : db;
        open = await _probed(_AsIs(await debugSpawn(
            _readOnly(source, UpgradeChanges.readOnlyView(source, schema)))));
      } catch (e) {
        debugPrint('UpgradeGuard: sin lectura: ${scrubCredentials(e)}');
      }
    }
    if (open == null) {
      // Vacía y en memoria. Con la de verdad, cada consulta repetiría la
      // migración que acaba de fallar.
      mode = UpgradeMode.unavailable;
      open = AppDatabase(NativeDatabase.memory());
    }
    await getIt.unregister<AppDatabase>();
    getIt.registerSingleton<AppDatabase>(open);
    PlaylistService.invalidateCache();
    failure.value = UpgradeFailure(
      from: from,
      to: to,
      mode: mode,
      // Los parámetros de la consulta son datos del usuario.
      error: scrubCredentials('$error'.split(RegExp(r',?\s*parameters:')).first),
    );
  }

  /// Simula que no hay sitio para la copia.
  @visibleForTesting
  static Future<void> Function()? debugBeforeCopy;

  /// Aparte, para que lo que viaja al isolate no arrastre nada más.
  static DatabaseConnection Function() _readOnly(
          File file, List<String> view) =>
      () => DatabaseConnection(
          LazyDatabase(() => UpgradeChanges.openReadOnly(file, view)));

  static Future<AppDatabase> _probed(AppDatabase db) async {
    try {
      await db.customSelect('SELECT count(*) FROM playlists').get();
      return db;
    } catch (_) {
      await db.close();
      rethrow;
    }
  }
}

/// La base ya tiene la forma que toca: ni migra ni crea índices al abrir.
class _AsIs extends AppDatabase {
  _AsIs(QueryExecutor super.e);

  @override
  MigrationStrategy get migration => MigrationStrategy();
}
