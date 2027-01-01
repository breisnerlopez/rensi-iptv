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
  /// inicio de imagen. Sin vídeo conocido ([video] < 0), cualquier inicio de
  /// unidad. -1 si no hay.
  static int start(Uint8List data, int video, {bool anyStart = false}) {
    for (var at = 0; at + packet <= data.length; at += packet) {
      if (data[at] != 0x47 || data[at + 1] & 0x40 == 0) continue;
      final pid = ((data[at + 1] & 0x1f) << 8) | data[at + 2];
      if (video < 0) {
        // No se sabe cuál es el vídeo: el primer inicio de unidad que no sea
        // de las tablas de siempre ni relleno.
        if (pid > 0x1f && pid != 0x1fff) return at;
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

/// Busca en lo que va saliendo la imagen completa en la que puede empezar
/// quien llega a mitad (un reproductor que se engancha, un archivo).
class TsJoiner {
  final _clock = Stopwatch();
  int? _video;

  /// Lo que se espera a una imagen completa marcada como tal, contado desde
  /// el primer dato (no desde que se pidió: puede no haber nada que mirar).
  static const patience = 2000;

  void reset() {
    _clock
      ..stop()
      ..reset();
    _video = null;
  }

  /// En qué byte de [data] se empieza, o -1 si aún no.
  int at(Uint8List data, Uint8List tables) {
    if (data.isEmpty) return -1;
    if (!_clock.isRunning) _clock.start();
    final late = _clock.elapsedMilliseconds > patience;
    if (tables.isEmpty && !late) return -1;
    final video = tables.isEmpty ? -1 : (_video ??= TsJoin.videoPid(tables));
    final at = TsJoin.start(data, video, anyStart: late);
    // Ni marcas ni inicios reconocibles: tal cual, que se apañe el lector.
    if (at < 0 && _clock.elapsedMilliseconds > patience * 2) return 0;
    return at;
  }
}
