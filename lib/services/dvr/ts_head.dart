// El principio de una grabación TS hecha «al vuelo».
//
// Se empieza a copiar en cualquier paquete, así que el vídeo arranca a mitad
// de un grupo de imágenes: fotogramas que dependen de otros que no están. Un
// reproductor los da por error de decodificación antes de llegar a la primera
// imagen completa. Aquí se anulan (se convierten en paquetes de relleno) los
// paquetes de vídeo anteriores a esa primera imagen, y los del último
// fotograma (que queda a medias al parar): el archivo no cambia de tamaño ni
// se reescribe entero.
import 'dart:io';
import 'dart:typed_data';

const _packet = 188;

/// Cuánto del principio se mira: una imagen completa llega cada pocos
/// segundos; 8 MiB cubren más de 3 s de un canal 4K a 20 Mbps.
const kTsHeadScan = 8 * 1024 * 1024;

/// Qué se hizo con el principio de [path].
enum TsHeadResult {
  /// Ya empezaba en una imagen completa.
  clean,

  /// Se anuló el vídeo anterior a la primera imagen completa.
  trimmed,

  /// No se reconoce (no es TS, sin tablas, sin vídeo, sin imagen completa a la
  /// vista): no se toca.
  unknown,
}

/// Deja [path] empezando por una imagen completa y sin el fotograma a medias
/// del final. Lo que devuelve habla del principio. Nunca lanza.
Future<TsHeadResult> tidyTsHead(String path, {int scan = kTsHeadScan}) async {
  RandomAccessFile? file;
  try {
    file = await File(path).open(mode: FileMode.append);
    final length = await file.length();
    final size = (length < scan ? length : scan) ~/ _packet * _packet;
    if (size < _packet * 3) return TsHeadResult.unknown;
    await file.setPosition(0);
    final head = await file.read(size);
    final cut = firstCleanVideoPacket(head);
    if (cut == null) return TsHeadResult.unknown;
    final (:pmt, :video, :offset) = cut;
    var changed = false;
    for (var i = 0; i < offset; i += _packet) {
      if (_pid(head, i) != video) continue;
      // Relleno: PID 0x1FFF, sin campo de adaptación.
      head[i + 1] = 0x1f;
      head[i + 2] = 0xff;
      head[i + 3] = 0x10;
      changed = true;
    }
    if (changed) {
      await file.setPosition(0);
      await file.writeFrom(head, 0, offset);
    }
    await _tidyTail(file, length, pmt, keepFrom: offset);
    await file.flush();
    return changed ? TsHeadResult.trimmed : TsHeadResult.clean;
  } catch (_) {
    return TsHeadResult.unknown;
  } finally {
    try {
      await file?.close();
    } catch (_) {}
  }
}

/// El final: la copia se corta en cualquier paquete, y lo último de cada
/// pista (un fotograma, un trozo de sonido) queda a medias: otro error de
/// decodificación, justo al acabar. Se anulan los paquetes de cada pista desde
/// su último comienzo. Las tablas ([pmt] y las de PID bajo) no se tocan.
Future<void> _tidyTail(RandomAccessFile file, int length, int pmt,
    {required int keepFrom}) async {
  const span = 2 * 1024 * 1024;
  final whole = length ~/ _packet * _packet;
  var from = whole > span ? (whole - span) ~/ _packet * _packet : 0;
  // Nunca la primera imagen completa: un archivo de un solo fotograma se deja.
  if (from < keepFrom + _packet) from = keepFrom + _packet;
  if (from >= whole) return;
  await file.setPosition(from);
  final tail = await file.read(whole - from);
  bool track(int pid) => pid >= 0x20 && pid != pmt && pid != 0x1fff;
  final last = <int, int>{};
  for (var i = 0; i + _packet <= tail.length; i += _packet) {
    if (tail[i] != 0x47) return;
    final pid = _pid(tail, i);
    if (track(pid) && tail[i + 1] & 0x40 != 0) last[pid] = i;
  }
  if (last.isEmpty) return;
  final first = last.values.reduce((a, b) => a < b ? a : b);
  for (var i = first; i + _packet <= tail.length; i += _packet) {
    final start = last[_pid(tail, i)];
    if (start == null || i < start) continue;
    tail[i + 1] = 0x1f;
    tail[i + 2] = 0xff;
    tail[i + 3] = 0x10;
  }
  await file.setPosition(from + first);
  await file.writeFrom(tail, first);
}

