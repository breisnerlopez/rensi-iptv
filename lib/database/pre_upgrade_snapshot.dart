import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'connection/file_copy_stub.dart'
    if (dart.library.ffi) 'connection/file_copy_native.dart';

/// Copia de la base y de las preferencias ANTES de que una versión nueva migre,
/// en `pre-upgrade/<esquema anterior>/`, junto al original. La migración ya es
/// una transacción; esto cubre lo que un ROLLBACK no puede deshacer: una
/// migración que termina bien pero estaba mal.
///
/// Se guardan las [_keep] últimas, y no más de [snapshotLife].
const int _keep = 2;
const Duration snapshotLife = Duration(days: 14);

/// Hueco que se exige además de dos veces la base: la copia y lo que crece la
/// migración (índices nuevos y su diario).
const int _spareBytes = 50 * 1024 * 1024;

const String _databaseName = 'rensi-iptv.sqlite';
const String _preferencesName = 'preferencias.json';
const String _restoreMark = 'restaurar';
const String _replacedName = 'sustituida';
const List<String> _sidecars = ['-journal', '-wal', '-shm'];

Directory _rootOf(File database) =>
    Directory(p.join(database.parent.path, 'pre-upgrade'));

/// Todo lo que hay que hacer con el archivo de la base justo antes de abrirla.
/// Nunca lanza: lo que falle queda en el registro y la app arranca igual.
Future<void> prepareDatabaseFile(File database, int schema) async {
  await applyPendingRestore(database);
  await _prune(_rootOf(database));
  await snapshotBeforeUpgrade(database, schema);
}

// ----------------------------------------------------------------- Restaurar

class PreMigrationSnapshot {
  const PreMigrationSnapshot(this.schema, this.takenAt, this.bytes);

  /// Esquema de la base guardada (el anterior a la actualización).
  final int schema;
  final DateTime takenAt;
  final int bytes;
}

/// La copia a la que se puede volver, o null si no hay (nunca se migró, no hubo
/// sitio o ya caducó).
Future<PreMigrationSnapshot?> preMigrationSnapshot({Directory? directory}) async {
  final dir = directory ?? await getApplicationSupportDirectory();
  final found = await _latest(Directory(p.join(dir.path, 'pre-upgrade')));
  if (found == null) return null;
  final stat = await found.$2.stat();
  return PreMigrationSnapshot(found.$1, stat.modified, stat.size);
}

/// Pide volver al estado anterior a la última actualización. Devuelve false si
/// no hay copia utilizable.
///
/// El cambio se hace en el PRÓXIMO arranque, antes de abrir la base: con ella
/// abierta, la app escribiría sobre un archivo ya sustituido. Quien llame debe
/// avisar de que se pierde lo hecho desde la actualización y cerrar la app (el
/// proceso entero, no solo la pantalla). Al volver a abrirse, esta misma versión
/// migrará otra vez la base restaurada.
Future<bool> restorePreMigrationSnapshot({Directory? directory}) async {
  final dir = directory ?? await getApplicationSupportDirectory();
  final root = Directory(p.join(dir.path, 'pre-upgrade'));
  try {
    final found = await _latest(root);
    if (found == null) return false;
    await File(p.join(root.path, _restoreMark))
        .writeAsString('${found.$1}', flush: true);
    return true;
  } catch (e) {
    debugPrint('[bd] no se pudo preparar la restauración: ${scrubCredentials(e)}');
    return false;
  }
}

