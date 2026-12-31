/// Normalización de títulos y consultas para la búsqueda.
///
/// Las listas entregan títulos «sucios»: `[ES] Niño (2019)`, `4K - Dune`. El
/// limpiador del catálogo separa la obra de los adornos; aquí se pliegan
/// mayúsculas, tildes y diéresis, de modo que «nino» encuentre «Niño».
///
/// Es Dart puro y sin estado, para poder medirlo y probarlo aparte.
library;

import 'package:rensi_iptv/database/title_cleaner.dart';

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

/// El título sin los adornos del proveedor, con el ÚNICO limpiador de la app: el
/// mismo que escribe `clean_title` y rotula el catálogo.
String cleanTitle(String raw) => deriveKeys(CatalogRaw(name: raw)).title;

/// Prepara un título del proveedor para el índice. [clean] es su título limpio
/// si ya se conoce (columna `clean_title`); ahorra volver a calcularlo.
SearchText indexTitle(String raw, {String? clean}) {
  final bare =
      foldSearchText(clean == null || clean.isEmpty ? cleanTitle(raw) : clean);
  final title = _dropConnectors(bare, keepLast: true);
  final kept = bare.split(' ').toSet();
  return SearchText(
    title: title,
    bareTitle: _withoutArticle(title),
    tags: foldSearchText(raw)
        .split(' ')
        .where((w) => w.isNotEmpty && !kept.contains(w))
        .join(' '),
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
