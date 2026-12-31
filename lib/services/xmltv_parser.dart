import 'dart:convert';
import 'dart:typed_data';

import 'package:rensi_iptv/services/epg/single_byte_charsets.dart';

/// One parsed XMLTV programme (a guide entry for a channel over a time window).
class XmltvProgramme {
  final String channelId;
  final DateTime start; // UTC
  final DateTime stop; // UTC
  final String title;
  final String? description;

  const XmltvProgramme({
    required this.channelId,
    required this.start,
    required this.stop,
    required this.title,
    this.description,
  });
}

/// Un `<channel>` de la guía.
class XmltvChannel {
  const XmltvChannel(this.id, this.names, this.icon);
  final String id;

  /// Todos sus `<display-name>`, en orden.
  final List<String> names;
  final String? icon;
}

/// Bytes UTF-8 de un texto, sin copiar ni decodificar. Válidos SOLO durante la
/// llamada que los entrega: quien no necesite el texto no paga por él.
class XmltvText {
  Uint8List _bytes = Uint8List(256);
  int _length = 0;

  int get length => _length;
  bool get isEmpty => _length == 0;
  bool get isNotEmpty => _length != 0;
  int operator [](int i) => _bytes[i];

  void clear() => _length = 0;

  void addByte(int b) {
    if (_length == _bytes.length) _grow(_length + 1);
    _bytes[_length++] = b;
  }

  void addRange(Uint8List from, int start, int end) {
    final n = end - start;
    if (_length + n > _bytes.length) _grow(_length + n);
    _bytes.setRange(_length, _length + n, from, start);
    _length += n;
  }

  void addRune(int r) {
    if (r < 0x80) {
      addByte(r);
    } else if (r < 0x800) {
      addByte(0xC0 | r >> 6);
      addByte(0x80 | r & 0x3F);
    } else if (r < 0x10000) {
      addByte(0xE0 | r >> 12);
      addByte(0x80 | r >> 6 & 0x3F);
      addByte(0x80 | r & 0x3F);
    } else {
      addByte(0xF0 | r >> 18);
      addByte(0x80 | r >> 12 & 0x3F);
      addByte(0x80 | r >> 6 & 0x3F);
      addByte(0x80 | r & 0x3F);
    }
  }

  void _grow(int need) {
    var n = _bytes.length;
    while (n < need) {
      n *= 2;
    }
    _bytes = Uint8List(n)..setRange(0, _length, _bytes);
  }

  /// Quita el espacio de los extremos.
  void trim() {
    var a = 0, b = _length;
    while (a < b && _bytes[a] <= 0x20) {
      a++;
    }
    while (b > a && _bytes[b - 1] <= 0x20) {
      b--;
    }
    if (a > 0) _bytes.setRange(0, b - a, _bytes, a);
    _length = b - a;
  }

  @override
  String toString() =>
      utf8.decode(Uint8List.sublistView(_bytes, 0, _length),
          allowMalformed: true);
}

/// Analizador de XMLTV por EVENTOS: recibe trozos de bytes de cualquier tamaño
/// y avisa de cada canal y programa. Nunca tiene en memoria más que la etiqueta
/// en curso, así que una guía de cientos de MB cuesta lo mismo que una pequeña.
///
/// Es deliberadamente un explorador de bytes y no un analizador XML general: en
/// una TV de 32 bits crear un objeto por nodo es lo que hace inviable la guía.
class XmltvStreamParser {
  XmltvStreamParser({
    required this.onProgramme,
    this.onChannel,
    this.accept,
    this.language,
  });

  /// [stop] es 0 cuando la guía no lo dice (termina donde empieza el
  /// siguiente). Tiempos en segundos UTC.
  final void Function(String channel, int start, int stop, XmltvText title,
      XmltvText subtitle, XmltvText description) onProgramme;
  final void Function(XmltvChannel channel)? onChannel;

  /// Se pregunta con solo la etiqueta de apertura; con false, los textos del
  /// programa ni se copian.
  final bool Function(String channel, int start, int stop)? accept;