/// Hace lo que pidió [restorePreMigrationSnapshot]. Son renombrados y la marca
/// se quita al final: si se corta la luz a mitad, el siguiente arranque sigue.
@visibleForTesting
Future<bool> applyPendingRestore(File database) async {
  final root = _rootOf(database);
  final mark = File(p.join(root.path, _restoreMark));
  try {
    if (!await mark.exists()) return false;
    final version = int.tryParse((await mark.readAsString()).trim());
    final from = Directory(p.join(root.path, '$version'));
    final copy = File(p.join(from.path, _databaseName));
    if (await copy.exists()) {
      if (!await _isWhole(copy)) {
        debugPrint('[bd] la copia previa está incompleta: no se restaura');
        await mark.delete();
        return false;
      }
      // La base actual no se borra: se aparta, con lo que tuviera a medias. Un
      // `-journal` suyo junto a la restaurada la estropearía.
      final replaced = Directory(p.join(root.path, _replacedName));
      await replaced.create(recursive: true);
      if (await database.exists()) {
        for (final suffix in ['', ..._sidecars]) {
          final old = File(p.join(replaced.path, '$_databaseName$suffix'));
          if (await old.exists()) await old.delete();
        }
        await database.setLastModified(DateTime.now());
      }
      // Los auxiliares primero: sin ellos la base actual ya no se abre sola,
      // pero la marca garantiza que esto se termina.
      for (final suffix in [..._sidecars, '']) {
        final file = File('${database.path}$suffix');
        if (await file.exists()) {
          await file.rename(p.join(replaced.path, '$_databaseName$suffix'));
        }
      }
      final wal = File('${copy.path}-wal');
      if (await wal.exists()) await wal.rename('${database.path}-wal');
      await copy.rename(database.path);
    }
    await _importPreferences(File(p.join(from.path, _preferencesName)));
    await mark.delete();
    if (await from.exists()) await from.delete(recursive: true);
    debugPrint('[bd] restaurado el estado anterior a la actualización');
    return true;
  } catch (e) {
    debugPrint('[bd] la restauración no se completó: ${scrubCredentials(e)}');
    return false;
  }
}

// ------------------------------------------------------------------- Guardar

/// Guarda la base si su esquema es anterior a [newSchema]. Con la base cerrada.
@visibleForTesting
Future<Directory?> snapshotBeforeUpgrade(
  File database,
  int newSchema, {
  int? Function(String path) freeBytes = freeBytesAt,
}) async {
  final root = _rootOf(database);
  final partial = Directory(p.join(root.path, 'partial'));
  try {
    final header = await _Header.of(database);
    if (header == null) return null;
    // Con una migración cortada a medias, la cabecera puede decir ya el esquema
    // nuevo: solo vale si no queda nada por deshacer.
    var pending = 0;
    for (final suffix in _sidecars.take(2)) {
      final file = File('${database.path}$suffix');
      if (await file.exists()) pending += await file.length();
    }
    bool older(int version) => version > 0 && version < newSchema;
    if (!older(header.version) && pending == 0) return null;

    var version = 0;
    final target = File(p.join(partial.path, _databaseName));
    final copied = await copyDatabase(
      database,
      target,
      when: (v) => older(version = v),
      before: () async {
        final need = 2 * (await database.length() + pending) + _spareBytes;
        int? free() => freeBytes(database.parent.path);
        if ((free() ?? need) < need && await root.exists()) {
          // Las copias viejas son lo primero que sobra.
          await root.delete(recursive: true);
        }
        final left = free() ?? need;
        if (left < need) {
          throw FileSystemException(
              'espacio insuficiente (libres ${left >> 20} MB, '
              'hacen falta ${need >> 20} MB)');
        }
        if (await partial.exists()) await partial.delete(recursive: true);
        await partial.create(recursive: true);
      },
    );
    if (!copied) return null;
    if (!await _isWhole(target)) throw const FileSystemException('incompleta');
    await target.setLastModified(DateTime.now());
    await _exportPreferences(File(p.join(partial.path, _preferencesName)));

    // Solo una copia completa sustituye a la anterior.
    final done = Directory(p.join(root.path, '$version'));
    if (await done.exists()) await done.delete(recursive: true);
    await partial.rename(done.path);
    await _prune(root);
    return done;
  } catch (e) {
    debugPrint('[bd] se actualiza SIN copia previa: ${scrubCredentials(e)}');
    try {
      // Una copia a medias solo quitaría sitio a la migración.
      if (await partial.exists()) await partial.delete(recursive: true);
    } catch (_) {}
    return null;
  }
}

