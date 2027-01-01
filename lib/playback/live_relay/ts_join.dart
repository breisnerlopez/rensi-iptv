import 'dart:typed_data';

/// Dónde puede empezar a leer un reproductor que se engancha a un flujo
/// MPEG-TS que ya está en marcha: en una imagen completa.
abstract final class TsJoin {
  static const packet = 188;

  /// Tipos de flujo que son vídeo (MPEG-1/2, MPEG-4, H.264, HEVC, VVC, AVS,
  /// VC-1).
  static const _videoTypes = {0x01, 0x02, 0x10, 0x1b, 0x24, 0x33, 0x42, 0xea};

  /// El PID del vídeo según las [tables] (PAT y PMT, un paquete cada una), o
  /// -1 si no lo dicen (una radio, o tablas que no caben en un paquete).
  static int videoPid(Uint8List tables) {
    for (var at = 0; at + packet <= tables.length; at += packet) {
      if (tables[at] != 0x47 || tables[at + 1] & 0x40 == 0) continue;
      final pid = ((tables[at + 1] & 0x1f) << 8) | tables[at + 2];
      if (pid == 0) continue;
      final end = at + packet;
      var p = at + 4;
      if (tables[at + 3] & 0x20 != 0) p += 1 + tables[at + 4];
      if (p >= end) continue;
      p += 1 + tables[p]; // puntero
      if (p + 12 > end || tables[p] != 2) continue;
      final length = ((tables[p + 1] & 0x0f) << 8) | tables[p + 2];
      var stop = p + 3 + length - 4; // sin el CRC
      if (stop > end) stop = end;
      final info = ((tables[p + 10] & 0x0f) << 8) | tables[p + 11];
      var e = p + 12 + info;
      while (e + 5 <= stop) {
        final type = tables[e];
        final stream = ((tables[e + 1] & 0x1f) << 8) | tables[e + 2];
        if (_videoTypes.contains(type)) return stream;
        e += 5 + (((tables[e + 3] & 0x0f) << 8) | tables[e + 4]);
      }
    }
    return -1;
  }

  /// El primer paquete de [data] (alineado a paquetes) en el que empieza una
  /// imagen completa del vídeo [video]: inicio de unidad con la marca de
  /// acceso aleatorio. Con [anyStart] (el flujo no las marca), cualquier
  /// inicio de imagen. Sin vídeo ([video] < 0), cualquier inicio de unidad que
  /// no sea una tabla. -1 si no hay.
  static int start(Uint8List data, int video, {bool anyStart = false}) {
    for (var at = 0; at + packet <= data.length; at += packet) {
      if (data[at] != 0x47 || data[at + 1] & 0x40 == 0) continue;
      final pid = ((data[at + 1] & 0x1f) << 8) | data[at + 2];
      if (video < 0) {
        // Un inicio de PES, no de tabla: 00 00 01.
        var p = at + 4;
        if (data[at + 3] & 0x20 != 0) p += 1 + data[at + 4];
        if (p + 3 <= at + packet &&
            data[p] == 0 &&
            data[p + 1] == 0 &&
            data[p + 2] == 1) {
          return at;
        }
        continue;
      }
      if (pid != video) continue;
      if (anyStart) return at;
      final random = data[at + 3] & 0x20 != 0 &&
          data[at + 4] > 0 &&
          data[at + 5] & 0x40 != 0;
      if (random) return at;
    }
    return -1;
  }
}