  /// Idioma preferido cuando un programa trae varios títulos.
  final String? language;

  /// Una etiqueta mayor que esto no es una guía.
  static const int maxToken = 4 * 1024 * 1024;

  Uint8List _buf = Uint8List(128 * 1024);
  int _len = 0;
  int _pos = 0;

  bool _started = false;
  bool _sawTv = false;
  bool _closedTv = false;

  /// Se vio el cierre `</tv>`: la descarga llegó entera.
  bool get isComplete => _closedTv;

  /// El documento es una guía XMLTV (aunque no tenga programas).
  bool get isXmltv => _sawTv;

  // Elemento en curso.
  static const int _none = 0, _inChannel = 1, _inProgramme = 2, _skip = 3;
  int _scope = _none;
  String _channel = '';
  int _start = 0, _stop = 0;
  final XmltvText _title = XmltvText();
  final XmltvText _subtitle = XmltvText();
  final XmltvText _desc = XmltvText();
  final XmltvText _name = XmltvText();
  final XmltvText _spare = XmltvText();
  bool _titleMatches = false, _subtitleMatches = false, _descMatches = false;
  List<String> _names = [];
  String? _icon;

  /// Destino del texto en curso, o null si no interesa.
  XmltvText? _sink;

  /// Codificación declarada de un byte por carácter; null = UTF-8.
  List<int>? _charset;
  int _utf16 = 0; // 1 = LE, 2 = BE
  int _odd = -1;
  int _surrogate = 0;

  void add(List<int> chunk) {
    if (chunk.isEmpty) return;
    if (!_started) {
      _started = true;
      if (chunk.length >= 2) {
        if (chunk[0] == 0xFF && chunk[1] == 0xFE) _utf16 = 1;
        if (chunk[0] == 0xFE && chunk[1] == 0xFF) _utf16 = 2;
      }
    }
    _append(_utf16 == 0 ? chunk : _fromUtf16(chunk));
    _process(false);
  }

  void close() => _process(true);

  void _append(List<int> chunk) {
    // Lo ya consumido se descarta antes de pedir más sitio.
    if (_pos > 0) {
      _buf.setRange(0, _len - _pos, _buf, _pos);
      _len -= _pos;
      _pos = 0;
    }
    final need = _len + chunk.length;
    if (need > _buf.length) {
      var n = _buf.length;
      while (n < need) {
        n *= 2;
      }
      _buf = Uint8List(n)..setRange(0, _len, _buf);
    }
    _buf.setRange(_len, need, chunk);
    _len = need;
  }

  List<int> _fromUtf16(List<int> chunk) {
    final out = _spare..clear();
    for (final b in chunk) {
      if (_odd < 0) {
        _odd = b;
        continue;
      }
      final unit = _utf16 == 1 ? _odd | b << 8 : _odd << 8 | b;
      _odd = -1;
      if (unit == 0xFEFF) continue;
      if (unit >= 0xD800 && unit < 0xDC00) {
        _surrogate = unit;
      } else if (unit >= 0xDC00 && unit < 0xE000 && _surrogate != 0) {
        out.addRune(
            0x10000 + ((_surrogate - 0xD800) << 10) + (unit - 0xDC00));
        _surrogate = 0;
      } else {
        out.addRune(unit);
      }
    }
    return Uint8List.sublistView(out._bytes, 0, out._length);
  }

  void _process(bool last) {
    final buf = _buf;
    final len = _len;
    var pos = _pos;
    while (pos < len) {
      if (buf[pos] != 0x3C /* < */) {
        var lt = pos;
        while (lt < len && buf[lt] != 0x3C) {
          lt++;
        }
        final sink = _sink;
        if (lt == len && !last && sink != null) {
          // Una entidad puede haber quedado partida entre dos trozos.
          var end = len;
          for (var i = len - 1; i >= pos && i > len - 14; i--) {
            if (buf[i] == 0x26 /* & */) {
              end = i;
              break;
            }
            if (buf[i] == 0x3B /* ; */) break;
          }
          _text(sink, buf, pos, end);
          pos = end;
          break;
        }
        if (sink != null) _text(sink, buf, pos, lt);
        pos = lt;
        continue;
      }
      final next = _tag(buf, pos, len);
      if (next < 0) {
        if (len - pos > maxToken) {
          throw const FormatException('XMLTV token too large');
        }
        break;
      }
      pos = next;
    }
    _pos = pos;
  }

