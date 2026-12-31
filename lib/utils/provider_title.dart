/// Títulos de proveedor → título presentable.
///
/// Los catálogos IPTV mezclan en el nombre el título con la calidad, el idioma,
/// el año y hasta la extensión del archivo («TOP 1 - Duna LATINO HDTS (2024).mp4»).
/// Se muestra el título limpio y lo demás, como insignias. Solo para pintar: lo
/// guardado no se toca.
/// Funciones puras: sin Flutter, sin estado.
library;

import 'package:rensi_iptv/database/title_cleaner.dart' show originPrefixes;

class DetailTitle {
  const DetailTitle({required this.title, this.year, this.badges = const []});

  /// Título limpio; nunca vacío si la entrada no lo era.
  final String title;
  final int? year;

  /// Calidad e idioma hallados en el nombre, ya en mayúsculas y sin repetir.
  final List<String> badges;
}

final _extension = RegExp(
  r'\.(mp4|mkv|avi|ts|m3u8|mov|flv|wmv|webm|mpg|mpeg|m4v)$',
  caseSensitive: false,
);
final _bracket = RegExp(r'[\(\[\{]([^\(\)\[\]\{\}]*)[\)\]\}]');
final _yearOnly = RegExp(r'^(19|20)\d{2}$');
/// Estrellas, viñetas y cajas en los extremos: «★ Título ★».
final _edgeDecor = RegExp(
    r'^[\s\u2022\u2500-\u27BF\u2B00-\u2BFF\uFE0F]+'
    r'|[\s\u2022\u2500-\u27BF\u2B00-\u2BFF\uFE0F]+$');
final _topPrefix = RegExp(r'^top\s*\d{0,3}\s*[-–:|]\s*', caseSensitive: false);

/// Con barra, cualquier código de país de dos letras y los de más letras que se
/// conocen: plataformas y países de `title_cleaner.dart`, más idiomas.
final _barCodes = [
  '[A-Z]{2}',
  for (final o in originPrefixes)
    if (o.length > 2) RegExp.escape(o.toUpperCase()),
  ...['LAT', 'ENG', 'ESP', 'SPA', 'CAST', 'MULTI', 'VOSE', 'AFR', 'ALB', 'AMZN'],
  ...['BRA', 'MEX', 'POR', 'TUR', 'RUS', 'POL', 'NED', 'SWE', 'NOR', 'DEN'],
  ...['FIN', 'ISR', 'IND', 'PAK', 'KUR', 'ARA', 'GRE', 'ROM', 'SRB', 'CRO'],
].join('|');

/// «ES| », «|LAT| », «NF | », «EN - »: país, plataforma o idioma del catálogo. En
/// «WWE | RAW» lo de delante es parte del nombre. Con guion, solo los códigos de
/// idioma habituales: «IT - Capítulo 2» es un título.
final _langPrefix = RegExp(
  '^(?:[|┃│]\\s*(?:$_barCodes)\\s*[|┃│]\\s*|(?:$_barCodes)\\s*[|┃│]\\s*|'
  '(?:ES|EN|LAT|MX|FR|DE|PT|BR|TR|AR)\\s+[-–]\\s+)(?=\\S)',
);

/// Un artículo suelto no es un título: «THE DUAL», «LA ESP».
final _article = RegExp(
    r'^(the|an?|el|la|los|las|una?|le|les|der|die|das|il|lo|os?|as?)$',
    caseSensitive: false);

/// Al final de un nombre todo en mayúsculas, estas pueden ser parte de él: «EL
/// ÚLTIMO SUB».
const _words = {'SUB', 'CAM', 'TS', 'MULTI'};

/// Competiciones cuyo nombre va delante de la barra: «WWE | RAW», «UFC | 300».
const _events = {
  'WWE', 'AEW', 'UFC', 'NBA', 'WNBA', 'NFL', 'MLB', 'NHL', 'MLS', 'NXT', //
  'TNA', 'PFL', 'UEFA', 'FIFA', 'ATP', 'WTA', 'NASCAR',
};
final _eventPrefix = RegExp(r'^\W*([A-Z]+)\s*[|┃│]');

/// Queda algo que leer: un corte que deja una sola letra o cifra no vale.
bool _readable(String s) =>
    RegExp(r'[\p{L}\p{N}]', unicode: true).allMatches(s).length > 1;

