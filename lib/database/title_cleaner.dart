import 'package:flutter/foundation.dart';

/// Claves derivadas del catálogo: título limpio, título de orden, año, nota,
/// géneros, calidad e idioma. Dart puro, para poder calcularse en un isolate.
///
/// Los proveedores meten de todo en el nombre («TOP 1 - Vengadores (2026)
/// LATINO HDTS»). Con el nombre tal cual, el salto a la «T» se llenaría de
/// «TOP …»; aquí se separa la obra de los adornos UNA vez, al insertar.
@immutable
class CatalogRaw {
  const CatalogRaw({
    required this.name,
    this.genre,
    this.rating,
    this.rating5,
    this.releaseDate,
    this.added,
  });

  final String name;
  final String? genre;
  final String? rating;
  final double? rating5;
  final String? releaseDate;
  final String? added;
}

@immutable
class CatalogKeys {
  const CatalogKeys({
    required this.title,
    required this.sortName,
    this.year,
    this.quality,
    this.lang,
    this.rating,
    this.genreKey,
    this.addedAt,
  });

  /// Título para mostrar, sin prefijos ni sufijos del proveedor.
  final String title;

  /// Minúsculas, sin tildes (ñ = n), sin signos y sin artículo inicial. Vacío
  /// solo si el proveedor mandó un nombre en blanco.
  final String sortName;
  final int? year;
  final String? quality;
  final String? lang;

  /// 0–10; null si el proveedor no la da (o manda 0).
  final double? rating;

  /// `|accion|aventura|`: se filtra con `instr(genre_key, '|accion|')`.
  final String? genreKey;

  /// Segundos Unix.
  final int? addedAt;
}

/// Por debajo de este tamaño no compensa (ni en tests conviene) un isolate.
const int _isolateThreshold = 200;

Future<List<CatalogKeys>> deriveCatalogKeys(List<CatalogRaw> rows) async =>
    rows.length < _isolateThreshold ? _deriveAll(rows) : compute(_deriveAll, rows);

List<CatalogKeys> _deriveAll(List<CatalogRaw> rows) =>
    [for (final r in rows) deriveKeys(r)];

CatalogKeys deriveKeys(CatalogRaw raw) {
  final t = _clean(raw.name);
  final rating = double.tryParse(raw.rating ?? '') ?? 0;
  final five = raw.rating5 ?? 0;
  final value = rating > 0 ? rating : five * 2;
  return CatalogKeys(
    title: t.title,
    sortName: sortNameOf(t.title),
    year: _yearOf(raw.releaseDate) ?? t.year,
    quality: t.quality,
    lang: t.lang,
    rating: value > 0 ? value.clamp(0, 10).toDouble() : null,
    genreKey: genreKeyOf(raw.genre),
    addedAt: parseEpochSeconds(raw.added),
  );
}

// --------------------------------------------------------------------------
// Título limpio
// --------------------------------------------------------------------------

/// Marcas inequívocas: se quitan del final escritas de cualquier forma.
const Map<String, String> _strongQuality = {
  '4k': '4K', 'uhd': '4K', '2160p': '4K', '4320p': '4K',
  'fhd': 'FHD', '1080p': 'FHD', '1080': 'FHD',
  '720p': 'HD',
  'hdts': 'CAM', 'hdcam': 'CAM', 'telesync': 'CAM', 'hqcam': 'CAM',
  'hdr': '', 'hdr10': '', '60fps': '', 'hevc': '', 'x265': '', 'x264': '',
  'h265': '', 'h264': '', 'webdl': '', 'web-dl': '', 'webrip': '',
  'web-rip': '', 'bluray': '', 'blu-ray': '', 'brrip': '', 'bdrip': '',
  'dvdrip': '', 'hdrip': '', 'hdtv': '',
};