  /// Consume lo que empieza en `<`. Devuelve dónde sigue, o −1 si falta texto.
  int _tag(Uint8List b, int pos, int len) {
    if (pos + 1 >= len) return -1;
    final c = b[pos + 1];
    if (c == 0x21 /* ! */) {
      if (pos + 3 >= len) return -1;
      if (b[pos + 2] == 0x2D && b[pos + 3] == 0x2D) {
        final end = _find3(b, pos + 4, len, 0x2D, 0x2D, 0x3E);
        return end < 0 ? -1 : end + 3;
      }
      if (b[pos + 2] == 0x5B /* [ */) {
        if (pos + 9 > len) return -1;
        final end = _find3(b, pos + 9, len, 0x5D, 0x5D, 0x3E);
        if (end < 0) return -1;
        final sink = _sink;
        if (sink != null) _raw(sink, b, pos + 9, end);
        return end + 3;
      }
      // DOCTYPE, quizá con definiciones entre corchetes.
      var depth = 0;
      for (var i = pos + 2; i < len; i++) {
        final x = b[i];
        if (x == 0x5B) depth++;
        if (x == 0x5D) depth--;
        if (x == 0x3E && depth <= 0) return i + 1;
      }
      return -1;
    }
    if (c == 0x3F /* ? */) {
      for (var i = pos + 2; i + 1 < len; i++) {
        if (b[i] == 0x3F && b[i + 1] == 0x3E) {
          _declaration(b, pos, i);
          return i + 2;
        }
      }
      return -1;
    }
    if (c == 0x2F /* / */) {
      var i = pos + 2;
      while (i < len && b[i] != 0x3E) {
        i++;
      }
      if (i == len) return -1;
      _close(b, pos + 2, i);
      return i + 1;
    }
    var quote = 0;
    for (var i = pos + 1; i < len; i++) {
      final x = b[i];
      if (quote != 0) {
        if (x == quote) quote = 0;
      } else if (x == 0x22 || x == 0x27) {
        quote = x;
      } else if (x == 0x3E) {
        final selfClosing = b[i - 1] == 0x2F;
        _open(b, pos + 1, selfClosing ? i - 1 : i, selfClosing);
        return i + 1;
      }
    }
    return -1;
  }

  static int _find3(Uint8List b, int from, int len, int x, int y, int z) {
    for (var i = from; i + 2 < len; i++) {
      if (b[i] == x && b[i + 1] == y && b[i + 2] == z) return i;
    }
    return -1;
  }

  static bool _is(Uint8List b, int from, int to, String name) {
    if (to - from != name.length) return false;
    for (var i = 0; i < name.length; i++) {
      if (b[from + i] != name.codeUnitAt(i)) return false;
    }
    return true;
  }

  void _declaration(Uint8List b, int from, int to) {
    if (_utf16 != 0) return;
    final s = String.fromCharCodes(b, from, to).toLowerCase();
    final m = RegExp('encoding\\s*=\\s*["\']([^"\']+)').firstMatch(s);
    _charset = singleByteCharset(m?.group(1) ?? '');
  }