/// Etiqueta del proveedor → insignia. Las claves van en mayúsculas.
const _tags = <String, String>{
  '4K': '4K',
  'UHD': '4K',
  '2160P': '4K',
  'FHD': 'FHD',
  '1080P': 'FHD',
  'HD': 'HD',
  '720P': 'HD',
  'SD': 'SD',
  '480P': 'SD',
  'HDTS': 'HDTS',
  'HDCAM': 'CAM',
  'CAM': 'CAM',
  'TS': 'TS',
  'HDRIP': 'HD',
  'BDRIP': 'HD',
  'BRRIP': 'HD',
  'WEBDL': 'HD',
  'WEB-DL': 'HD',
  'WEBRIP': 'HD',
  'BLURAY': 'HD',
  'HDR': 'HDR',
  'HEVC': 'HEVC',
  'X265': 'HEVC',
  'H265': 'HEVC',
  'X264': '',
  'H264': '',
  '60FPS': '60 FPS',
  'DUAL': 'DUAL',
  'LATINO': 'LATINO',
  'LAT': 'LATINO',
  'CASTELLANO': 'CASTELLANO',
  'SUB': 'SUB',
  'SUBS': 'SUB',
  'SUBTITULADO': 'SUB',
  'SUBTITULADA': 'SUB',
  'VOSE': 'VOSE',
  'VOS': 'VOSE',
  'MULTI': 'MULTI',
  'ENG': 'ENG',
  'ESP': 'ESP',
  'IMAX': 'IMAX',
  'DCPRIP': 'HD',
  'DVDRIP': 'SD',
  'HDR10': 'HDR',
};

/// Cada palabra de [text] es una etiqueta conocida.
List<String>? _allTags(String text) {
  final words = text
      .toUpperCase()
      .replaceAll(RegExp(r'60\s+FPS'), '60FPS')
      .split(RegExp(r'[\s,/|+.]+'))
      .where((w) => w.isNotEmpty)
      .toList();
  if (words.isEmpty) return const [];
  final out = <String>[];
  for (final w in words) {
    final tag = _tags[w];
    if (tag == null) return null;
    if (tag.isNotEmpty) out.add(tag);
  }
  return out;
}

/// Para enseñar.
DetailTitle parseProviderTitle(String raw) => _parse(raw);

/// Para buscar en TMDb. Va aparte a propósito: retocar cómo se enseña un nombre
/// no debe cambiar qué se pregunta.
String searchTitle(String raw) => _parse(raw, trimDecor: false).title;

DetailTitle _parse(String raw, {bool trimDecor = true}) {
  final original = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  var t = original.replaceAll(_extension, '').trim();
  int? year;
  final badges = <String>[];
  void addAll(List<String> tags) {
    for (final b in tags) {
      if (!badges.contains(b)) badges.add(b);
    }
  }

  t = t.replaceAll(_edgeDecor, '');
  for (final prefix in [_langPrefix, _topPrefix]) {
    final cut = t.replaceFirst(prefix, '');
    if (_readable(cut)) t = cut;
  }

  // Corchetes y paréntesis: solo se quitan si dentro hay un año o etiquetas
  // conocidas. «(500) días juntos» conserva los suyos.
  t = t.replaceAllMapped(_bracket, (m) {
    final inner = m.group(1)!.trim();
    if (inner.isEmpty) return ' ';
    if (_yearOnly.hasMatch(inner)) {
      year ??= int.parse(inner);
      return ' ';
    }
    final tags = _allTags(inner);
    if (tags == null) return m.group(0)!;
    addAll(tags);
    return ' ';
  });
  t = t.replaceAll(RegExp(r'\s+'), ' ').trim();

  // «Título ★ (2024)»: sin lo de detrás, la estrella queda al final.
  String bare(String s) => trimDecor ? s.replaceAll(_edgeDecor, '') : s;
  t = bare(t);

  // Etiquetas sueltas al final. Solo en MAYÚSCULAS (o con cifras): así «Cam»
  // como nombre propio al final de un título sobrevive.
  while (true) {
    final words = t.split(' ');
    if (words.length < 2) break;
    if (words.length == 2 && _article.hasMatch(words.first)) break;
    final last = words.last;
    final previous = words[words.length - 2];
    if (last.toUpperCase() == 'FPS' && previous == '60') {
      addAll(const ['60 FPS']);
      t = bare(words.sublist(0, words.length - 2).join(' '));
      continue;
    }
    final tag = _tags[last.toUpperCase()];
    if (tag != null && last == last.toUpperCase()) {
      final rest = words.sublist(0, words.length - 1).join(' ');
      if (_words.contains(last) &&
          badges.isEmpty &&
          !_tags.containsKey(previous.toUpperCase()) &&
          rest == rest.toUpperCase()) {
        break;
      }
      if (tag.isNotEmpty) addAll([tag]);
      t = bare(words.sublist(0, words.length - 1).join(' '));
      continue;
    }
    break;
  }
  t = t.replaceAll(RegExp(r'[\s\-–|:]+$'), '').trim();

  // Un año final solo se separa tras un guion («Duna - 2024»): «Verano 1993» y
  // «Blade Runner 2049» se llaman así.
  final trailing = RegExp(r'^(.+?)\s*[\-–|]\s*((19|20)\d{2})$').firstMatch(t);
  if (trailing != null && year == null) {
    year = int.parse(trailing.group(2)!);
    t = trailing.group(1)!.trim();
  }

  return DetailTitle(
    title: t.isEmpty ? original : t,
    year: year,
    badges: List.unmodifiable(badges),
  );
}