int _pid(Uint8List d, int i) => ((d[i + 1] & 0x1f) << 8) | d[i + 2];

/// Dónde empieza la carga útil del paquete en [i], o null si no lleva.
int? _payload(Uint8List d, int i) {
  final control = (d[i + 3] >> 4) & 3;
  if (control & 1 == 0) return null;
  var at = i + 4;
  if (control & 2 != 0) at += 1 + d[i + 4];
  return at < i + _packet ? at : null;
}

/// Los PID de la tabla de pistas y del vídeo de [head], y el desplazamiento
/// del primer paquete de vídeo que empieza una imagen completa; null si no se
/// encuentra.
({int pmt, int video, int offset})? firstCleanVideoPacket(Uint8List head) {
  if (head.length < _packet || head[0] != 0x47) return null;
  int? pmt, video;
  var type = 0;
  for (var i = 0; i + _packet <= head.length; i += _packet) {
    if (head[i] != 0x47) return null;
    final pid = _pid(head, i);
    final starts = head[i + 1] & 0x40 != 0;
    if (video == null) {
      if (!starts) continue;
      final at = _payload(head, i);
      if (at == null) continue;
      // Tras el puntero, la sección.
      final s = at + 1 + head[at];
      if (s + 12 >= i + _packet) continue;
      if (pid == 0 && pmt == null && head[s] == 0) {
        final end = s + 3 + (((head[s + 1] & 0x0f) << 8) | head[s + 2]) - 4;
        for (var p = s + 8; p + 4 <= end && p + 4 <= i + _packet; p += 4) {
          final program = (head[p] << 8) | head[p + 1];
          if (program != 0) {
            pmt = ((head[p + 2] & 0x1f) << 8) | head[p + 3];
            break;
          }
        }
      } else if (pid == pmt && head[s] == 2) {
        final end = s + 3 + (((head[s + 1] & 0x0f) << 8) | head[s + 2]) - 4;
        var p = s + 12 + (((head[s + 10] & 0x0f) << 8) | head[s + 11]);
        while (p + 5 <= end && p + 5 <= i + _packet) {
          final t = head[p];
          // MPEG-1/2, H.264, HEVC.
          if (t == 0x01 || t == 0x02 || t == 0x1b || t == 0x24) {
            video = ((head[p + 1] & 0x1f) << 8) | head[p + 2];
            type = t;
            break;
          }
          p += 5 + (((head[p + 3] & 0x0f) << 8) | head[p + 4]);
        }
      }
      continue;
    }
    if (pid != video || !starts) continue;
    if (_entryPoint(head, i, type)) return (pmt: pmt!, video: video, offset: i);
  }
  return null;
}

/// El paquete en [i] empieza una imagen desde la que se puede decodificar.
bool _entryPoint(Uint8List d, int i, int type) {
  final control = (d[i + 3] >> 4) & 3;
  // Lo dice el propio TS (`random_access_indicator`).
  if (control & 2 != 0 && d[i + 4] > 0 && d[i + 5] & 0x40 != 0) return true;
  final at = _payload(d, i);
  if (at == null) return false;
  // O lo que lleva dentro: se buscan los códigos de inicio del fotograma.
  final end = i + _packet;
  for (var p = at; p + 4 < end; p++) {
    if (d[p] != 0 || d[p + 1] != 0 || d[p + 2] != 1) continue;
    final b = d[p + 3];
    switch (type) {
      case 0x1b: // H.264: SPS o IDR
        final nal = b & 0x1f;
        if (nal == 7 || nal == 5) return true;
      case 0x24: // HEVC: VPS, SPS o imagen de acceso aleatorio
        final nal = (b >> 1) & 0x3f;
        if (nal == 32 || nal == 33 || (nal >= 16 && nal <= 21)) return true;
      default: // MPEG-1/2: cabecera de secuencia
        if (b == 0xb3) return true;
    }
  }
  return false;
}
