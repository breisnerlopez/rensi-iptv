import 'dart:math' as math;
import 'dart:typed_data';

/// Descompresor de `.xz` por trozos (LZMA2, el único filtro que usan las guías).
///
/// Recibe bytes con [add] y entrega los descomprimidos en [onData], de 64 KB
/// como mucho. La memoria es el diccionario del archivo: 8 MB con la compresión
/// por defecto de `xz`; se rechaza más de [maxDictionary].
///
/// No comprueba las sumas CRC: un archivo dañado falla al analizarlo.
class XzDecoder {
  XzDecoder(this.onData);

  /// El buffer entregado se reutiliza: hay que consumirlo en la llamada.
  final void Function(Uint8List data) onData;

  static const int maxDictionary = 64 * 1024 * 1024;

  Uint8List _in = Uint8List(80 * 1024);
  int _len = 0, _pos = 0;

  static const int _streamHeader = 0,
      _blockHeader = 1,
      _chunk = 2,
      _blockEnd = 3,
      _index = 4,
      _footer = 5;
  int _state = _streamHeader;
  int _checkSize = 0;
  int _blockBytes = 0; // comprimidos del bloque, para el relleno a 4
  bool _finished = false;

  // Índice: registros pendientes y posición.
  int _indexBytes = 0, _indexLeft = -1;

  _Lzma? _lzma;

  void add(List<int> data) {
    if (_pos > 0) {
      _in.setRange(0, _len - _pos, _in, _pos);
      _len -= _pos;
      _pos = 0;
    }
    final need = _len + data.length;
    if (need > _in.length) {
      _in = Uint8List(math.max(need, _in.length * 2))..setRange(0, _len, _in);
    }
    _in.setRange(_len, need, data);
    _len = need;
    while (_step()) {}
  }

  void close() {
    if (!_finished) throw const FormatException('xz: truncated');
  }

  int get _left => _len - _pos;

  /// Avanza una pieza. False = hacen falta más bytes.
  bool _step() {
    switch (_state) {
      case _streamHeader:
        // Entre flujos concatenados puede haber relleno de ceros.
        while (_finished && _left >= 4 && _in[_pos] == 0) {
          _pos += 4;
        }
        if (_left < 12) return false;
        const magic = [0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00];
        for (var i = 0; i < 6; i++) {
          if (_in[_pos + i] != magic[i]) {
            throw const FormatException('xz: bad magic');
          }
        }
        final check = _in[_pos + 7] & 0x0F;
        _checkSize = check == 0 ? 0 : 4 << ((check - 1) ~/ 3);
        _pos += 12;
        _finished = false;
        _state = _blockHeader;
        return true;
      case _blockHeader:
        if (_left < 1) return false;
        if (_in[_pos] == 0) {
          _pos++;
          _indexBytes = 1;
          _indexLeft = -1;
          _state = _index;
          return true;
        }
        final size = (_in[_pos] + 1) * 4;
        if (_left < size) return false;
        _readBlockHeader(_pos, size);
        _pos += size;
        _blockBytes = 0;
        _state = _chunk;
        return true;
      case _chunk:
        return _readChunk();
      case _blockEnd:
        final pad = (4 - _blockBytes % 4) % 4;
        if (_left < pad + _checkSize) return false;
        _pos += pad + _checkSize;
        _state = _blockHeader;
        return true;
      case _index:
        // Número de registros y dos enteros por registro; no interesan.
        while (_indexLeft != 0) {
          final before = _pos;
          final v = _varint();
          if (v < 0) {
            _pos = before;
            return false;
          }
          _indexBytes += _pos - before;
          _indexLeft = _indexLeft < 0 ? v * 2 : _indexLeft - 1;
        }
        final tail = (4 - _indexBytes % 4) % 4 + 4;
        if (_left < tail) return false;
        _pos += tail;
        _state = _footer;
        return true;
      default:
        if (_left < 12) return false;
        _pos += 12;
        _finished = true;
        _state = _streamHeader;
        return true;
    }
  }

  int _varint() {
    var v = 0;
    for (var i = 0; i < 9; i++) {
      if (_pos >= _len) return -1;
      final b = _in[_pos++];
      v |= (b & 0x7F) << (7 * i);
      if (b & 0x80 == 0) return v;
    }
    throw const FormatException('xz: bad integer');
  }

  void _readBlockHeader(int at, int size) {
    final flags = _in[at + 1];
    if (flags & 0x03 != 0) throw const FormatException('xz: filter chain');
    final save = _pos;
    _pos = at + 2;
    if (flags & 0x40 != 0) _varint();
    if (flags & 0x80 != 0) _varint();
    final id = _varint();
    final props = _varint();
    if (id != 0x21 || props != 1) throw const FormatException('xz: filter');
    final bits = _in[_pos] & 0x3F;
    _pos = save;
    final dict = bits >= 40 ? 1 << 40 : (2 | (bits & 1)) << (bits ~/ 2 + 11);
    if (dict > maxDictionary) throw const FormatException('xz: dictionary');
    _lzma = _Lzma(dict, onData);
  }