/// Las listas del Inicio y la rejilla repiten los mismos nombres en cada
/// redibujo: se recuerda lo ya limpiado.
const int _memoLimit = 4000;
final Map<String, DetailTitle> _titles = {};
final Map<String, String> _groups = {};

T _memo<T>(Map<String, T> memo, String raw, T Function(String) make) {
  final known = memo[raw];
  if (known != null) return known;
  if (memo.length >= _memoLimit) memo.clear();
  return memo[raw] = make(raw);
}

/// [parseProviderTitle], recordado.
DetailTitle providerTitle(String raw) =>
    _memo(_titles, raw, parseProviderTitle);

/// Solo el título, para tarjetas y rótulos.
String cleanProviderTitle(String raw) => providerTitle(raw).title;

/// El título del catálogo. [clean] es la columna ya limpia, que quita cualquier
/// código corto antes de una barra, también el que es parte del nombre.
String catalogTitle(String raw, String clean) => cleanProviderTitle(
    _events.contains(_eventPrefix.firstMatch(raw)?[1]) ? raw : clean);

/// Copia grabada en un cine, con la marca que trae su nombre.
String? filmedBadge(String raw) => providerTitle(raw)
    .badges
    .where(const {'CAM', 'HDTS', 'TS'}.contains)
    .firstOrNull;

/// La calidad que guarda el catálogo, que junta en «CAM» todo lo grabado en un
/// cine, con la misma palabra que en el Inicio y la ficha.
String? qualityLabel(String raw, String? quality) =>
    quality == 'CAM' ? filmedBadge(raw) ?? quality : quality;

/// La insignia que cabe en una tarjeta: la calidad que distingue la copia. Que
/// esté grabada en un cine pesa más que la resolución que declare.
String? cardBadge(String raw) =>
    filmedBadge(raw) ??
    providerTitle(raw)
        .badges
        .where(const {'4K', '60 FPS', 'IMAX'}.contains)
        .firstOrNull;

final _kindOnly =
    RegExp(r'^(series?|pel[ií]culas?|movies?|vod|tv)$', caseSensitive: false);

/// Géneros para leer. Algún proveedor repite ahí su categoría («AMZN | Series»):
/// se va la plataforma, y si solo queda «Series», no dice nada y se va entero.
/// Null si no queda ninguno.
String? cleanGenre(String? raw) {
  final out = [
    for (final g in (raw ?? '').split(','))
      if (g.trim() case final own when own.isNotEmpty)
        if (own.replaceFirst(_langPrefix, '') case final cut
            when cut == own || !_kindOnly.hasMatch(cut))
          cut,
  ];
  return out.isEmpty ? null : out.join(', ');
}

// «#1 HITS» y «-18» llevan ahí parte del nombre.
final _groupEdges = RegExp(
    r'^(?:(?![#\-–—]\d)[\s#=*~_\-–—:|┃│])+|[\s#=*~_\-–—:|┃│]+$');
final _groupBars = RegExp(r'\s*[|┃│]+\s*');
final _innerDecor = RegExp(r'\s*[\u2022\u2500-\u25FF\u2605\u2606\u2B50]+\s*');
final _vodPrefix = RegExp(r'^VOD(?:\s*[-–:|_·]\s*|\s+)(?=\S)');
final _seriesPrefix = RegExp(r'^(SERIES?)\s*[-–:|_]\s*(?=\S)');

/// Nombre de categoría o de grupo del proveedor, sin adornos: «★VOD-EJEMPLO★» →
/// «EJEMPLO», «⭐GRUPO⭐» → «GRUPO», «ES┃DEPORTES» → «ES · DEPORTES». El
/// país se queda: es lo que separa dos grupos que se llaman igual.
String cleanGroupName(String raw) => _memo(_groups, raw, (raw) {
      var t = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
      var before = '';
      while (t != before) {
        before = t;
        t = t.replaceAll(_edgeDecor, '').replaceAll(_groupEdges, '');
      }
      final bare = t.replaceFirst(_vodPrefix, '');
      if (_readable(bare)) t = bare;
      t = t
          .replaceFirstMapped(_seriesPrefix, (m) => '${m[1]} · ')
          .replaceAll(_groupBars, ' · ')
          .replaceAll(_innerDecor, ' · ')
          .replaceAllMapped(RegExp(r'\b(\d+)-(FPS)\b'), (m) => '${m[1]} ${m[2]}')
          .trim();
      return t.isEmpty ? raw.trim() : t;
    });

