import 'dart:typed_data';

/// ¿El vídeo de un flujo MPEG-TS es H.264 entrelazado? Lo dice la cabecera de
/// secuencia (SPS, `frame_mbs_only_flag = 0`: campos sueltos o MBAFF), que va
/// delante de cada fotograma clave: se sabe con los primeros bytes del canal,
/// antes de que el reproductor haya decodificado nada, y sin depender de él.
///
/// Barato a propósito: solo se miran los paquetes que empiezan una imagen (y el
/// siguiente, por si la cabecera queda partida), unas decenas por segundo.
///
/// El primer veredicto sale en cuanto se lee una cabecera válida. Un cambio
/// posterior necesita dos cabeceras seguidas que digan lo mismo: un paquete
/// roto no debe cambiar la salida de vídeo. Otros códecs (HEVC, MPEG-2) dan
/// «no» una vez: el arreglo solo está medido con H.264.
class TsFieldProbe {
  TsFieldProbe(this.onVerdict);

  /// [data]: `alto`, `mbaff`, `primero` (1 en el primer veredicto), `fps` si
  /// la cabecera declara la cadencia y, si el vídeo no es H.264, `codec`. Sin nombres ni direcciones.
  final void Function(bool interlaced, Map<String, Object> data) onVerdict;

  static const packet = 188;

  final _rest = Uint8List(packet);
  int _restLength = 0;
  bool _synced = false;

  final _programs = <int>{};
  int _video = -1;

  // Principio de una imagen: carga útil del paquete que la empieza y del
  // siguiente.
  final _unit = Uint8List(packet * 2);
  int _unitLength = 0, _unitPackets = 0;

  bool? _told, _candidate;

  /// Lo último dicho, o `null` si aún no se sabe.
  bool? get verdict => _told;

  void add(Uint8List chunk) {
    var at = 0;
    if (_restLength > 0) {
      final take = packet - _restLength;
      if (chunk.length < take) {
        _rest.setRange(_restLength, _restLength + chunk.length, chunk);
        _restLength += chunk.length;
        return;
      }
      _rest.setRange(_restLength, packet, chunk);
      _restLength = 0;
      if (_rest[0] == 0x47 &&
          (chunk.length == take || chunk[take] == 0x47)) {
        _packet(_rest, 0);
        at = take;
      } else {
        _synced = false;
      }
    }
    while (true) {
      if (!_synced) {
        at = _sync(chunk, at);
        if (at < 0) return;
        _synced = true;
      }
      while (at + packet <= chunk.length) {
        if (chunk[at] != 0x47) {
          _synced = false;
          break;
        }
        _packet(chunk, at);
        at += packet;
      }
      if (_synced) break;
    }
    _restLength = chunk.length - at;
    _rest.setRange(0, _restLength, chunk, at);
  }

  /// Dónde empieza un paquete a partir de [from]: tres 0x47 a 188 de distancia.
  /// Sin sitio para comprobarlo, se suelta el tramo (llegan de sobra).
  int _sync(Uint8List chunk, int from) {
    for (var at = from; at + packet * 2 < chunk.length; at++) {
      if (chunk[at] == 0x47 &&
          chunk[at + packet] == 0x47 &&
          chunk[at + packet * 2] == 0x47) {
        return at;
      }
    }
    return -1;
  }

  void _packet(Uint8List b, int o) {
    final flags = b[o + 1];
    if (flags & 0x80 != 0) return; // con errores de transporte
    final pid = ((flags & 0x1f) << 8) | b[o + 2];
    final relevant =
        pid == 0 || pid == _video || (_video < 0 && _programs.contains(pid));
    if (!relevant) return;
    final control = b[o + 3];
    if (control & 0xc0 != 0) return; // cifrado
    if (control & 0x10 == 0) return; // sin carga útil
    var start = o + 4;
    if (control & 0x20 != 0) start += 1 + b[o + 4];
    final end = o + packet;
    if (start >= end) return;
    final begins = flags & 0x40 != 0;
    if (pid == _video) {
      _picture(b, start, end, begins);
    } else if (begins) {
      final table = start + 1 + b[start];
      if (table + 12 > end) return;
      if (pid == 0) {
        _programTable(b, table, end);
      } else {
        _streamTable(b, table, end);
      }
    }
  }

