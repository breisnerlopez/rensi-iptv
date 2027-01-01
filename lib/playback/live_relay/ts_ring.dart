import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:rensi_iptv/playback/live_relay/ts_join.dart';

/// Lo libre en la unidad de [directory], o `null` si no se sabe.
Future<int?> freeBytesAt(String directory) async {
  Process? df;
  try {
    df = await Process.start('df', ['-Pk', directory]);
    unawaited(df.stderr.drain<void>().catchError((_) {}));
    final out = await systemEncoding
        .decodeStream(df.stdout)
        .timeout(const Duration(seconds: 3));
    final m = RegExp(r'\s\d+\s+\d+\s+(\d+)\s+\d+%').firstMatch(out);
    return m == null ? null : int.parse(m[1]!) * 1024;
  } catch (_) {
    // Colgado o no lo hay: que no se quede el proceso.
    df?.kill(ProcessSignal.sigkill);
    return null;
  }
}

class _Chunk {
  _Chunk(this.seq, this.path, this.startMs);
  final int seq;
  final String path;

  /// Cuándo (reloj de pared) se entregó lo primero que lleva.
  final int startMs;
  int? endMs;

  /// Lo mandado a escribir y lo ya escrito.
  int put = 0, flushed = 0;
  bool closed = false;
  RandomAccessFile? file;
}

/// Lo último entregado de un canal, guardado en disco en trozos: un anillo.
/// Cada trozo empieza en una imagen completa, con las tablas (PAT y PMT) por
/// delante, así que cualquiera de ellos vale como principio de un archivo, y
/// todos seguidos son el mismo flujo que se entregó.
///
/// Nunca frena a quien le da datos: si el disco no da abasto, falla o se queda
/// sin sitio, el anillo se apaga solo ([onOff]) y borra lo suyo.
class TsRing {
  TsRing(
    String root, {
    required this.windowMs,
    required this.maxBytes,
    required this.reserveBytes,
    required this.onOff,
    this.chunkBytes = 4 << 20,
    this.chunkMs = 10000,
    Future<int?> Function(String directory)? free,
    int Function()? now,
  })  : dir = '$root/$prefix'
            '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}'
            '-${_count++}',
        _free = free ?? freeBytesAt,
        _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  /// Cómo empiezan las carpetas de los anillos (para borrar las que sobren).
  static const prefix = 'r-';
  static int _count = 0;

  /// La carpeta de este anillo.
  final String dir;

  /// Lo que se guarda: lo entregado en los últimos [windowMs], sin pasar de
  /// [maxBytes]; y se apaga si en la unidad quedan menos de [reserveBytes].
  final int windowMs, maxBytes, reserveBytes;

  /// De cuánto es cada trozo: lo primero que se cumpla.
  final int chunkBytes, chunkMs;

  /// Se ha apagado solo: `lento`, `error` o `espacio`.
  final void Function(String why) onOff;

  final Future<int?> Function(String directory) _free;
  final int Function() _now;

  /// Lo más que se deja en cola sin escribir.
  static const backlog = 16 << 20;

  /// Cada cuánto escrito se mira el sitio libre.
  static const checkEvery = 8 << 20;

  final _chunks = <_Chunk>[];
  final _queue = <(_Chunk, Uint8List?)>[]; // sin datos: cerrar el trozo
  final _joiner = TsJoiner();
  int _seq = 0, _queued = 0, _sinceCheck = 0, _total = 0;
  bool _busy = false, _off = false;
  int? _pinned;

  bool get off => _off;

  /// Lo que ocupa.
  int get bytes => _total;

  /// Cuánto hay guardado, en milisegundos.
  int get keptMs => _chunks.isEmpty ? 0 : _now() - _chunks.first.startMs;

  /// Lo que se acaba de entregar. [tables]: las tablas vigentes.
  void add(Uint8List data, Uint8List tables) {
    if (_off || data.isEmpty) return;
    var current = _chunks.isEmpty ? null : _chunks.last;
    final now = _now();
    if (current == null ||
        current.put >= chunkBytes ||
        now - current.startMs >= chunkMs) {
      // Toca trozo nuevo: en la siguiente imagen completa.
      final at = _joiner.at(data, tables);
      if (at < 0) {
        if (current == null) return; // aún no hay por dónde empezar
      } else {
        if (current != null) {
          if (at > 0) _put(current, Uint8List.sublistView(data, 0, at));
          current
            ..endMs = now
            ..closed = true;
          _queue.add((current, null));
        }
        if (_off) return;
        final n = (_seq++).toString().padLeft(6, '0');
        current = _Chunk(_seq - 1, '$dir/$n.ts', now);
        _chunks.add(current);
        _joiner.reset();
        _put(current, tables);
        if (at > 0) data = Uint8List.sublistView(data, at);
        _prune(now);
      }
    }
    _put(current, data);
  }

  void _put(_Chunk chunk, Uint8List data) {
    if (_off || data.isEmpty) return;
    if (_queued + data.length > backlog) return _turnOff('lento');
    chunk.put += data.length;
    _total += data.length;
    _queued += data.length;
    _queue.add((chunk, data));
    if (!_busy) unawaited(_drain());
  }

