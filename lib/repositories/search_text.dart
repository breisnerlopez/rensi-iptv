/// Normalización de títulos y consultas para la búsqueda.
///
/// Las listas entregan títulos «sucios»: `[ES] Niño (2019)`, `4K - Dune`,
/// `ES| LA 1 FHD`. Aquí se separa el título de sus etiquetas (idioma, calidad,
/// año) y se pliegan mayúsculas, tildes y diéresis, de modo que «nino»
/// encuentre «Niño» y que «dune» sea prefijo de «4K - Dune».
///
/// Es Dart puro y sin estado, para poder medirlo y probarlo aparte.
library;

/// Título ya preparado para indexar.
class SearchText {
  const SearchText({
    required this.title,
    required this.bareTitle,
    required this.tags,
  });

  /// Título limpio y plegado, sin espacios en los extremos.
  final String title;

  /// [title] sin artículo inicial («el padrino» → «padrino»), o null si no hay.
  final String? bareTitle;

  /// Lo que se quitó del título: idioma, calidad, año. Sigue siendo buscable
  /// («dune 2021», «dune 4k») aunque no cuente para la relevancia.
  final String tags;
}

/// Letras latinas con marca → letra base. Se construye una vez.
final Map<int, String> _folds = () {
  const groups = <String, String>{
    'a': 'àáâãäåāăąǎȁȃạảấầẩẫậắằẳẵặ',
    'c': 'çćĉċč',
    'd': 'ďđḍ',
    'e': 'èéêëēĕėęěẹẻẽếềểễệ',
    'g': 'ĝğġģǧ',
    'h': 'ĥħḥ',
    'i': 'ìíîïĩīĭįıǐỉị',
    'j': 'ĵ',
    'k': 'ķ',
    'l': 'ĺļľŀł',
    'n': 'ñńņňŋ',
    'o': 'òóôõöøōŏőǒọỏốồổỗộớờởỡợơ',
    'r': 'ŕŗř',
    's': 'śŝşšșṣ',
    't': 'ţťŧțṭ',
    'u': 'ùúûüũūŭůűųǔụủứừửữựư',
    'w': 'ŵ',
    'y': 'ýÿŷỳỵỷỹ',
    'z': 'źżž',
    'ae': 'æ',
    'oe': 'œ',
    'ss': 'ß',
    // Cirílico: «ё» se teclea casi siempre como «е».
    'е': 'ё',
  };
  return {
    for (final e in groups.entries)
      for (final r in e.value.runes) r: e.key,
  };
}();

final RegExp _nonAsciiWord = RegExp(r'[\p{L}\p{N}\p{M}]', unicode: true);

/// Siglas con puntos: «E.T.», «S.W.A.T.», «Agents of S.H.I.E.L.D.».
final RegExp _acronym =
    RegExp(r'(?<![\p{L}\p{N}])(?:\p{L}\.){2,}\p{L}?(?![\p{L}\p{N}])',
        unicode: true);

/// Pliega [value]: minúsculas, sin tildes, solo letras y números de cualquier
/// alfabeto separados por un espacio. `&` y `+` cuentan como conector.
String foldSearchText(String value) {
  var s = value;
  if (s.contains('.')) {
    s = s.replaceAllMapped(_acronym, (m) => m[0]!.replaceAll('.', ''));
  }
  s = s.toLowerCase();
  final out = StringBuffer();
  var pendingSpace = false;
  void put(String x) {
    if (pendingSpace && out.isNotEmpty) out.write(' ');
    pendingSpace = false;
    out.write(x);
  }

  for (final rune in s.runes) {
    if ((rune >= 0x61 && rune <= 0x7a) || (rune >= 0x30 && rune <= 0x39)) {
      put(String.fromCharCode(rune));
    } else if (rune == 0x27 || rune == 0x2019 || rune == 0x60 || rune == 0xb4) {
      // Apóstrofo: «Ocean's» = «oceans», que es como se teclea.
    } else if (rune >= 0x300 && rune <= 0x36f) {
      // Marca combinante de un título en forma descompuesta (NFD).
    } else if (rune == 0x26 || rune == 0x2b) {
      pendingSpace = true;
      put('y');
      pendingSpace = true;
    } else if (rune < 0x80) {
      pendingSpace = true;
    } else {
      final f = _folds[rune];
      if (f != null) {
        put(f);
      } else {
        final ch = String.fromCharCode(rune);
        if (_nonAsciiWord.hasMatch(ch)) {
          put(ch);
        } else {
          pendingSpace = true;
        }
      }
    }
  }
  return out.toString();
}

const _connectors = {'y', 'and', 'e', 'et', 'und'};

/// Quita los conectores que NO abren el texto: «Rick & Morty», «Rick y Morty»
/// y «Rick and Morty» se escriben distinto y son el mismo título. El primero se
/// conserva («Y tu mamá también», «E.T.») y, en un título, también el último
/// («WALL·E»); en una consulta no, porque «rick y» es un «Rick y Morty» a medias.
String _dropConnectors(String folded, {required bool keepLast}) {
  if (!folded.contains(' ')) return folded;
  final tokens = folded.split(' ');
  final out = <String>[tokens.first];
  for (var i = 1; i < tokens.length; i++) {
    if (!_connectors.contains(tokens[i]) ||
        (keepLast && i == tokens.length - 1)) {
      out.add(tokens[i]);
    }
  }
  return out.join(' ');
}

const _articles = {
  'el', 'la', 'los', 'las', 'un', 'una', 'lo', //
  'the', 'an', //
  'le', 'les', 'il', 'der', 'die', 'das', 'os',
};

String? _withoutArticle(String title) {
  final i = title.indexOf(' ');
  if (i <= 0 || !_articles.contains(title.substring(0, i))) return null;
  return title.substring(i + 1);
}

