// Comprueba los fragmentos lib/l10n/src/<flujo>/<idioma>.arb. Uso:
//   dart tool/l10n_check.dart
//
// - Todos los idiomas tienen las mismas claves que el inglés, sin vacíos.
// - Los marcadores `{x}` son los mismos (ni faltan ni sobran), también dentro
//   de cada rama de un plural.
// - Todo plural tiene `other`, y no usa una forma que otra tapa.
// Sin dependencias. La misma lista la exige `test/l10n/arb_parity_test.dart`.
import 'dart:convert';
import 'dart:io';

void main() {
  final problems = checkL10n();
  problems.forEach(stderr.writeln);
  stdout.writeln('l10n_check: ${problems.length} problemas');
  if (problems.isNotEmpty) exit(1);
}

/// Un problema por línea, «flujo/idioma · clave: qué pasa».
List<String> checkL10n([String root = 'lib/l10n/src']) {
  final src = Directory(root);
  final out = <String>[];
  final langs = [
    for (final f in Directory('${src.path}/base').listSync().whereType<File>())
      if (f.path.endsWith('.arb'))
        f.uri.pathSegments.last.replaceAll('.arb', ''),
  ]..sort();
  final fragments = [
    for (final d in src.listSync().whereType<Directory>())
      d.uri.pathSegments.where((s) => s.isNotEmpty).last,
  ]..sort();
  for (final frag in fragments) {
    Map<String, dynamic>? read(String lang) {
      final f = File('${src.path}/$frag/$lang.arb');
      return f.existsSync()
          ? jsonDecode(f.readAsStringSync()) as Map<String, dynamic>
          : null;
    }

    final en = read('en');
    if (en == null) {
      out.add('$frag/en: falta el archivo');
      continue;
    }
    final keys = {for (final k in en.keys) if (!k.startsWith('@')) k};
    for (final lang in langs) {
      final own = read(lang);
      if (own == null) {
        out.add('$frag/$lang: falta el archivo');
        continue;
      }
      final has = {for (final k in own.keys) if (!k.startsWith('@')) k};
      for (final k in keys.difference(has)) {
        out.add('$frag/$lang · $k: falta');
      }
      for (final k in has.difference(keys)) {
        out.add('$frag/$lang · $k: no está en inglés');
      }
      for (final k in keys.intersection(has)) {
        for (final p in compareTexts('${en[k]}', '${own[k]}')) {
          out.add('$frag/$lang · $k: $p');
        }
      }
    }
  }
  return out;
}

/// Qué le pasa a [text] como traducción de [english].
List<String> compareTexts(String english, String text) {
  if (text.trim().isEmpty) return ['está vacía'];
  final IcuText a, b;
  try {
    a = IcuText.parse(english);
    b = IcuText.parse(text);
  } on FormatException catch (e) {
    return [e.message];
  }
  final missing = a.names.difference(b.names);
  final extra = b.names.difference(a.names);
  return [
    if (missing.isNotEmpty) 'le falta ${missing.map((n) => '{$n}').join(', ')}',
    if (extra.isNotEmpty) 'le sobra ${extra.map((n) => '{$n}').join(', ')}',
    ...b.problems,
  ];
}

/// Lo justo de un mensaje ICU: marcadores y plurales.
class IcuText {
  IcuText._(this._s);

  factory IcuText.parse(String s) {
    final t = IcuText._(s).._message(0);
    if (t._i < s.length) {
      throw const FormatException('tiene una llave de cierre de más');
    }
    return t;
  }

  final String _s;
  int _i = 0;
  final Set<String> names = {};
  final List<String> problems = [];

  static final _name = RegExp(r'\s*([A-Za-z_]\w*)\s*');
  static final _selector = RegExp(r'\s*(=\d+|[A-Za-z_]\w*)\s*\{');

  void _message(int depth) {
    while (_i < _s.length) {
      final c = _s[_i];
      if (c == '}') return;
      _i++;
      if (c == '{') _argument(depth);
    }
    if (depth > 0) throw const FormatException('le falta una llave de cierre');
  }

  void _argument(int depth) {
    final m = _name.matchAsPrefix(_s, _i);
    if (m == null) throw const FormatException('tiene un marcador sin nombre');
    names.add(m[1]!);
    _i = m.end;
    if (_i < _s.length && _s[_i] == ',') {
      final type = RegExp(r',\s*(plural|select|selectordinal)\s*,')
          .matchAsPrefix(_s, _i);
      if (type == null) {
        throw FormatException('no se entiende el marcador {${m[1]}');
      }
      _i = type.end;
      final forms = <String>{};
      for (var s = _selector.matchAsPrefix(_s, _i);
          s != null;
          s = _selector.matchAsPrefix(_s, _i)) {
        forms.add(s[1]!);
        _i = s.end;
        _message(depth + 1);
        _i++; // la llave que cierra la rama
      }
      if (!forms.contains('other')) problems.add('el plural no tiene «other»');
      for (final (exact, form) in [('=0', 'zero'), ('=1', 'one'), ('=2', 'two')]) {
        if (forms.contains(exact) && forms.contains(form)) {
          problems.add('«$form» tapa a «$exact» en el plural');
        }
      }
      while (_i < _s.length && _s[_i].trim().isEmpty) {
        _i++;
      }
    }
    if (_i >= _s.length || _s[_i] != '}') {
      throw FormatException('el marcador {${m[1]} no se cierra');
    }
    _i++;
  }
}