/// Quita lo caducado, lo que sobra de [_keep] y los restos de una copia cortada.
Future<void> _prune(Directory root) async {
  try {
    if (!await root.exists()) return;
    final versions = <int>[];
    final now = DateTime.now();
    await for (final dir in root.list()) {
      if (dir is! Directory) continue;
      final name = p.basename(dir.path);
      final version = int.tryParse(name);
      final file = File(p.join(dir.path, _databaseName));
      if ((version == null && name != _replacedName) || !await file.exists()) {
        await dir.delete(recursive: true);
        continue;
      }
      final taken = await file.lastModified();
      if (taken.year < 2025 || taken.isAfter(now)) {
        // Se copió con el reloj de la TV sin poner en hora: el plazo cuenta
        // desde ahora.
        await file.setLastModified(now);
      } else if (now.difference(taken) > snapshotLife) {
        await dir.delete(recursive: true);
        continue;
      }
      if (version != null) versions.add(version);
    }
    versions.sort((a, b) => b.compareTo(a));
    for (final old in versions.skip(_keep)) {
      await Directory(p.join(root.path, '$old')).delete(recursive: true);
    }
  } catch (e) {
    debugPrint('[bd] limpieza de copias previas: ${scrubCredentials(e)}');
  }
}

Future<(int, File)?> _latest(Directory root) async {
  if (!await root.exists()) return null;
  (int, File)? best;
  await for (final dir in root.list()) {
    final version = int.tryParse(p.basename(dir.path));
    if (version == null || version <= (best?.$1 ?? 0)) continue;
    final file = File(p.join(dir.path, _databaseName));
    if (await _isWhole(file)) best = (version, file);
  }
  return best;
}

// -------------------------------------------------------------- Preferencias

/// Solo SharedPreferences, en la misma carpeta privada. Lo del almacén seguro
/// (contraseñas, PIN) no se toca al actualizar y no se saca de allí.
Future<void> _exportPreferences(File to) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await to.writeAsString(
      jsonEncode({for (final k in prefs.getKeys()) k: prefs.get(k)}),
      flush: true,
    );
  } catch (e) {
    debugPrint('[bd] copia previa sin preferencias: ${e.runtimeType}');
  }
}

/// Repone las guardadas; las que haya añadido la versión nueva se quedan (la
/// anterior no las lee).
Future<void> _importPreferences(File from) async {
  try {
    if (!await from.exists()) return;
    final saved = jsonDecode(await from.readAsString()) as Map<String, dynamic>;
    final prefs = await SharedPreferences.getInstance();
    for (final MapEntry(:key, :value) in saved.entries) {
      switch (value) {
        case bool v:
          await prefs.setBool(key, v);
        case int v:
          await prefs.setInt(key, v);
        case double v:
          await prefs.setDouble(key, v);
        case String v:
          await prefs.setString(key, v);
        case List v:
          await prefs.setStringList(key, v.cast<String>());
      }
    }
  } catch (e) {
    debugPrint('[bd] preferencias sin restaurar: ${e.runtimeType}');
  }
}

// ------------------------------------------------------------------- Archivo

/// Cabecera de SQLite, leída sin abrir la base.
class _Header {
  const _Header(this.version, this.bytes);

  final int version;

  /// Tamaño que declara (páginas × tamaño de página).
  final int bytes;

  static Future<_Header?> of(File file) async {
    if (!await file.exists()) return null;
    final raf = await file.open();
    try {
      final raw = await raf.read(64);
      if (raw.length < 64 || latin1.decode(raw.sublist(0, 15)) != 'SQLite format 3') {
        return null;
      }
      final data = ByteData.sublistView(raw);
      final page = data.getUint16(16);
      return _Header(
          data.getInt32(60), (page == 1 ? 65536 : page) * data.getUint32(28));
    } finally {
      await raf.close();
    }
  }
}

Future<bool> _isWhole(File file) async {
  final header = await _Header.of(file);
  return header != null &&
      header.version > 0 &&
      await file.length() >= header.bytes;
}
