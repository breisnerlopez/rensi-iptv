import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:sqlite3/sqlite3.dart';

/// Copia [database] a [target] en un estado consistente, aunque la última
/// escritura se quedara a medias. Devuelve false, sin copiar, si [when] no
/// acepta su `user_version`.
///
/// Al abrirla, SQLite deshace solo lo que dejara un `-journal` caliente (la app
/// usa `journal_mode=delete`) y el `-wal` se vuelca al archivo. Después se
/// bloquean los escritores mientras se copian los bytes: es mucho más rápido en
/// una TV que rehacer la base con VACUUM INTO, y no ocupa este hilo.
Future<bool> copyDatabase(
  File database,
  File target, {
  required bool Function(int version) when,
  Future<void> Function()? before,
}) async {
  final db = sqlite3.open(database.path);
  try {
    db.execute('PRAGMA busy_timeout = 1000');
    final wal = db.select('PRAGMA journal_mode').first.values.first == 'wal';
    if (wal) db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
    db.execute('BEGIN IMMEDIATE');
    if (!when(db.userVersion)) return false;
    await before?.call();
    await _copy(database, target);
    // Otro lector pudo impedir el volcado: entonces va con la copia.
    final pending = File('${database.path}-wal');
    if (wal && await pending.exists() && await pending.length() > 0) {
      await _copy(pending, File('${target.path}-wal'));
    }
    return true;
  } finally {
    db.dispose(); // deshace el BEGIN
  }
}

Future<void> _copy(File from, File to) async {
  await from.copy(to.path);
  // En disco de verdad antes de dar la copia por buena.
  final raf = await to.open(mode: FileMode.append);
  try {
    await raf.flush();
  } finally {
    await raf.close();
  }
}

/// Bytes libres para la app en el volumen de [path]; null si no se sabe.
int? freeBytesAt(String path) {
  if (!Platform.isAndroid && !Platform.isLinux) return null;
  final name = path.toNativeUtf8();
  // struct statvfs: f_bsize, f_frsize, f_blocks, f_bfree, f_bavail… son todos
  // `unsigned long` en Android (32 y 64 bits) y en Linux de 64.
  final out = calloc<UnsignedLong>(32);
  try {
    final statvfs = DynamicLibrary.process().lookupFunction<
        Int Function(Pointer<Utf8>, Pointer<UnsignedLong>),
        int Function(Pointer<Utf8>, Pointer<UnsignedLong>)>('statvfs');
    return statvfs(name, out) == 0 ? out[4] * out[1] : null;
  } catch (_) {
    return null;
  } finally {
    calloc.free(name);
    calloc.free(out);
  }
}