/// Etiquetas que los proveedores anteponen o añaden. Solo se reconocen en
/// MAYÚSCULAS y separadas del título, para no comerse «It», «Es» o «Up».
const _langTags =
    r'ES|ESP|SPA|LAT|LATAM|LATINO|CAST|CASTELLANO|EN|ENG|UK|US|USA|FR|FRA|DE|'
    r'GER|IT|ITA|PT|POR|BR|PE|MX|AR|CO|CL|VE|EC|TR|RU|NL|PL|RO|GR|IN|HI|CA|CAT|'
    r'EX|EXYU|SE|NO|DK|FI|AL|BG|HU|CZ|JP|KR|CN|MULTI|DUAL|VO|VOSE|VOS|SUB|SUBS';
const _qualityTags =
    r'8K|4K|UHD|FHD|HD|SD|HDR|HDR10|HEVC|H265|H\.265|X265|X264|HQ|LQ|RAW|3D|'
    r'1080P|1080|720P|720|2160P|480P|CAM|TS|HDTS|HDCAM|BLURAY|WEB-?DL|WEBRIP|'
    r'60FPS|50FPS';

/// `ES - `, `4K| `, `EN: `, `4K-ES - `. Con guion se exige espacio detrás.
final RegExp _leadingTag = RegExp(
  '^\\s*(?:$_langTags|$_qualityTags)'
  '(?:[\\s\\-/|]{1,3}(?:$_langTags|$_qualityTags))*'
  r'\s*(?:[|:★•▎┃]+|\s[-–—]\s|[-–—]\s)\s*',
);

/// `TOP 1 - `, `01. ` de listas numeradas (solo con separador explícito).
final RegExp _leadingRank =
    RegExp(r'^\s*TOP\s*\d{1,3}\s*[-–—:|.]\s*', caseSensitive: false);

/// `[ES]`, `(2019)`, `|ES|`, `{4K}`.
final RegExp _bracketed = RegExp(r'\[[^\]]*\]|\{[^}]*\}|\([^)]*\)|\|[^|]{1,12}\|');

/// Colas sueltas: `Dune 4K`, `La 1 FHD`, `Dune LATINO HDTS`, `Dune - 2021`.
final RegExp _trailingTag = RegExp(
  '(?:\\s+[-–—|]?\\s*(?:$_qualityTags|LATINO|CASTELLANO|DUAL|VOSE|MULTI))+\\s*\$',
);
final RegExp _trailingYear = RegExp(r'\s[-–—]\s*((?:19|20)\d{2})\s*$');

/// Separa el título de sus etiquetas sin plegarlo. Si al limpiar no queda nada
/// («[REC]», «4K») se devuelve el original entero: un título nunca desaparece.
({String title, String tags}) splitProviderTags(String raw) {
  final tags = StringBuffer();
  var s = raw;

  // Un corchete solo es etiqueta cuando fuera queda título: «[REC] 2» conserva
  // «rec» porque también viaja en [tags].
  s = s.replaceAllMapped(_bracketed, (m) {
    tags
      ..write(' ')
      ..write(m[0]);
    return ' ';
  });

  for (var i = 0; i < 3; i++) {
    final m = _leadingRank.firstMatch(s) ?? _leadingTag.firstMatch(s);
    if (m == null || m.end >= s.trimRight().length) break;
    tags
      ..write(' ')
      ..write(m[0]);
    s = s.substring(m.end);
  }

  for (final re in [_trailingTag, _trailingYear]) {
    final m = re.firstMatch(s);
    if (m != null && s.substring(0, m.start).trim().isNotEmpty) {
      tags
        ..write(' ')
        ..write(m[0]);
      s = s.substring(0, m.start);
    }
  }
  s = s.trim();
  if (!s.runes.any(_isWordRune)) return (title: raw.trim(), tags: '');
  return (title: s, tags: tags.toString().trim());
}

bool _isWordRune(int r) =>
    (r >= 0x61 && r <= 0x7a) ||
    (r >= 0x41 && r <= 0x5a) ||
    (r >= 0x30 && r <= 0x39) ||
    (r >= 0x80 && _nonAsciiWord.hasMatch(String.fromCharCode(r)));

/// Prepara un título del proveedor para el índice.
SearchText indexTitle(String raw) {
  final split = splitProviderTags(raw);
  final title = _dropConnectors(foldSearchText(split.title), keepLast: true);
  return SearchText(
    title: title,
    bareTitle: _withoutArticle(title),
    tags: split.tags.isEmpty ? '' : foldSearchText(split.tags),
  );
}

/// Prepara lo que teclea o dicta la persona. No quita etiquetas ni artículos:
/// lo escrito a mano es siempre intencionado.
String normalizeQuery(String raw) {
  final folded = foldSearchText(raw);
  return _dropConnectors(folded, keepLast: false);
}

/// Distancia de edición (Levenshtein) acotada: devuelve [max] + 1 en cuanto
/// sabe que se supera. Para el «¿Quisiste decir…?».
int editDistance(String a, String b, {int max = 3}) {
  if (a == b) return 0;
  if ((a.length - b.length).abs() > max) return max + 1;
  var prev = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final cur = List<int>.filled(b.length + 1, 0)..[0] = i;
    var best = i;
    for (var j = 1; j <= b.length; j++) {
      final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
      var v = prev[j - 1] + cost;
      if (prev[j] + 1 < v) v = prev[j] + 1;
      if (cur[j - 1] + 1 < v) v = cur[j - 1] + 1;
      cur[j] = v;
      if (v < best) best = v;
    }
    if (best > max) return max + 1;
    prev = cur;
  }
  return prev[b.length];
}