  bool _readChunk() {
    if (_left < 1) return false;
    final control = _in[_pos];
    final lzma = _lzma!;
    if (control == 0) {
      _pos++;
      _blockBytes++;
      lzma.flush();
      _state = _blockEnd;
      return true;
    }
    if (control < 0x80) {
      if (control > 2) throw const FormatException('xz: control');
      if (_left < 3) return false;
      final size = (_in[_pos + 1] << 8 | _in[_pos + 2]) + 1;
      if (_left < 3 + size) return false;
      if (control == 1) lzma.resetDictionary();
      lzma.copy(_in, _pos + 3, size);
      _pos += 3 + size;
      _blockBytes += 3 + size;
      return true;
    }
    if (_left < 6) return false;
    final unpacked =
        ((control & 0x1F) << 16 | _in[_pos + 1] << 8 | _in[_pos + 2]) + 1;
    final packed = (_in[_pos + 3] << 8 | _in[_pos + 4]) + 1;
    final reset = control >> 5 & 3;
    final header = reset >= 2 ? 6 : 5;
    if (_left < header + packed) return false;
    if (reset == 3) lzma.resetDictionary();
    if (reset >= 2) lzma.setProperties(_in[_pos + 5]);
    if (reset >= 1) lzma.resetState();
    lzma.decode(_in, _pos + header, packed, unpacked);
    _pos += header + packed;
    _blockBytes += header + packed;
    return true;
  }
}

class _Lzma {
  _Lzma(this.dictSize, this.onData)
      : _dict = Uint8List(math.min(dictSize, 256 * 1024));

  final int dictSize;
  final void Function(Uint8List) onData;

  // Crece hasta [dictSize]: una guía pequeña no paga 64 MB.
  Uint8List _dict;
  int _at = 0; // siguiente posición a escribir
  int _full = 0; // bytes válidos hacia atrás
  int _sent = 0; // desde aquí hasta _at, sin entregar

  static const int _flushEvery = 64 * 1024;

  int _lc = 3, _lp = 0, _pb = 2;
  int _state = 0, _rep0 = 0, _rep1 = 0, _rep2 = 0, _rep3 = 0;

  static const int _half = 1024;
  Uint16List _literal = Uint16List(0x300 << 3);
  final Uint16List _isMatch = Uint16List(12 << 4);
  final Uint16List _isRep = Uint16List(12);
  final Uint16List _isRep0 = Uint16List(12);
  final Uint16List _isRep1 = Uint16List(12);
  final Uint16List _isRep2 = Uint16List(12);
  final Uint16List _isRep0Long = Uint16List(12 << 4);
  final Uint16List _slot = Uint16List(4 << 6);
  final Uint16List _special = Uint16List(128);
  final Uint16List _align = Uint16List(16);
  final Uint16List _matchLen = Uint16List(_lenProbs);
  final Uint16List _repLen = Uint16List(_lenProbs);

  // elección(2) + baja(16×8) + media(16×8) + alta(256)
  static const int _lenProbs = 2 + 128 + 128 + 256;

  void resetDictionary() {
    flush();
    _at = _sent = _full = 0;
  }

  void setProperties(int byte) {
    if (byte >= 225) throw const FormatException('xz: properties');
    _pb = byte ~/ 45;
    _lp = byte % 45 ~/ 9;
    _lc = byte % 9;
    if (_lc + _lp > 4) throw const FormatException('xz: properties');
    final size = 0x300 << (_lc + _lp);
    if (_literal.length != size) _literal = Uint16List(size);
  }

  void resetState() {
    _state = _rep0 = _rep1 = _rep2 = _rep3 = 0;
    for (final p in [
      _literal, _isMatch, _isRep, _isRep0, _isRep1, _isRep2, _isRep0Long, //
      _slot, _special, _align, _matchLen, _repLen,
    ]) {
      p.fillRange(0, p.length, _half);
    }
  }

  void flush() {
    if (_at > _sent) onData(Uint8List.sublistView(_dict, _sent, _at));
    _sent = _at;
  }

  /// Sitio para un byte más: agranda el diccionario o da la vuelta.
  @pragma('vm:prefer-inline')
  void _put(int b) {
    if (_at == _dict.length) _wrap();
    _dict[_at++] = b;
    if (_full < dictSize) _full++;
    if (_at - _sent == _flushEvery) flush();
  }

  void _wrap() {
    if (_dict.length < dictSize) {
      _dict = Uint8List(math.min(dictSize, _dict.length * 2))
        ..setRange(0, _at, _dict);
    } else {
      flush();
      _at = _sent = 0;
    }
  }

  @pragma('vm:prefer-inline')
  int _back(int distance) {
    var i = _at - distance - 1;
    if (i < 0) i += _dict.length;
    return _dict[i];
  }

  void copy(Uint8List from, int at, int size) {
    for (var i = 0; i < size; i++) {
      _put(from[at + i]);
    }
  }

  // --- Decodificador de rango ---------------------------------------------------

  late Uint8List _src;
  int _srcAt = 0, _srcEnd = 0;
  int _range = 0, _code = 0;