  Future<void> _drain() async {
    _busy = true;
    try {
      while (_queue.isNotEmpty && !_off) {
        final (chunk, data) = _queue.removeAt(0);
        if (data == null) {
          await chunk.file?.close();
          chunk.file = null;
          continue;
        }
        var file = chunk.file;
        if (file == null) {
          await Directory(dir).create(recursive: true);
          file = chunk.file = await File(chunk.path).open(mode: FileMode.write);
        }
        await file.writeFrom(data);
        chunk.flushed += data.length;
        _queued -= data.length;
        if ((_sinceCheck += data.length) >= checkEvery) {
          _sinceCheck = 0;
          final free = await _free(dir);
          if (free != null && free < reserveBytes) {
            _busy = false;
            return _turnOff('espacio');
          }
        }
      }
    } catch (_) {
      _busy = false;
      return _turnOff('error');
    }
    _busy = false;
  }

  /// Fuera lo que ya no entra en la ventana o en el tope. Lo que alguien está
  /// copiando ([pin]) no se toca.
  void _prune(int now) {
    while (_chunks.length > 1) {
      final old = _chunks.first;
      if (!old.closed) break;
      if (_pinned case final pinned? when old.seq >= pinned) break;
      final tooBig = _total > maxBytes;
      final tooOld = (old.endMs ?? now) < now - windowMs;
      if (!tooBig && !tooOld) break;
      _chunks.removeAt(0);
      _total -= old.put;
      unawaited(File(old.path).delete().then((_) {}, onError: (_) {}));
    }
  }

  void _turnOff(String why) {
    if (_off) return;
    dispose();
    onOff(why);
  }

  /// Se acabó el canal (o el anillo): se borra todo.
  void dispose() {
    if (_off) return;
    _off = true;
    _queue.clear();
    final open =
        [for (final c in _chunks) c.file].whereType<RandomAccessFile>().toList();
    _chunks.clear();
    unawaited(() async {
      for (final file in open) {
        try {
          await file.close();
        } catch (_) {}
      }
      try {
        await Directory(dir).delete(recursive: true);
      } catch (_) {}
    }());
  }

  // ------------------------------------------------ leer lo guardado ---

  _Chunk? _find(int seq) {
    for (final c in _chunks) {
      if (c.seq == seq) return c;
    }
    return null;
  }

  /// El trozo por el que empezar para tener lo de hace [backlogMs] (el último
  /// que empieza antes; si no llega a tanto, el más antiguo), o `null` si no
  /// hay nada. Desde ese no se borra nada hasta [release].
  int? pin(int backlogMs) {
    if (_off || _chunks.isEmpty) return null;
    final target = _now() - backlogMs;
    var chosen = _chunks.first;
    for (final c in _chunks) {
      if (c.startMs <= target) chosen = c;
    }
    _pinned = chosen.seq;
    return chosen.seq;
  }

  /// Ya no hace falta lo anterior a [seq] (`null`: nada).
  void release([int? seq]) {
    _pinned = seq;
    if (!_off) _prune(_now());
  }

  /// ([seq], [offset]) es justo el final de lo entregado: no falta nada.
  bool isHead(int seq, int offset) =>
      !_off &&
      _chunks.isNotEmpty &&
      _chunks.last.seq == seq &&
      _chunks.last.put == offset;

  /// El trozo [seq] está cerrado y [offset] es su final: se sigue en el
  /// siguiente.
  bool ended(int seq, int offset) {
    final c = _find(seq);
    return c != null && c.closed && offset >= c.put;
  }

  /// Lo que ocupa (o llegará a ocupar, más o menos) el trozo [seq].
  int sizeOf(int seq) {
    final c = _find(seq);
    if (c == null) return 0;
    return c.closed || c.put > chunkBytes ? c.put : chunkBytes;
  }

  /// Hasta [max] bytes del trozo [seq] desde [offset]. Vacío si aún no se ha
  /// escrito más; `null` si ese trozo ya no está (el anillo se apagó).
  Future<Uint8List?> read(int seq, int offset, int max) async {
    final c = _find(seq);
    if (_off || c == null) return null;
    var n = c.flushed - offset;
    if (n <= 0) return Uint8List(0);
    if (n > max) n = max;
    RandomAccessFile? file;
    try {
      file = await File(c.path).open();
      await file.setPosition(offset);
      return await file.read(n);
    } catch (_) {
      return null;
    } finally {
      try {
        await file?.close();
      } catch (_) {}
    }
  }

  /// Borra de [root] las carpetas de anillos que no sean [keep] (restos de
  /// otra ejecución).
  static Future<void> sweep(String root, Set<String> keep) async {
    try {
      await for (final entry in Directory(root).list()) {
        final name = entry.uri.pathSegments.where((s) => s.isNotEmpty).last;
        if (entry is Directory &&
            name.startsWith(prefix) &&
            !keep.contains(entry.path)) {
          await entry.delete(recursive: true).then((_) {}, onError: (_) {});
        }
      }
    } catch (_) {}
  }
}