  void _open(Uint8List b, int from, int to, bool selfClosing) {
    var n = from;
    while (n < to && b[n] > 0x20) {
      n++;
    }
    switch (_scope) {
      case _none:
        if (_is(b, from, n, 'programme')) {
          _sawTv = true;
          _openProgramme(b, n, to, selfClosing);
        } else if (_is(b, from, n, 'channel')) {
          _sawTv = true;
          if (selfClosing) return;
          _channel = _attribute(b, n, to, 'id') ?? '';
          _names = [];
          _icon = null;
          _scope = _inChannel;
        } else if (_is(b, from, n, 'tv')) {
          _sawTv = true;
          if (selfClosing) _closedTv = true;
        }
      case _inChannel:
        if (_is(b, from, n, 'display-name')) {
          if (!selfClosing) _sink = _name..clear();
        } else if (_is(b, from, n, 'icon')) {
          _icon ??= _attribute(b, n, to, 'src');
        }
      case _inProgramme:
        if (selfClosing) return;
        if (_is(b, from, n, 'title')) {
          _titleMatches = _choose(b, n, to, _title, _titleMatches);
        } else if (_is(b, from, n, 'sub-title')) {
          _subtitleMatches = _choose(b, n, to, _subtitle, _subtitleMatches);
        } else if (_is(b, from, n, 'desc')) {
          _descMatches = _choose(b, n, to, _desc, _descMatches);
        }
    }
  }

  /// Con varios idiomas se queda el preferido; si no está, el primero.
  bool _choose(
      Uint8List b, int from, int to, XmltvText field, bool alreadyMatches) {
    final wanted = language;
    final lang = wanted == null ? null : _attribute(b, from, to, 'lang');
    final matches =
        lang != null && lang.toLowerCase().startsWith(wanted!.toLowerCase());
    if (field.isEmpty || (matches && !alreadyMatches)) {
      field.clear();
      _sink = field;
      return matches;
    }
    return alreadyMatches;
  }

  void _openProgramme(Uint8List b, int from, int to, bool selfClosing) {
    if (selfClosing) return;
    _scope = _skip;
    final channel = _attribute(b, from, to, 'channel');
    final start = _time(b, from, to, 'start');
    if (channel == null || channel.isEmpty || start == null) return;
    final stop = _time(b, from, to, 'stop');
    // Un final ilegible o anterior al principio es un programa roto; que NO
    // haya final es legal en XMLTV.
    if (stop == null && _attribute(b, from, to, 'stop') != null) return;
    if (stop != null && stop <= start) return;
    if (accept != null && !accept!(channel, start, stop ?? 0)) return;
    _channel = channel;
    _start = start;
    _stop = stop ?? 0;
    _title.clear();
    _subtitle.clear();
    _desc.clear();
    _titleMatches = _subtitleMatches = _descMatches = false;
    _scope = _inProgramme;
  }

  void _close(Uint8List b, int from, int to) {
    while (to > from && b[to - 1] <= 0x20) {
      to--;
    }
    final sink = _sink;
    if (sink != null) {
      sink.trim();
      _sink = null;
      if (identical(sink, _name) && sink.isNotEmpty) {
        _repair(sink);
        _names.add(sink.toString());
      }
    }
    switch (_scope) {
      case _inProgramme:
        if (_is(b, from, to, 'programme')) {
          _scope = _none;
          if (_title.isNotEmpty) {
            _repair(_title);
            _repair(_subtitle);
            _repair(_desc);
            onProgramme(_channel, _start, _stop, _title, _subtitle, _desc);
          }
        }
      case _skip:
        if (_is(b, from, to, 'programme')) _scope = _none;
      case _inChannel:
        if (_is(b, from, to, 'channel')) {
          _scope = _none;
          if (_channel.isNotEmpty) {
            onChannel?.call(XmltvChannel(_channel, _names, _icon));
          }
        }
      default:
        if (_is(b, from, to, 'tv')) _closedTv = true;
    }
  }

  /// Copia texto, resolviendo entidades y la codificación.
  void _text(XmltvText out, Uint8List b, int from, int to) {
    var run = from;
    for (var i = from; i < to; i++) {
      if (b[i] != 0x26) continue;
      var end = i + 1;
      while (end < to && end - i < 12 && b[end] != 0x3B) {
        end++;
      }
      if (end >= to || b[end] != 0x3B) continue; // un & suelto: se deja
      final rune = _entity(b, i + 1, end);
      if (rune == null) continue;
      _raw(out, b, run, i);
      out.addRune(rune);
      run = end + 1;
      i = end;
    }
    _raw(out, b, run, to);
  }

