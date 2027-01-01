// Libera trozos del principio de un archivo sin cambiar su tamaño
// (`fallocate` con PUNCH_HOLE): el sistema de archivos devuelve ese espacio.
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

typedef _OpenC = Int32 Function(Pointer<Utf8>, Int32);
typedef _OpenD = int Function(Pointer<Utf8>, int);
typedef _CloseC = Int32 Function(Int32);
typedef _CloseD = int Function(int);
typedef _PunchC = Int32 Function(Int32, Int32, Int64, Int64);
typedef _PunchD = int Function(int, int, int, int);

/// Libera los primeros [length] bytes desde [offset] de [path]. Falso si el
/// sistema de archivos no sabe hacerlo (FAT, exFAT) o el archivo no está.
Future<bool> punchHole(String path, int offset, int length) {
  if (length <= 0) return Future.value(true);
  if (!Platform.isAndroid && !Platform.isLinux) return Future.value(false);
  // Fuera del hilo de la interfaz: en una memoria lenta puede tardar.
  return Isolate.run(() => _punch(path, offset, length));
}

bool _punch(String path, int offset, int length) {
  try {
    final libc = DynamicLibrary.process();
    final open = libc.lookupFunction<_OpenC, _OpenD>('open64');
    final close = libc.lookupFunction<_CloseC, _CloseD>('close');
    final fallocate = libc.lookupFunction<_PunchC, _PunchD>('fallocate64');
    final name = path.toNativeUtf8();
    const writeOnly = 1;
    final fd = open(name, writeOnly);
    calloc.free(name);
    if (fd < 0) return false;
    const keepSize = 1, punch = 2;
    final result = fallocate(fd, keepSize | punch, offset, length);
    close(fd);
    return result == 0;
  } catch (_) {
    return false;
  }
}
