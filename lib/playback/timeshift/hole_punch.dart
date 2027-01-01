// Libera trozos de un archivo sin cambiar su tamaño (`fallocate` con
// PUNCH_HOLE): el sistema de archivos devuelve ese espacio.
import 'dart:async';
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

/// Un solo aislado para todas las liberaciones de una sesión: en una memoria
/// lenta la llamada puede tardar, y no debe parar el hilo de la pantalla.
class HolePuncher {
  Future<SendPort>? _worker;
  ReceivePort? _replies;
  final _pending = <int, Completer<bool>>{};
  int _next = 0;
  bool _closed = false;

  /// Libera [length] bytes desde [offset] de [path]. Falso si el sistema de
  /// archivos no sabe hacerlo (FAT, exFAT) o el archivo no está.
  Future<bool> punch(String path, int offset, int length) async {
    if (length <= 0) return true;
    if (_closed || (!Platform.isAndroid && !Platform.isLinux)) return false;
    try {
      final worker = await (_worker ??= _spawn());
      if (_closed) return false;
      final id = _next++;
      final done = _pending[id] = Completer<bool>();
      worker.send((id, path, offset, length));
      return await done.future;
    } catch (_) {
      return false;
    }
  }

  Future<SendPort> _spawn() async {
    final ready = Completer<SendPort>();
    final port = _replies = ReceivePort();
    port.listen((message) {
      switch (message) {
        case final SendPort worker:
          ready.complete(worker);
        case (final int id, final bool ok):
          _pending.remove(id)?.complete(ok);
      }
    });
    await Isolate.spawn(_serve, port.sendPort, debugName: 'retroceso-recorte');
    return ready.future;
  }

  void close() {
    if (_closed) return;
    _closed = true;
    unawaited(_worker?.then((w) => w.send(null)).catchError((_) {}));
    _replies?.close();
    for (final p in _pending.values) {
      if (!p.isCompleted) p.complete(false);
    }
    _pending.clear();
  }

  static void _serve(SendPort replies) {
    final requests = ReceivePort();
    replies.send(requests.sendPort);
    requests.listen((message) {
      if (message == null) return requests.close();
      final (int id, String path, int offset, int length) =
          message as (int, String, int, int);
      replies.send((id, _punch(path, offset, length)));
    });
  }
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

typedef _ErrnoC = Pointer<Int32> Function();

/// ¿Corta este sistema de archivos los archivos a 4 GB (FAT32)? Se pregunta
/// sin escribir nada: se pide reservar un trozo MÁS ALLÁ de los 4 GB de un
/// archivo vacío, sin cambiarle el tamaño. El núcleo contesta «archivo
/// demasiado grande» antes de tocar el disco si el sistema de archivos no
/// llega; en los demás reserva un bloque, que se va al borrar el archivo.
///
/// Verdadero = corta a 4 GB; falso = no; null = no se pudo saber (el
/// almacenamiento no admite la pregunta: exFAT, NTFS y la capa FUSE de
/// algunos Android).
///
/// [stretch]: si reservar no está admitido, se pregunta de otro modo:
/// alargando el archivo vacío hasta pasar de 4 GB y volviéndolo a cero.
/// FAT32 lo rechaza sin tocar el disco; NTFS y exFAT solo apuntan el tamaño
/// (no rellenan), pero es más caro que lo anterior y solo se hace cuando ni
/// el nombre del sistema de archivos da una pista.
Future<bool?> probesFourGbLimit(String directory, {bool stretch = false}) async {
  if (!Platform.isAndroid && !Platform.isLinux) return null;
  try {
    return await Isolate.run(() => _bigFile(directory, stretch))
        .timeout(const Duration(seconds: 5));
  } catch (_) {
    return null;
  }
}

typedef _TruncC = Int32 Function(Int32, Int64);
typedef _TruncD = int Function(int, int);

bool? _bigFile(String directory, bool stretch) {
  final file = File('$directory/.limite');
  try {
    file.writeAsBytesSync(const []);
    final libc = DynamicLibrary.process();
    final open = libc.lookupFunction<_OpenC, _OpenD>('open64');
    final close = libc.lookupFunction<_CloseC, _CloseD>('close');
    final fallocate = libc.lookupFunction<_PunchC, _PunchD>('fallocate64');
    Pointer<Int32> Function() errno;
    try {
      errno = libc.lookupFunction<_ErrnoC, _ErrnoC>('__errno');
    } catch (_) {
      errno = libc.lookupFunction<_ErrnoC, _ErrnoC>('__errno_location');
    }
    final name = file.path.toNativeUtf8();
    const writeOnly = 1;
    final fd = open(name, writeOnly);
    calloc.free(name);
    if (fd < 0) return null;
    const keepSize = 1, tooBig = 27; // EFBIG
    final result = fallocate(fd, keepSize, 4 * 1024 * 1024 * 1024, 4096);
    final why = result == 0 ? 0 : errno().value;
    bool? answer = result == 0 ? false : (why == tooBig ? true : null);
    if (answer == null && stretch) {
      final truncate = libc.lookupFunction<_TruncC, _TruncD>('ftruncate64');
      final grown = truncate(fd, 4 * 1024 * 1024 * 1024 + 4096);
      final whyNot = grown == 0 ? 0 : errno().value;
      if (grown == 0) {
        truncate(fd, 0);
        answer = false;
      } else if (whyNot == tooBig) {
        answer = true;
      }
    }
    close(fd);
    return answer;
  } catch (_) {
    return null;
  } finally {
    try {
      file.deleteSync();
    } catch (_) {}
  }
}
