import 'dart:typed_data';

/// Empalma, paquete a paquete, lo que manda un proveedor por conexiones
/// sucesivas del mismo canal (MPEG-TS) en UN flujo sin repeticiones.
///
/// Al reconectar, un proveedor vuelve a mandar su ráfaga inicial, que es
/// contenido ya entregado (el reproductor va esos segundos por detrás del
/// directo). Dejarlo pasar es ver otra vez lo mismo. Tras [cut], lo que llega se
/// DESCARTA hasta dar con el punto donde seguir:
///  1. exacto: aparecen los últimos paquetes entregados, byte a byte; se sigue
///     justo detrás;
///  2. por reloj: el PCR supera al último entregado; se sigue desde ahí, cada
///     PID a partir de su primer inicio de unidad, y renumerando los contadores
///     de continuidad para que el reproductor no vea el cosido;
///  3. si el reloj nuevo no tiene nada que ver (otro programa, reinicio), se deja
///     pasar tal cual: es una discontinuidad de verdad.
class TsSplicer {
  TsSplicer({this.onEvent, int Function()? clock})
      : _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  /// Milisegundos de reloj de pared.
  final int Function() _clock;

  /// `corte`, `empalme` (modo, descartado_ms, hueco_ms) y `discontinuidad`.
  final void Function(String event, Map<String, Object> data)? onEvent;

  static const packet = 188;
  static const _sync = 0x47;
  static const _nullPid = 0x1fff;
  static const _tail = 8;

  /// Un reloj a más de esto, hacia delante o hacia atrás, es otro programa.
  static const _comparable = 60 * 90000;

  /// Paquetes buscando el punto sin dar con él (unos 20 MB): se deja pasar.
  static const _seekLimit = 110000;
  static const _wrap = 1 << 33;

  Uint8List _rest = Uint8List(0);
  bool _seeking = false, _gated = false, _rewrite = false;
  final _open = <int>{};
  int? _pcrPid, _lastPcr, _firstDiff;
  int _seekPackets = 0;
  int? _rateWall, _ratePcr, _seekPcr;

  /// Huellas de los últimos paquetes con reloj entregados (unos 2 min).
  final _delivered = <int>{};
  final _deliveredOrder = <int>[];
  static const _history = 4096;

  /// Cada cuánto se mira a qué ritmo llega lo que se descarta.
  static const _rateWindow = 2000;

  /// Huella de los últimos paquetes entregados (sin contar los de relleno) y de
  /// los últimos recibidos mientras se busca.
  final _sent = <int>[], _seen = <int>[];

  /// Último contador de continuidad entregado por PID (255: ninguno).
  final _cc = Uint8List(8192)..fillRange(0, 8192, 255);

  final _pmts = <int>{};
  final _tables = <int, Uint8List>{};

  /// Las últimas tablas entregadas (PAT y PMT), tal como salieron: con ellas
  /// por delante, un archivo que empiece a mitad de emisión se abre desde el
  /// primer byte. Vacío si aún no ha pasado ninguna.
  Uint8List get tables {
    final pat = _tables[0];
    if (pat == null) return Uint8List(0);
    final out = BytesBuilder()..add(pat);
    for (final pid in _pmts) {
      final pmt = _tables[pid];
      if (pmt != null) out.add(pmt);
    }
    return out.toBytes();
  }

  void _keepTable(Uint8List d, int at, int pid) {
    _tables[pid] = Uint8List.fromList(Uint8List.sublistView(d, at, at + packet));
    if (pid != 0) return;
    // PAT: de qué PID cuelga cada programa.
    var p = at + 4;
    if (d[at + 3] & 0x20 != 0) p += 1 + d[at + 4];
    if (p >= at + packet) return;
    p += 1 + d[p]; // puntero
    if (p + 8 > at + packet || d[p] != 0) return;
    final length = ((d[p + 1] & 0x0f) << 8) | d[p + 2];
    final end = p + 3 + length - 4;
    _pmts.clear();
    for (var e = p + 8; e + 4 <= end && e + 4 <= at + packet; e += 4) {
      final program = (d[e] << 8) | d[e + 1];
      if (program != 0) _pmts.add(((d[e + 2] & 0x1f) << 8) | d[e + 3]);
    }
  }