/// Marcas que también podrían ser una palabra del título: solo cuentan entre
/// paréntesis, como prefijo separado, o en MAYÚSCULAS al final.
const Map<String, String> _weakQuality = {
  'hd': 'HD', 'sd': 'SD', 'cam': 'CAM', 'ts': 'CAM', 'tc': 'CAM', '3d': '3D',
  'ultra': '', 'hq': '', 'web': '', 'calidad': '', 'audio': '', 'vod': '',
  'dv': '',
};

const Map<String, String> _lang = {
  'latino': 'LAT', 'lat': 'LAT', 'latam': 'LAT',
  'castellano': 'ES', 'cast': 'ES', 'esp': 'ES', 'es': 'ES', 'spa': 'ES',
  'español': 'ES', 'espanol': 'ES', 'spanish': 'ES',
  'vose': 'VOSE', 'vos': 'VOSE', 'sub': 'VOSE', 'subs': 'VOSE',
  'subtitulado': 'VOSE', 'subtitulada': 'VOSE', 'subtitulos': 'VOSE',
  'dual': 'DUAL', 'multi': 'MULTI',
  'en': 'EN', 'eng': 'EN', 'english': 'EN', 'ingles': 'EN', 'inglés': 'EN',
  'fr': 'FR', 'de': 'DE', 'pt': 'PT', 'br': 'PT', 'it': 'IT', 'ar': 'AR',
  'tr': 'TR', 'ru': 'RU', 'pl': 'PL', 'nl': 'NL', 'mx': 'LAT',
};

/// Países y plataformas que abren el nombre («US - », «NETFLIX | »). Solo como
/// prefijo separado y en MAYÚSCULAS: «Max» o «Prime» también son títulos.
const Map<String, String> _origin = {
  'us': 'EN', 'usa': 'EN', 'uk': 'EN', 'ca': '', 'au': 'EN', 'in': '',
  'ie': 'EN', 'co': 'LAT', 'cl': 'LAT', 'pe': 'LAT', 'la': 'LAT', 'arg': 'LAT',
  'ex-yu': '', 'exyu': '', 'gr': '', 'ro': '', 'se': '', 'dk': '', 'no': '',
  'fi': '', 'al': '', 'bg': '', 'hu': '', 'cz': '', 'hr': '', 'rs': '',
  'be': '', 'ch': '', 'at': 'DE', 'jp': '', 'kr': '', 'cn': '', 'ir': '',
  'ptbr': 'PT', 'pt-br': 'PT', 'ita': 'IT', 'ger': 'DE', 'fra': 'FR',
  'netflix': '', 'nf': '', 'amazon': '', 'amz': '', 'prime': '', 'hbo': '',
  'max': '', 'disney': '', 'd': '', 'dsnp': '', 'apple': '', 'atv': '',
  'hulu': '', 'paramount': '', 'peacock': '', 'starz': '', 'tv': '',
};

/// Las claves de [_origin], para que la limpieza de los rótulos quite lo mismo.
Iterable<String> get originPrefixes => _origin.keys;

/// Idiomas que en MAYÚSCULAS y sueltos al final son claramente una marca. Los
/// códigos de dos letras quedan fuera salvo tras otra marca.
const Set<String> _trailingLang = {
  'latino', 'lat', 'castellano', 'vose', 'subtitulado', 'subtitulada', 'dual',
  'multi', 'esp', 'eng', 'español', 'sub',
};

/// «IT - Capítulo dos» es una película; con guion no se trata como idioma.
const Set<String> _notADashPrefix = {
  'it', 'ts', 'cam', 'web', 'audio', 'no', 'in', 'at', 'se', 'la', 'd', 'tv', //
  'max', 'prime',
};

final RegExp _spaces = RegExp(r'\s+');
// Barras y viñetas que los proveedores usan de separador. Las viñetas, solo con
// espacio (o el borde) al lado: «WALL★E» y «M•A•S•H» son títulos.
final RegExp _pipes =
    RegExp(r'[|┃│▎❘｜]|(?<=^|\s)[•●★☆▶►»]|[•●★☆▶►»](?=\s|$)');
