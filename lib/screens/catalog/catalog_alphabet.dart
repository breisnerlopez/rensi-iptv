import 'dart:math' as math;

import 'package:rensi_iptv/repositories/catalog_repository.dart';

/// Letras que se ofrecen para saltar: las del alfabeto del idioma de la app y
/// «#» para todo lo demás. Un catálogo real mezcla quince alfabetos; con todas
/// sus iniciales la tira tenía 57 entradas y no se leía.
///
/// - Otro alfabeto con más del 20 % de los títulos lleva UNA entrada con su
///   nombre corto.
/// - Si la app está en un idioma no latino y el catálogo apenas tiene títulos en
///   él, mandan las letras latinas: las suyas no llevarían a ningún sitio.
class CatalogAlphabet {
  /// [raw]: iniciales reales con su recuento, en el orden de la lista.
  factory CatalogAlphabet(List<CatalogLetter> raw, String language) {
    final total = raw.fold(0, (n, l) => n + l.count);
    if (total == 0) return CatalogAlphabet._(const [], const []);
    final perScript = <_Script, int>{};
    for (final l in raw) {
      perScript.update(
        _scriptOf(l.label),
        (n) => n + l.count,
        ifAbsent: () => l.count,
      );
    }
    bool big(_Script s) => (perScript[s] ?? 0) * 5 > total;

    final own = switch (language) {
      'ru' => _Script.cyrillic,
      'ar' => _Script.arabic,
      'hi' => _Script.devanagari,
      _ => _Script.latin,
    };
    final main = own == _Script.latin || big(own) ? own : _Script.latin;
    final alphabet = switch (main) {
      _Script.cyrillic => _cyrillic.split(''),
      _Script.arabic => _arabic.split(''),
      _Script.devanagari => _present(raw, main),
      _ => [
        for (var c = 0x41; c <= 0x5A; c++) ...[
          String.fromCharCode(c),
          if (c == 0x4E && language == 'es') 'Ñ',
        ],
      ],
    };
    final known = alphabet.toSet();

    String labelOf(String initial) {
      final script = _scriptOf(initial);
      if (script == main) {
        if (known.contains(initial)) return initial;
        final alike = _alike[initial];
        if (alike != null && known.contains(alike)) return alike;
        if (main == _Script.devanagari) {
          // Alfabeto agrupado: la inicial es de la última entrada anterior.
          return alphabet.lastWhere(
            (l) => l.compareTo(initial) <= 0,
            orElse: () => '#',
          );
        }
      } else if (script.short != null && big(script)) {
        return script.short!;
      }
      return '#';
    }

    // Tramos seguidos de la lista con la misma entrada. «#» suele tener dos:
    // cifras y signos al principio, y otros alfabetos al final.
    final runs = <_Run>[];
    for (final l in raw) {
      if (l.count == 0) continue;
      final label = labelOf(l.label);
      if (runs.isNotEmpty && runs.last.label == label) {
        runs.last.end = l.offset + l.count;
      } else {
        runs.add(_Run(label, l.offset, l.offset + l.count));
      }
    }
    int count(String label) => runs
        .where((r) => r.label == label)
        .fold(0, (n, r) => n + r.end - r.start);
    int? start(String label) =>
        runs.where((r) => r.label == label).firstOrNull?.start;

    // Una letra sin títulos lleva a la siguiente que tenga.
    final letters = <CatalogLetter>[];
    var next = total - 1;
    for (final l in alphabet.reversed) {
      next = start(l) ?? next;
      letters.insert(0, CatalogLetter(l, next, count(l)));
    }
    final foreign = [
      for (final s in _Script.values)
        if (s != main && s.short != null && big(s))
          CatalogLetter(s.short!, start(s.short!)!, count(s.short!)),
    ]..sort((a, b) => a.offset.compareTo(b.offset));
    final first = letters.where((l) => l.count > 0).firstOrNull?.offset ?? 0;
    return CatalogAlphabet._([
      CatalogLetter('#', start('#') ?? 0, count('#')),
      ...foreign.where((l) => l.offset < first),
      ...letters,
      ...foreign.where((l) => l.offset >= first),
    ], runs);
  }