  void _raw(XmltvText out, Uint8List b, int from, int to) {
    final table = _charset;
    if (table == null) {
      out.addRange(b, from, to);
      return;
    }
    for (var i = from; i < to; i++) {
      final x = b[i];
      out.addRune(x < 0x80 ? x : table[x - 0x80]);
    }
  }

  /// Se mira con el texto entero: a mitad de descarga, un carácter partido entre
  /// dos trozos parecería un error.
  void _repair(XmltvText t) {
    if (_charset != null || !_notUtf8(t._bytes, 0, t._length)) return;
    final raw = Uint8List.fromList(Uint8List.sublistView(t._bytes, 0, t._length));
    t.clear();
    for (final x in raw) {
      t.addRune(x < 0x80 ? x : windows1252[x - 0x80]);
    }
  }

  /// No declara nada (o dice UTF-8) pero trae Latin-1: bytes altos sueltos y
  /// ninguna secuencia UTF-8 buena. Con una buena, es UTF-8 con algo roto.
  static bool _notUtf8(Uint8List b, int from, int to) {
    var bad = false;
    for (var i = from; i < to; i++) {
      final x = b[i];
      if (x < 0x80) continue;
      final more = x >= 0xC2 && x < 0xE0
          ? 1
          : x >= 0xE0 && x < 0xF0
              ? 2
              : x >= 0xF0 && x < 0xF5
                  ? 3
                  : 0;
      var n = 0;
      while (n < more && i + n + 1 < to && b[i + n + 1] & 0xC0 == 0x80) {
        n++;
      }
      if (more > 0 && n == more) return false;
      bad = true;
    }
    return bad;
  }

  static int? _entity(Uint8List b, int from, int to) {
    if (from >= to) return null;
    if (b[from] == 0x23 /* # */) {
      final s = String.fromCharCodes(b, from + 1, to);
      final r = s.startsWith('x') || s.startsWith('X')
          ? int.tryParse(s.substring(1), radix: 16)
          : int.tryParse(s);
      return r == null || r <= 0 || r > 0x10FFFF || (r >= 0xD800 && r < 0xE000)
          ? null
          : r;
    }
    if (_is(b, from, to, 'amp')) return 0x26;
    if (_is(b, from, to, 'lt')) return 0x3C;
    if (_is(b, from, to, 'gt')) return 0x3E;
    if (_is(b, from, to, 'quot')) return 0x22;
    if (_is(b, from, to, 'apos')) return 0x27;
    if (_is(b, from, to, 'nbsp')) return 0x20;
    return null;
  }

  // --- Atributos --------------------------------------------------------------

  int _valueFrom = 0, _valueTo = 0;

  /// Localiza el valor de [name]; lo deja en [_valueFrom]/[_valueTo].
  bool _seek(Uint8List b, int from, int to, String name) {
    var i = from;
    while (i < to) {
      while (i < to && b[i] <= 0x20) {
        i++;
      }
      final n = i;
      while (i < to && b[i] != 0x3D && b[i] > 0x20) {
        i++;
      }
      final nameEnd = i;
      while (i < to && b[i] <= 0x20) {
        i++;
      }
      if (i >= to || b[i] != 0x3D) continue;
      i++;
      while (i < to && b[i] <= 0x20) {
        i++;
      }
      if (i >= to) return false;
      final quote = b[i];
      if (quote != 0x22 && quote != 0x27) return false;
      final v = ++i;
      while (i < to && b[i] != quote) {
        i++;
      }
      if (_is(b, n, nameEnd, name)) {
        _valueFrom = v;
        _valueTo = i;
        return true;
      }
      i++;
    }
    return false;
  }

