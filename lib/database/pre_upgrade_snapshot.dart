import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// Copia de la base de datos ANTES de que una versión nueva la migre, en
/// `pre-upgrade/<esquema anterior>/`, junto al original. Se guarda solo la
/// última. La migración ya es una transacción; esto cubre lo que un ROLLBACK no
/// puede deshacer: una migración que termina bien pero estaba mal.
///
/// Se llama con la base cerrada. Nunca lanza: sin espacio o sin permiso se
/// actualiza igual, sin red, y queda en el registro.
Future<Directory?> snapshotBeforeUpgrade(File database, int newSchema) async {
  final root = Directory(p.join(database.parent.path, 'pre-upgrade'));
  final partial = Directory(p.join(root.path, 'partial'));
  try {
    final old = await _schemaVersionOf(database);
    if (old == null || old <= 0 || old >= newSchema) return null;

    if (await partial.exists()) await partial.delete(recursive: true);
    await partial.create(recursive: true);
    // El -wal lleva escrituras que aún no están en el archivo principal.
    for (final path in [database.path, '${database.path}-wal']) {
      final file = File(path);
      if (await file.exists()) {
        await file.copy(p.join(partial.path, p.basename(path)));
      }
    }
    // Solo una copia completa sustituye a la anterior.
    final done = Directory(p.join(root.path, '$old'));
    if (await done.exists()) await done.delete(recursive: true);
    await partial.rename(done.path);
    await for (final other in root.list()) {
      if (!p.equals(other.path, done.path)) await other.delete(recursive: true);
    }
    return done;
  } catch (e) {
    debugPrint('[bd] sin copia previa a la actualización: $e');
    try {
      // Una copia a medias solo quitaría sitio a la migración.
      if (await partial.exists()) await partial.delete(recursive: true);
    } catch (_) {}
    return null;
  }
}

/// `user_version` está en los bytes 60–63 de la cabecera de SQLite: leerlo así
/// no abre la base.
Future<int?> _schemaVersionOf(File database) async {
  if (!await database.exists()) return null;
  final raf = await database.open();
  try {
    final header = await raf.read(64);
    if (header.length < 64) return null;
    return ByteData.sublistView(header).getInt32(60);
  } finally {
    await raf.close();
  }
}