final RegExp _letter = RegExp(r'\p{L}', unicode: true);
final RegExp _group = RegExp(r'[\(\[\{]([^\(\)\[\]\{\}]*)[\)\]\}]');
final RegExp _yearOnly = RegExp(r'^\s*((?:19|20)\d{2})\s*$');
final RegExp _tailYear = RegExp(r'\s[-–]\s*((?:19|20)\d{2})\s*$');
final RegExp _top = RegExp(r'^top\s*\d+\s*[-–:.|]\s*', caseSensitive: false);
final RegExp _dashPrefix = RegExp(r'^([\p{L}\p{N}+\- ]{2,14}?)\s*(?:[-–]\s|:\s)\s*(?=\S)',
    unicode: true);
// Emojis, viñetas y cajas delante del título; conserva «¿», «¡» y «#».
final RegExp _leadingJunk = RegExp(r'^[^\p{L}\p{N}¿¡#(\[{]+', unicode: true);
final RegExp _tokenSplit = RegExp(r'[\s+/,._]+');
final RegExp _edges = RegExp(r'^[\s\-–|:,;]+|[\s\-–|:,;]+$');

class _Clean {
  String title = '';
  int? year;
  String? quality;
  String? lang;

  void take(String token) {
    final k = token.toLowerCase();
    final q = _strongQuality[k] ?? _weakQuality[k];
    if (q != null && q.isNotEmpty) {
      // Una copia de cine pesa más que la resolución que declare.
      if (quality == null || q == 'CAM' || (q == '4K' && quality != 'CAM')) {
        quality = q;
      }
    }
    final l = _lang[k] ?? _origin[k];
    if (l != null && l.isNotEmpty) lang ??= l;
  }
}

bool _isTag(String token) {
  final k = token.toLowerCase();
  return _strongQuality.containsKey(k) ||
      _weakQuality.containsKey(k) ||
      _lang.containsKey(k);
}

bool _isPrefixTag(String token) =>
    _isTag(token) || _origin.containsKey(token.toLowerCase());

/// «4K-ES» son dos marcas; «EX-YU» y «WEB-DL», una.
Iterable<String> _prefixTokens(String s) sync* {
  for (final t in _tokens(s)) {
    if (_isPrefixTag(t)) {
      yield t;
    } else {
      yield* t.split('-').where((x) => x.isNotEmpty);
    }
  }
}

/// «Coco.2017.1080p.WEB-DL»: nombre de archivo. Los puntos son espacios y el
/// año (o la primera marca técnica) cierra el título.
String _fromFileName(String s) {
  if (s.contains(' ') || '.'.allMatches(s).length < 2) return s;
  final parts = s.split('.').where((t) => t.isNotEmpty).toList();
  final end = parts.indexWhere(
      (t) => _strongQuality.containsKey(t.toLowerCase()), 1);
  if (end < 1) return s;
  final year = _yearOnly.hasMatch(parts[end - 1]) && end > 1;
  final title = parts.take(year ? end - 1 : end).join(' ');
  return [title, if (year) '(${parts[end - 1]})', ...parts.skip(end)].join(' ');
}

List<String> _tokens(String s) =>
    s.split(_tokenSplit).where((t) => t.isNotEmpty).toList();