  final XmltvText _attr = XmltvText();

  String? _attribute(Uint8List b, int from, int to, String name) {
    if (!_seek(b, from, to, name)) return null;
    _attr.clear();
    _text(_attr, b, _valueFrom, _valueTo);
    _attr.trim();
    _repair(_attr);
    return _attr.toString();
  }

  int? _time(Uint8List b, int from, int to, String name) =>
      _seek(b, from, to, name) ? _parseTime(b, _valueFrom, _valueTo) : null;

  // El mismo día se repite miles de veces seguidas.
  static int _dayKey = -1, _daySeconds = 0;

  /// `YYYYMMDDHHMM[SS]` y, si acaso, `+HHMM`, `+HH:MM`, `Z`, `UTC` o `GMT`.
  /// Sin desfase es UTC. Segundos desde 1970, o null.
  static int? _parseTime(Uint8List b, int from, int to) {
    while (from < to && b[from] <= 0x20) {
      from++;
    }
    var digits = 0;
    while (from + digits < to && digits < 14) {
      final d = b[from + digits] - 0x30;
      if (d < 0 || d > 9) break;
      digits++;
    }
    if (digits != 14 && digits != 12) return null;
    int two(int at) => (b[from + at] - 0x30) * 10 + b[from + at + 1] - 0x30;
    final year = two(0) * 100 + two(2), month = two(4), day = two(6);
    final hour = two(8), minute = two(10), second = digits == 14 ? two(12) : 0;
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    if (hour > 24 || minute > 59 || second > 60) return null;
    final key = year * 512 + month * 32 + day;
    if (key != _dayKey) {
      _daySeconds =
          DateTime.utc(year, month, day).millisecondsSinceEpoch ~/ 1000;
      _dayKey = key;
    }
    final base = _daySeconds + hour * 3600 + minute * 60 + second;
    var i = from + digits;
    while (i < to && b[i] <= 0x20) {
      i++;
    }
    if (i >= to || (b[i] != 0x2B && b[i] != 0x2D)) return base;
    final sign = b[i] == 0x2D ? -1 : 1;
    var value = 0, n = 0;
    for (i++; i < to && n < 4; i++) {
      if (b[i] == 0x3A) continue;
      final d = b[i] - 0x30;
      if (d < 0 || d > 9) break;
      value = value * 10 + d;
      n++;
    }
    if (n <= 2) value *= 100;
    return base - sign * (value ~/ 100 * 3600 + value % 100 * 60);
  }
}

/// Parses an XMLTV document (the standard external EPG format) into programmes.
/// Lenient by design — a real-world XMLTV feed is large and often has partial
/// entries, so anything missing a channel/start/stop/title is skipped rather
/// than aborting the whole guide.
///
/// Solo para documentos pequeños ya en memoria: la ingesta real usa
/// [XmltvStreamParser].
class XmltvParser {
  static List<XmltvProgramme> parse(String xmlString) {
    final out = <XmltvProgramme>[];
    DateTime utc(int s) =>
        DateTime.fromMillisecondsSinceEpoch(s * 1000, isUtc: true);
    XmltvStreamParser(
      onProgramme: (channel, start, stop, title, subtitle, desc) {
        if (stop == 0) return;
        out.add(XmltvProgramme(
          channelId: channel,
          start: utc(start),
          stop: utc(stop),
          title: title.toString(),
          description: desc.isEmpty ? null : desc.toString(),
        ));
      },
    )
      ..add(utf8.encode(xmlString))
      ..close();
    return out;
  }

  /// XMLTV time: `YYYYMMDDHHMMSS` optionally followed by a ` +ZZZZ`/`-ZZZZ`
  /// offset. Returns the instant in UTC (offset applied), or null if malformed.
  static DateTime? parseXmltvTime(String s) {
    final b = Uint8List.fromList(utf8.encode(s));
    final t = XmltvStreamParser._parseTime(b, 0, b.length);
    return t == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(t * 1000, isUtc: true);
  }
}
