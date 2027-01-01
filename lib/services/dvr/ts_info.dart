// Cuánto dura una grabación TS, sin abrirla con el reproductor: la diferencia
// entre el primer reloj (PCR) del archivo y el último.
import 'dart:io';
import 'dart:typed_data';

const _packet = 188;
const _scan = 1024 * 1024;

/// El reloj del paquete que empieza en [i], en 90 kHz, y su PID; null si ese
/// paquete no lleva reloj.
(int pid, int pcr)? _pcrAt(Uint8List d, int i) {
  if (d[i] != 0x47) return null;
  // Campo de adaptación presente, con longitud y la marca de PCR.
  if (d[i + 3] & 0x20 == 0 || d[i + 4] < 7 || d[i + 5] & 0x10 == 0) return null;
  final base = d[i + 6] * 0x2000000 +
      (d[i + 7] << 17) +
      (d[i + 8] << 9) +
      (d[i + 9] << 1) +
      (d[i + 10] >> 7);
  return (((d[i + 1] & 0x1f) << 8) | d[i + 2], base);
}

/// Duración de [path], o null si no se puede saber (no es TS, sin relojes).
/// Lee como mucho 1 MiB de cada extremo. Nunca lanza.
Future<Duration?> tsDuration(String path) async {
  RandomAccessFile? file;
  try {
    file = await File(path).open();
    final length = (await file.length()) ~/ _packet * _packet;
    if (length < _packet * 2) return null;
    final size = length < _scan ? length : _scan;
    final head = await file.read(size);
    (int, int)? first;
    for (var i = 0; i + _packet <= head.length && first == null; i += _packet) {
      first = _pcrAt(head, i);
    }
    if (first == null) return null;
    await file.setPosition(length - size);
    final tail = await file.read(size);
    int? last;
    for (var i = tail.length - _packet; i >= 0 && last == null; i -= _packet) {
      final p = _pcrAt(tail, i);
      if (p != null && p.$1 == first.$1) last = p.$2;
    }
    if (last == null) return null;
    // El reloj da la vuelta cada 26,5 h (33 bits).
    var ticks = last - first.$2;
    if (ticks < 0) ticks += 0x200000000;
    return Duration(milliseconds: ticks ~/ 90);
  } catch (_) {
    return null;
  } finally {
    try {
      await file?.close();
    } catch (_) {}
  }
}