  @pragma('vm:prefer-inline')
  void _normalize() {
    if (_range < 0x1000000) {
      if (_srcAt >= _srcEnd) throw const FormatException('xz: data');
      _range = _range << 8 & 0xFFFFFFFF;
      _code = (_code << 8 | _src[_srcAt++]) & 0xFFFFFFFF;
    }
  }

  @pragma('vm:prefer-inline')
  int _bit(Uint16List probs, int i) {
    _normalize();
    final p = probs[i];
    final bound = (_range >> 11) * p;
    if (_code < bound) {
      _range = bound;
      probs[i] = p + ((2048 - p) >> 5);
      return 0;
    }
    _range -= bound;
    _code -= bound;
    probs[i] = p - (p >> 5);
    return 1;
  }

  int _tree(Uint16List probs, int base, int bits) {
    var m = 1;
    for (var i = 0; i < bits; i++) {
      m = m << 1 | _bit(probs, base + m);
    }
    return m - (1 << bits);
  }

  int _reverse(Uint16List probs, int base, int bits) {
    var m = 1, v = 0;
    for (var i = 0; i < bits; i++) {
      final b = _bit(probs, base + m);
      m = m << 1 | b;
      v |= b << i;
    }
    return v;
  }

  int _length(Uint16List p, int posState) {
    if (_bit(p, 0) == 0) return 2 + _tree(p, 2 + (posState << 3), 3);
    if (_bit(p, 1) == 0) return 10 + _tree(p, 130 + (posState << 3), 3);
    return 18 + _tree(p, 258, 8);
  }

  // Bytes producidos desde el último reinicio del diccionario, módulo 16: es
  // todo lo que los contextos necesitan de la posición.
  int _count = 0;

  void decode(Uint8List src, int at, int packed, int unpacked) {
    _src = src;
    _srcAt = at + 5;
    _srcEnd = at + packed;
    _range = 0xFFFFFFFF;
    _code = src[at + 1] << 24 | src[at + 2] << 16 | src[at + 3] << 8 | src[at + 4];
    final pbMask = (1 << _pb) - 1, lpMask = (1 << _lp) - 1;
    var left = unpacked;
    if (_full == 0) _count = 0;
    while (left > 0) {
      final posState = _count & pbMask;
      if (_bit(_isMatch, (_state << 4) + posState) == 0) {
        final prev = _full == 0 ? 0 : _back(0);
        final base =
            0x300 * (((_count & lpMask) << _lc) + (prev >> (8 - _lc)));
        var symbol = 1;
        if (_state >= 7) {
          var match = _back(_rep0);
          do {
            final mbit = match >> 7 & 1;
            match <<= 1;
            final b = _bit(_literal, base + ((1 + mbit) << 8) + symbol);
            symbol = symbol << 1 | b;
            if (mbit != b) break;
          } while (symbol < 0x100);
        }
        while (symbol < 0x100) {
          symbol = symbol << 1 | _bit(_literal, base + symbol);
        }
        _put(symbol & 0xFF);
        _count++;
        left--;
        _state = _state < 4 ? 0 : (_state < 10 ? _state - 3 : _state - 6);
        continue;
      }
      int length;
      if (_bit(_isRep, _state) != 0) {
        if (_bit(_isRep0, _state) == 0) {
          if (_bit(_isRep0Long, (_state << 4) + posState) == 0) {
            _state = _state < 7 ? 9 : 11;
            _check(_rep0);
            _put(_back(_rep0));
            _count++;
            left--;
            continue;
          }
        } else {
          int distance;
          if (_bit(_isRep1, _state) == 0) {
            distance = _rep1;
          } else {
            if (_bit(_isRep2, _state) == 0) {
              distance = _rep2;
            } else {
              distance = _rep3;
              _rep3 = _rep2;
            }
            _rep2 = _rep1;
          }
          _rep1 = _rep0;
          _rep0 = distance;
        }
        length = _length(_repLen, posState);
        _state = _state < 7 ? 8 : 11;
      } else {
        _rep3 = _rep2;
        _rep2 = _rep1;
        _rep1 = _rep0;
        length = _length(_matchLen, posState);
        _state = _state < 7 ? 7 : 10;
        _rep0 = _distance(length);
      }
      _check(_rep0);
      if (length > left) throw const FormatException('xz: match');
      for (var i = 0; i < length; i++) {
        _put(_back(_rep0));
      }
      _count += length;
      left -= length;
    }
    // Lo descomprimido se entrega ya: el lector no espera al final del bloque.
    flush();
  }

  void _check(int distance) {
    if (distance >= _full) throw const FormatException('xz: distance');
  }

  int _distance(int length) {
    final slot = _tree(_slot, math.min(length - 2, 3) << 6, 6);
    if (slot < 4) return slot;
    final direct = (slot >> 1) - 1;
    final base = (2 | slot & 1) << direct;
    if (slot < 14) return base + _reverse(_special, base - slot, direct);
    var v = 0;
    for (var i = 0; i < direct - 4; i++) {
      _normalize();
      _range >>= 1;
      if (_code >= _range) {
        _code -= _range;
        v = v << 1 | 1;
      } else {
        v <<= 1;
      }
    }
    return base + (v << 4) + _reverse(_align, 0, 4);
  }
}