  void _programTable(Uint8List b, int s, int end) {
    if (b[s] != 0x00) return;
    final length = ((b[s + 1] & 0x0f) << 8) | b[s + 2];
    var stop = s + 3 + length - 4;
    if (stop > end) stop = end;
    for (var at = s + 8; at + 4 <= stop; at += 4) {
      final number = (b[at] << 8) | b[at + 1];
      if (number != 0 && _programs.length < 8) {
        _programs.add(((b[at + 2] & 0x1f) << 8) | b[at + 3]);
      }
    }
  }

  /// Tipos de flujo que son vídeo pero no H.264.
  static const _otherVideo = {0x01, 0x02, 0x10, 0x24, 0x33, 0x42, 0xd1, 0xea};

  void _streamTable(Uint8List b, int s, int end) {
    if (b[s] != 0x02) return;
    final length = ((b[s + 1] & 0x0f) << 8) | b[s + 2];
    var stop = s + 3 + length - 4;
    if (stop > end) stop = end;
    var at = s + 12 + (((b[s + 10] & 0x0f) << 8) | b[s + 11]);
    for (; at + 5 <= stop; at += 5 + (((b[at + 3] & 0x0f) << 8) | b[at + 4])) {
      final type = b[at];
      if (type == 0x1b) {
        _video = ((b[at + 1] & 0x1f) << 8) | b[at + 2];
        return;
      }
      if (_otherVideo.contains(type)) {
        // No se vuelve a mirar: solo el primer programa con vídeo cuenta.
        _video = 0x2000;
        _tell(false, {'codec': 'otro'});
        return;
      }
    }
  }

  void _picture(Uint8List b, int start, int end, bool begins) {
    if (begins) {
      if (_unitPackets == 1) _scan();
      _unitLength = 0;
      _unitPackets = 0;
    } else if (_unitPackets != 1) {
      return;
    }
    _unit.setRange(_unitLength, _unitLength + end - start, b, start);
    _unitLength += end - start;
    if (++_unitPackets == 2) _scan();
  }

  void _scan() {
    final b = _unit, n = _unitLength;
    _unitPackets = 3; // mirada
    var at = 0;
    // Cabecera PES.
    if (n > 9 && b[0] == 0 && b[1] == 0 && b[2] == 1) at = 9 + b[8];
    for (; at + 4 < n; at++) {
      if (b[at] != 0 || b[at + 1] != 0 || b[at + 2] != 1) continue;
      final type = b[at + 3] & 0x1f;
      if (type == 1 || type == 5) return; // ya es imagen: no trae cabecera
      if (type != 7) continue;
      var stop = at + 4;
      while (stop + 2 < n &&
          !(b[stop] == 0 && b[stop + 1] == 0 && b[stop + 2] <= 1)) {
        stop++;
      }
      if (stop + 2 >= n) stop = n;
      final sps = H264Sps.parse(Uint8List.sublistView(b, at + 4, stop));
      if (sps != null) _seen(sps);
      return;
    }
  }

  void _seen(H264Sps sps) {
    final interlaced = !sps.framesOnly;
    final data = <String, Object>{
      'alto': sps.height,
      'mbaff': sps.mbaff ? 1 : 0,
      if (sps.fps case final fps?) 'fps': (fps * 100).round() / 100,
    };
    if (_told == null) return _tell(interlaced, data);
    if (interlaced == _told) {
      _candidate = null;
    } else if (_candidate == interlaced) {
      _candidate = null;
      _tell(interlaced, data);
    } else {
      _candidate = interlaced;
    }
  }

  void _tell(bool interlaced, Map<String, Object> data) {
    final first = _told == null;
    _told = interlaced;
    onVerdict(interlaced, {...data, 'primero': first ? 1 : 0});
  }
}

/// Lo que hace falta de una cabecera de secuencia H.264 (sin el byte de tipo).
class H264Sps {
  const H264Sps(
      {required this.framesOnly,
      required this.mbaff,
      required this.width,
      required this.height,
      this.fps});

  /// `frame_mbs_only_flag`: todas las imágenes son cuadros progresivos.
  final bool framesOnly;
  final bool mbaff;

  /// Tamaño codificado, sin recorte (1088 para 1080).
  final int width, height;

  /// Imágenes por segundo que declara la cabecera (`timing_info` del VUI), o
  /// `null` si no lo dice. En entrelazado, cuadros (dos campos), no campos.
  final double? fps;

  static const _high = {100, 110, 122, 244, 44, 83, 86, 118, 128, 138, 139, 134, 135};