  /// Hay con qué comparar al reconectar.
  bool get hasClock => _lastPcr != null;
  bool get seeking => _seeking;

  /// La conexión con el proveedor se acabó: lo siguiente viene de otra.
  /// El reloj (PCR, en 1/90000 s) de lo último entregado, si lo hay.
  int? get clock => _lastPcr;

  void cut({String? why}) {
    _rest = Uint8List(0);
    _seeking = true;
    _gated = false;
    _open.clear();
    _seen.clear();
    _seekPackets = 0;
    _firstDiff = null;
    _rateWall = _ratePcr = _seekPcr = null;
    onEvent?.call('corte', why == null ? const {} : {'motivo': why});
  }

  /// Lo que hay que entregar de [chunk] (puede ser nada).
  Uint8List add(Uint8List chunk) {
    final Uint8List data;
    if (_rest.isEmpty) {
      data = chunk;
    } else {
      data = Uint8List(_rest.length + chunk.length)
        ..setAll(0, _rest)
        ..setAll(_rest.length, chunk);
    }
    final out = BytesBuilder(copy: false);
    var i = 0, run = -1;
    void flush(int end) {
      if (run >= 0) out.add(Uint8List.sublistView(data, run, end));
      run = -1;
    }

    while (i + packet <= data.length) {
      if (data[i] != _sync) {
        flush(i);
        i = _resync(data, i);
        continue;
      }
      if (_take(data, i)) {
        if (run < 0) run = i;
      } else {
        flush(i);
      }
      i += packet;
    }
    flush(i);
    _rest = i < data.length ? Uint8List.fromList(data.sublist(i)) : Uint8List(0);
    return out.takeBytes();
  }

  /// El siguiente inicio de paquete a partir de [from] (o el final).
  int _resync(Uint8List data, int from) {
    for (var j = from + 1; j < data.length; j++) {
      if (data[j] != _sync) continue;
      if (j + packet >= data.length || data[j + packet] == _sync) return j;
    }
    return data.length;
  }

  /// Mira el paquete en [at] y dice si se entrega.
  bool _take(Uint8List d, int at) {
    final pid = ((d[at + 1] & 0x1f) << 8) | d[at + 2];
    final control = d[at + 3];
    int? pcr;
    if (control & 0x20 != 0 && d[at + 4] >= 7 && d[at + 5] & 0x10 != 0) {
      pcr = (d[at + 6] << 25) |
          (d[at + 7] << 17) |
          (d[at + 8] << 9) |
          (d[at + 9] << 1) |
          (d[at + 10] >> 7);
    }
    if (_seeking && !_seek(d, at, pid, pcr)) return false;
    if (pid == _nullPid) return true;
    if (_gated && !_open.contains(pid)) {
      if (d[at + 1] & 0x40 == 0) return false;
      _open.add(pid);
    }
    final print = _print(d, at);
    if (pcr != null) {
      _pcrPid ??= pid;
      if (pid == _pcrPid) {
        _lastPcr = pcr;
        // Para reconocer luego una ráfaga de lo ya entregado.
        _delivered.add(print);
        _deliveredOrder.add(print);
        if (_deliveredOrder.length > _history) {
          _delivered.remove(_deliveredOrder.removeAt(0));
        }
      }
    }
    _remember(_sent, print);
    final psi = pid == 0 || _pmts.contains(pid);
    final payload = control & 0x10 != 0;
    if (_rewrite) {
      final last = _cc[pid];
      final next = last == 255
          ? control & 0x0f
          : payload
              ? (last + 1) & 0x0f
              : last;
      d[at + 3] = (control & 0xf0) | next;
      _cc[pid] = next;
    } else if (payload || _cc[pid] == 255) {
      _cc[pid] = control & 0x0f;
    }
    if (psi && d[at + 1] & 0x40 != 0) _keepTable(d, at, pid);
    return true;
  }