  CatalogAlphabet._(this.letters, this._runs);

  static final CatalogAlphabet empty = CatalogAlphabet._(const [], const []);

  /// En el orden en que se muestran; las que no tienen títulos, con 0.
  final List<CatalogLetter> letters;
  final List<_Run> _runs;

  /// Entrada a la que pertenece el título en [index].
  String? labelAt(int index) {
    for (final r in _runs) {
      if (index < r.end) return r.label;
    }
    return null;
  }

  /// Dónde empieza [label]. Si [from] ya está en uno de sus tramos y hay otro
  /// después, el siguiente: así «#» repetido llega también a los del final.
  int? offsetOf(String label, {required int from}) {
    final mine = _runs.where((r) => r.label == label).toList();
    if (mine.isEmpty) {
      return letters.where((l) => l.label == label).firstOrNull?.offset;
    }
    final here = mine.indexWhere((r) => from >= r.start && from < r.end);
    return mine[here < 0 ? 0 : (here + 1) % mine.length].start;
  }

  /// Letras de la rusa que pueden empezar palabra.
  static const _cyrillic = 'АБВГДЕЖЗИЙКЛМНОПРСТУФХЦЧШЩЭЮЯ';
  static const _arabic = 'ابتثجحخدذرزسشصضطظعغفقكلمنهوي';
  static const _alike = {
    'Ñ': 'N', 'Ё': 'Е', //
    'أ': 'ا', 'إ': 'ا', 'آ': 'ا', 'ٱ': 'ا', 'ة': 'ه', 'ى': 'ي', 'ؤ': 'و',
    'ئ': 'ي',
  };

  /// Alfabetos sin una lista corta de iniciales: las que haya, agrupadas de
  /// modo que quepan en la tira con letra legible.
  static const _maxPresent = 28;
  static List<String> _present(List<CatalogLetter> raw, _Script script) {
    final all = [
      for (final l in raw)
        if (l.count > 0 && _scriptOf(l.label) == script) l.label,
    ]..sort();
    final group = math.max(1, (all.length / _maxPresent).ceil());
    return [for (var i = 0; i < all.length; i += group) all[i]];
  }

  static _Script _scriptOf(String initial) {
    if (initial.isEmpty) return _Script.other;
    final c = initial.runes.first;
    if (c >= 0x41 && c <= 0x5A || c == 0xD1) return _Script.latin;
    for (final s in _Script.values) {
      for (final (from, to) in s.ranges) {
        if (c >= from && c <= to) return s;
      }
    }
    return _Script.other;
  }
}

class _Run {
  _Run(this.label, this.start, this.end);
  final String label;
  final int start;
  int end;
}

enum _Script {
  latin('ABC', []),
  greek('ΑΒΓ', [(0x370, 0x3FF), (0x1F00, 0x1FFF)]),
  cyrillic('АБВ', [(0x400, 0x52F)]),
  hebrew('אבג', [(0x590, 0x5FF)]),
  arabic('أبج', [(0x600, 0x77F), (0xFB50, 0xFDFF), (0xFE70, 0xFEFF)]),
  devanagari('हिं', [(0x900, 0x97F)]),
  bengali('বাং', [(0x980, 0x9FF)]),
  tamil('தமி', [(0xB80, 0xBFF)]),
  telugu('తెలు', [(0xC00, 0xC7F)]),
  thai('ไทย', [(0xE00, 0xE7F)]),
  kana('かな', [(0x3040, 0x30FF)]),
  hangul('한글', [(0xAC00, 0xD7AF), (0x1100, 0x11FF)]),
  han('汉字', [(0x3400, 0x9FFF)]),
  other(null, []);

  const _Script(this.short, this.ranges);

  /// Su nombre en la tira.
  final String? short;
  final List<(int, int)> ranges;
}