_Clean _clean(String raw) {
  final out = _Clean();
  var s = _fromFileName(raw.trim()).replaceAll(_spaces, ' ');
  if (s.isEmpty) return out;
  final original = s;

  // 1. Grupos entre paréntesis: el año y las marcas salen; el resto se queda.
  s = s.replaceAllMapped(_group, (m) {
    final inner = m[1]!;
    final y = _yearOnly.firstMatch(inner);
    if (y != null) {
      out.year ??= int.parse(y[1]!);
      return ' ';
    }
    final tokens = _tokens(inner);
    if (tokens.isEmpty) return ' ';
    if (tokens.every(_isTag)) {
      tokens.forEach(out.take);
      return ' ';
    }
    return m[0]!;
  });

  // 2. Prefijos: «TOP 1 - », «ES | », «4K - », en cualquier orden.
  while (true) {
    s = s.trim().replaceFirst(_leadingJunk, '');
    final top = _top.firstMatch(s);
    if (top != null && top.end < s.length) {
      s = s.substring(top.end);
      continue;
    }
    final pipe = _pipes.firstMatch(s);
    if (pipe != null && pipe.start > 0 && pipe.start <= 14) {
      final text = s.substring(0, pipe.start).trim();
      final head = _prefixTokens(text).toList();
      final rest = s.substring(pipe.end).trim();
      // Un código corto en mayúsculas es del proveedor aunque no se conozca;
      // «300 | …» es el título.
      final short = text.length <= 6 &&
          _letter.hasMatch(text) &&
          !text.contains(' ') &&
          text == text.toUpperCase();
      if (rest.isNotEmpty && (short || head.every(_isPrefixTag))) {
        head.forEach(out.take);
        s = rest;
        continue;
      }
    }
    final dash = _dashPrefix.firstMatch(s);
    if (dash != null) {
      final head = _prefixTokens(dash[1]!).toList();
      if (head.isNotEmpty &&
          head.every((t) =>
              _isPrefixTag(t) &&
              t == t.toUpperCase() &&
              !_notADashPrefix.contains(t.toLowerCase()))) {
        head.forEach(out.take);
        s = s.substring(dash.end);
        continue;
      }
    }
    break;
  }
  s = s.replaceAll(_pipes, ' ').replaceAll(_spaces, ' ').trim();

  // 3. Sufijos: «LATINO HDTS», «4K ULTRA HD+HDR», « - 2024».
  final shouting = s == s.toUpperCase();
  var stripped = false;
  while (true) {
    final y = _tailYear.firstMatch(s);
    if (y != null && y.start > 0) {
      out.year ??= int.parse(y[1]!);
      s = s.substring(0, y.start).trimRight();
      continue;
    }
    final cut = s.lastIndexOf(' ');
    if (cut <= 0) break;
    final last = s.substring(cut + 1).replaceAll(_edges, '');
    if (last.isEmpty) {
      s = s.substring(0, cut).trimRight();
      continue;
    }
    final parts = last.split('+').where((t) => t.isNotEmpty).toList();
    bool drop(String t) {
      final k = t.toLowerCase();
      if (_strongQuality.containsKey(k) && k != '1080') return true;
      if (!_isTag(k)) return false;
      if (stripped) return t == t.toUpperCase();
      // Con todo el nombre en mayúsculas solo «HD» es inequívoco: «EL CAM» y
      // «SUB» pueden ser el título.
      if (shouting) return k == 'hd';
      return t == t.toUpperCase() &&
          (_weakQuality.containsKey(k) || _trailingLang.contains(k));
    }

    if (parts.isEmpty || !parts.every(drop)) break;
    parts.forEach(out.take);
    stripped = true;
    s = s.substring(0, cut).trimRight();
  }

  s = s.replaceAll(_edges, '').replaceAll(_spaces, ' ').trim();
  out.title = s.isEmpty ? original : s;
  return out;
}

// --------------------------------------------------------------------------
// Claves de orden y de género
// --------------------------------------------------------------------------

/// Artículos iniciales que no cuentan al ordenar. Sin «a», «o», «as», «os» ni
/// «die»: en este catálogo casi siempre son palabra («A todo gas», «Die Hard»).
const Set<String> _articles = {
  'el', 'la', 'los', 'las', 'un', 'una', 'unos', 'unas', //
  'the', 'an', 'le', 'les', 'l', 'il', 'gli', 'der', 'das',
};