  /// Buscando el punto. Verdadero si con este paquete ya se sigue (y este se
  /// entrega); si no, se descarta.
  bool _seek(Uint8List d, int at, int pid, int? pcr) {
    _seekPackets++;
    if (pid != _nullPid && _sent.length == _tail) {
      _remember(_seen, _print(d, at));
      if (_seen.length == _tail && _same() && _nearClock()) {
        // Este es el último que ya se entregó: se sigue con el siguiente.
        _done('exacto', gated: false);
        return false;
      }
    }
    final last = _lastPcr;
    if (last == null) {
      if (pcr == null && _seekPackets < 2000) return false;
      return _pass('sin_reloj');
    }
    if (_seekPackets > _seekLimit) return _pass('sin_punto');
    if (pcr == null || (_pcrPid != null && pid != _pcrPid)) return false;
    _seekPcr = pcr;
    var diff = (pcr - last) % _wrap;
    if (diff > _wrap ~/ 2) diff -= _wrap;
    _firstDiff ??= diff;
    if (diff.abs() > _comparable) return _pass('otro_reloj');
    if (diff <= 0) {
      // Lo que llega, ¿ya se entregó? Entonces es la ráfaga, llegue al ritmo
      // que llegue (una red lenta): se descarta hasta alcanzar al último.
      if (_delivered.contains(_print(d, at))) {
        _rateWall = _ratePcr = null;
        return false;
      }
      // No se reconoce (otro remultiplexado, o contenido nuevo). Una ráfaga
      // llega DEPRISA y alcanza al último entregado; si va a ritmo de emisión
      // y sigue por detrás, el proveedor ha reiniciado su reloj y es NUEVO.
      final now = _clock();
      final w0 = _rateWall, p0 = _ratePcr;
      if (w0 == null || p0 == null) {
        _rateWall = now;
        _ratePcr = pcr;
      } else if (now - w0 >= _rateWindow) {
        var advanced = (pcr - p0) % _wrap;
        if (advanced > _wrap ~/ 2) advanced -= _wrap;
        if (advanced ~/ 90 < (now - w0) * 3 ~/ 2) return _pass('reloj_reiniciado');
        _rateWall = now;
        _ratePcr = pcr;
      }
      return false;
    }
    _done('reloj', gated: true);
    return true;
  }

  void _done(String mode, {required bool gated}) {
    final first = _firstDiff ?? 0;
    _seeking = false;
    _gated = gated;
    if (gated) _rewrite = true;
    _open.clear();
    onEvent?.call('empalme', {
      'modo': mode,
      'descartado_ms': first < 0 ? -first ~/ 90 : 0,
      'hueco_ms': first > 0 ? first ~/ 90 : 0,
      'paquetes': _seekPackets,
    });
  }

  bool _pass(String why) {
    _seeking = false;
    _gated = true;
    _rewrite = true;
    _open.clear();
    _pcrPid = null;
    _lastPcr = null;
    onEvent?.call('discontinuidad', {'motivo': why});
    return true;
  }

  /// El reloj de lo que llega está donde se dejó (±1 s): unos paquetes iguales
  /// mucho antes (relleno que se repite) no son el punto.
  bool _nearClock() {
    final last = _lastPcr, now = _seekPcr;
    if (last == null) return true;
    if (now == null) return false;
    var diff = (now - last) % _wrap;
    if (diff > _wrap ~/ 2) diff -= _wrap;
    return diff.abs() <= 90000;
  }

  void _remember(List<int> ring, int print) {
    if (ring.length == _tail) ring.removeAt(0);
    ring.add(print);
  }

  bool _same() {
    for (var i = 0; i < _tail; i++) {
      if (_seen[i] != _sent[i]) return false;
    }
    return true;
  }

  /// Huella barata de un paquete: cabecera y una muestra del resto.
  int _print(Uint8List d, int at) {
    var h = 0x811c9dc5;
    for (var i = 1; i < 12; i++) {
      h = ((h ^ d[at + i]) * 0x01000193) & 0xffffffff;
    }
    for (var i = 12; i < packet; i += 7) {
      h = ((h ^ d[at + i]) * 0x01000193) & 0xffffffff;
    }
    return h;
  }
}