  /// `null` si está cortada o no tiene sentido.
  static H264Sps? parse(Uint8List escaped) {
    try {
      final r = _Bits(_unescape(escaped));
      final profile = r.bits(8);
      r.bits(16);
      r.ue();
      var chroma = 1;
      final high = _high.contains(profile);
      if (!high && !const {66, 77, 88}.contains(profile)) return null;
      if (high) {
        chroma = r.ue();
        if (chroma > 3) return null;
        if (chroma == 3) r.bits(1);
        if (r.ue() > 6 || r.ue() > 6) return null;
        r.bits(1);
        if (r.bits(1) == 1) {
          for (var i = 0; i < (chroma != 3 ? 8 : 12); i++) {
            if (r.bits(1) == 0) continue;
            var last = 8, next = 8;
            for (var j = 0; j < (i < 6 ? 16 : 64); j++) {
              if (next != 0) next = (last + r.se() + 256) % 256;
              if (next != 0) last = next;
            }
          }
        }
      }
      if (r.ue() > 12) return null;
      final order = r.ue();
      if (order == 0) {
        if (r.ue() > 12) return null;
      } else if (order == 1) {
        r.bits(1);
        r.se();
        r.se();
        final cycle = r.ue();
        if (cycle > 255) return null;
        for (var i = 0; i < cycle; i++) {
          r.se();
        }
      } else if (order != 2) {
        return null;
      }
      if (r.ue() > 16) return null;
      r.bits(1);
      final wide = r.ue() + 1, tall = r.ue() + 1;
      final framesOnly = r.bits(1) == 1;
      final mbaff = !framesOnly && r.bits(1) == 1;
      final width = wide * 16, height = tall * 16 * (framesOnly ? 1 : 2);
      if (width > 8192 || height > 8192) {
        return null;
      }
      double? fps;
      try {
        fps = _fps(r);
      } on RangeError {
        // Cabecera cortada después de lo que hace falta: sin cadencia.
      }
      return H264Sps(
          framesOnly: framesOnly,
          mbaff: mbaff,
          width: width,
          height: height,
          fps: fps);
    } on RangeError {
      return null;
    }
  }

  /// Lo que sigue a `frame_mbs_only_flag` (y `mbaff`) hasta `timing_info`.
  static double? _fps(_Bits r) {
    r.bits(1); // direct_8x8_inference
    if (r.bits(1) == 1) {
      for (var i = 0; i < 4; i++) {
        r.ue();
      }
    }
    if (r.bits(1) == 0) return null; // sin VUI
    if (r.bits(1) == 1 && r.bits(8) == 255) r.bits(32); // proporción
    if (r.bits(1) == 1) r.bits(1); // sobrebarrido
    if (r.bits(1) == 1) {
      r.bits(4);
      if (r.bits(1) == 1) r.bits(24); // color
    }
    if (r.bits(1) == 1) {
      r.ue();
      r.ue();
    }
    if (r.bits(1) == 0) return null; // sin timing_info
    final units = r.bits(32), scale = r.bits(32);
    if (units == 0 || scale == 0) return null;
    // Un «tick» es un campo: dos por imagen.
    final fps = scale / (2 * units);
    return fps >= 5 && fps <= 130 ? fps : null;
  }

  /// Quita los bytes de guarda (`00 00 03` → `00 00`).
  static Uint8List _unescape(Uint8List b) {
    final out = Uint8List(b.length);
    var n = 0, zeros = 0;
    for (final byte in b) {
      if (zeros >= 2 && byte == 3) {
        zeros = 0;
        continue;
      }
      zeros = byte == 0 ? zeros + 1 : 0;
      out[n++] = byte;
    }
    return Uint8List.sublistView(out, 0, n);
  }
}

class _Bits {
  _Bits(this.b);
  final Uint8List b;
  int _at = 0;

  int bits(int n) {
    var v = 0;
    for (var i = 0; i < n; i++) {
      final byte = b[_at >> 3]; // RangeError si se acaba
      v = (v << 1) | ((byte >> (7 - (_at & 7))) & 1);
      _at++;
    }
    return v;
  }

  int ue() {
    var zeros = 0;
    while (bits(1) == 0) {
      if (++zeros > 31) throw RangeError('ue');
    }
    return (1 << zeros) - 1 + (zeros == 0 ? 0 : bits(zeros));
  }

  int se() {
    final k = ue();
    return k.isOdd ? (k + 1) >> 1 : -(k >> 1);
  }
}