const String _from = 'àáâäãåāăąçćčďđèéêëēęěğìíîïīıłñńňòóôöõøōőřśšşșťţțùúûüūůűýÿžźż';
const String _to = 'aaaaaaaaacccddeeeeeeegiiiiiilnnnoooooooorsssstttuuuuuuuyyzzz';
final Map<int, int> _foldMap = {
  for (var i = 0; i < _from.length; i++)
    _from.codeUnitAt(i): _to.codeUnitAt(i),
};
final RegExp _nonWord = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

/// Minúsculas y sin tildes; ñ = n.
String foldText(String s) {
  final lower = s.toLowerCase();
  final units = List<int>.of(lower.codeUnits, growable: false);
  for (var i = 0; i < units.length; i++) {
    if (units[i] > 127) units[i] = _foldMap[units[i]] ?? units[i];
  }
  return String.fromCharCodes(units)
      .replaceAll('ß', 'ss')
      .replaceAll('æ', 'ae')
      .replaceAll('œ', 'oe')
      // Marcas combinantes sueltas (nombres en NFD).
      .replaceAll(_combining, '');
}

final RegExp _combining = RegExp('[\u0300-\u036f]');

/// Clave de orden. Una Ñ inicial se guarda como `n~`: va detrás de toda la N y
/// delante de la O, como en el diccionario. Dentro de la palabra es una n.
String sortNameOf(String title) {
  // «ŋ» sobrevive al plegado y marca dónde había una ñ.
  final marked = title
      .toLowerCase()
      .replaceAll('ñ', 'ŋ')
      .replaceAll('n\u0303', 'ŋ');
  var s = foldText(marked).replaceAll(_nonWord, ' ').trim();
  if (s.isEmpty) return title.trim().toLowerCase();
  final cut = s.indexOf(' ');
  if (cut > 0 && _articles.contains(s.substring(0, cut))) {
    s = s.substring(cut + 1);
  }
  if (s.startsWith('ŋ')) s = 'n~${s.substring(1)}';
  return s.replaceAll('ŋ', 'n');
}

final RegExp _genreSplit = RegExp(r'[,/\\|;،]+');
const Set<String> _connectors = {'y', 'and', 'e', 'et'};

Iterable<String> splitGenreLabels(String raw) =>
    raw.split(_genreSplit).map((g) => g.trim()).where((g) => g.isNotEmpty);

/// Un género con las conjunciones y signos fuera: «Action & Adventure» y
/// «Action and Adventure» comparten clave.
String foldGenre(String label) => foldText(label)
    .replaceAll(_nonWord, ' ')
    .trim()
    .split(' ')
    .where((t) => !_connectors.contains(t))
    .join(' ');

String? genreKeyOf(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  final keys = <String>{
    for (final g in splitGenreLabels(raw)) foldGenre(g),
  }..remove('');
  return keys.isEmpty ? null : '|${keys.join('|')}|';
}

// --------------------------------------------------------------------------
// Fechas
// --------------------------------------------------------------------------

final RegExp _digits = RegExp(r'^\d+$');
final RegExp _anyYear = RegExp(r'(?:19|20)\d{2}');

int? _yearOf(String? releaseDate) {
  if (releaseDate == null) return null;
  final m = _anyYear.firstMatch(releaseDate);
  return m == null ? null : int.parse(m[0]!);
}

/// «1700000000», «2023-11-14 10:00:00» o un año suelto; null si no se entiende.
int? parseEpochSeconds(String? raw) {
  final s = raw?.trim() ?? '';
  if (s.isEmpty) return null;
  if (_digits.hasMatch(s)) {
    final n = int.tryParse(s);
    if (n == null || n == 0) return null;
    if (s.length == 4) return DateTime(n).millisecondsSinceEpoch ~/ 1000;
    // Algún panel manda milisegundos.
    return s.length >= 13 ? n ~/ 1000 : n;
  }
  final d = DateTime.tryParse(s);
  return d == null ? null : d.millisecondsSinceEpoch ~/ 1000;
}