/// Rótulos de una lista de grupos, en su orden. El limpiador solo presenta: si
/// deja iguales dos nombres distintos, los dos se enseñan como los escribe el
/// proveedor. Los que ya venían idénticos llevan su número.
List<String> groupLabels(Iterable<String> raws) {
  final names = [for (final r in raws) r.trim()];
  final wanted = <String, Set<String>>{};
  for (final n in names) {
    (wanted[cleanGroupName(n).toLowerCase()] ??= {}).add(n);
  }
  final used = <String, int>{};
  return [
    for (final n in names)
      () {
        final clean = cleanGroupName(n);
        final label = wanted[clean.toLowerCase()]!.length > 1 ? n : clean;
        final times = used[label] = (used[label] ?? 0) + 1;
        return times == 1 ? label : '$label · $times';
      }(),
  ];
}

const _plain = {
  'á': 'a', 'à': 'a', 'ä': 'a', 'â': 'a', 'ã': 'a', 'å': 'a', //
  'é': 'e', 'è': 'e', 'ë': 'e', 'ê': 'e', 'í': 'i', 'ì': 'i', 'ï': 'i',
  'î': 'i', 'ó': 'o', 'ò': 'o', 'ö': 'o', 'ô': 'o', 'õ': 'o', 'ú': 'u',
  'ù': 'u', 'ü': 'u', 'û': 'u', 'ñ': 'n', 'ç': 'c',
};

/// Título en minúsculas, sin tildes ni signos, para comparar dos nombres.
String titleKey(String title) => title
    .toLowerCase()
    .split('')
    .map((c) => _plain[c] ?? c)
    .join()
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
    .trim();

/// Rótulo de una versión: lo que la distingue («4K · LATINO»), o el nombre
/// original si no trae etiquetas.
String versionLabel(String raw) {
  final p = parseProviderTitle(raw);
  return p.badges.isEmpty ? raw.trim() : p.badges.join(' · ');
}

final _episodeCode = RegExp(
  r'(s\d{1,3}\s*[ex]\s*\d{1,4}|\bt\d{1,3}\s*[ex]\s*\d{1,4}|\b\d{1,2}x\d{1,4}\b)',
  caseSensitive: false,
);
final _genericEpisode = RegExp(
  r'^(episodio|episode|epis[oó]dio|[eé]pisode|folge|b[oö]l[uü]m|cap[ií]tulo|cap|ep|e|серия|эпизод)?\.?\s*#?\d+$',
  caseSensitive: false,
);

/// Título propio de un episodio, o null si el proveedor solo da un número
/// («Serie - S01E03 - Episodio 3»): entonces la ficha escribe «Episodio 3» en
/// el idioma de la app o usa el nombre de TMDb.
String? cleanEpisodeTitle(String raw, {String? seriesName}) {
  var t = raw.replaceAll(_extension, '').replaceAll(RegExp(r'\s+'), ' ').trim();
  final code = _episodeCode.firstMatch(t);
  if (code != null) {
    final after = t.substring(code.end);
    final before = t.substring(0, code.start);
    final cleanAfter = _trimSeparators(after);
    // Lo que va detrás del código es el título; si no hay nada, lo de delante
    // suele ser el nombre de la serie.
    t = cleanAfter.isNotEmpty ? cleanAfter : _trimSeparators(before);
  }
  if (seriesName != null && seriesName.trim().isNotEmpty) {
    final names = {
      seriesName.trim().toLowerCase(),
      parseProviderTitle(seriesName).title.toLowerCase(),
    };
    for (final s in names) {
      if (t.toLowerCase() == s) return null;
      if (t.toLowerCase().startsWith(s)) {
        final rest = t.substring(s.length);
        // Solo si sigue un separador: «Lost» no se come «Lost in Space».
        if (RegExp(r'^\s*[-–:|(]').hasMatch(rest)) {
          t = parseProviderTitle(_trimSeparators(rest)).title;
        }
      }
    }
  }
  t = _trimSeparators(t);
  if (t.isEmpty || _genericEpisode.hasMatch(t)) return null;
  return t;
}

String _trimSeparators(String s) => s
    .replaceAll(RegExp(r'^[\s\-–:|.]+'), '')
    .replaceAll(RegExp(r'[\s\-–:|]+$'), '')
    .trim();
