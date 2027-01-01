/// Qué es un vídeo de Drive según su nombre (y el de sus carpetas).
class DriveVideoName {
  const DriveVideoName({
    required this.title,
    this.year,
    this.season,
    this.episode,
  });

  final String title;
  final int? year;
  final int? season;
  final int? episode;

  bool get isEpisode => episode != null;
}

final _brackets = RegExp(r'\[[^\]]*\]|\{[^}]*\}');

/// Lo que va entre corchetes se tira, salvo que sea el episodio: «[Cap.102]».
final _bracketEpisode = RegExp(
  r'^\W*(?:s\d{1,2}[ ._\-]*e\d{1,3}|\d{1,2}x\d{2,3}|'
  r'(?:cap[ií]tulo|cap|episodio|episode|epis?|ep)[ ._\-]*\d{1,4})\W*$',
  caseSensitive: false,
);
final _release = RegExp(
  r'\b(2160p|1080[pi]|720p|576p|480p|4k|uhd|fhd|full ?hd|micro ?hd|hd|hdr10?|'
  r'hdr|dv|x26[45]|h ?26[45]|hevc|avc|av1|blu-?ray|b[rd]-?rip|bd-?remux|'
  r'web-?rip|web-?dl|hd-?rip|dvd-?rip|dvd|hdtv|xvid|divx|aac|e?ac3|ddp?5|'
  r'dts|truehd|atmos|flac|mp3|remux|proper|repack|unrated|extended|imax|'
  r'screener|castellano|latino|dual|vose|subtitulado|subs?|esp|spa|eng|lat|'
  r'multi|8bit|10bit)\b',
  caseSensitive: false,
);
final _site = RegExp(r'^\s*www[. ]\S+?[. ](?:com|net|org|tv|to|cc|me)\b[ \-–]*',
    caseSensitive: false);
final _sxe = RegExp(
  r'\bs(\d{1,2})[ .\-_]*e(\d{1,3})(?!\d)',
  caseSensitive: false,
);
final _nxe = RegExp(r'(?<![\dx])(\d{1,2})x(\d{2,3})(?!\d)', caseSensitive: false);
final _words = RegExp(
  r'\b(?:season|temporada|temp|saison|staffel|t)[ .\-_]*(\d{1,2})\b'
  r'.*?\b(?:episode|episodio|episódio|cap[ií]tulo|cap|ep|folge|e)[ .\-_]*(\d{1,3})\b',
  caseSensitive: false,
);
final _episodeWord = RegExp(
  r'\b(?:episode|episodio|episódio|cap[ií]tulo|cap|ep|folge|e)[ .\-_]*(\d{1,3})\b',
  caseSensitive: false,
);

/// Sin carpeta de temporada la palabra tiene que ser inequívoca: una «e» suelta
/// no basta, «E05» sí. «Cap 102» es la temporada 1, capítulo 2.
final _episodeAlone = RegExp(
  r'\b(?:(episode|episodio|episódio|epis?|ep|folge)|(cap[ií]tulo|cap))[ .\-_#]*'
  r'(\d{1,4})\b|\be(\d{2,3})\b',
  caseSensitive: false,
);
final _leadingNumber = RegExp(r'^(\d{1,3})(?:\s*[-. ]\s*|$)');

/// «Título - 01», «Título 01», «Título - 01 - El regreso».
final _trailingNumber =
    RegExp(r'^(.+?)(\s*[-–#]\s*|\s+)(\d{1,3})(?:\s+[-–]\s+.*)?$');

/// «01 - Piloto», «1. Piloto», «03» (sobre el nombre sin normalizar).
final _leadingRaw = RegExp(r'^\s*(\d{1,3})(?:\s*([-–.)_])\s*|\s+|$)(?!\d)');
final _seasonFolder = RegExp(
  r'^(?:(.*?)[ \-]*)?\b(?:season|temporada|temp|saison|staffel|s|t)[ .\-_]*(\d{1,2})\b',
  caseSensitive: false,
);
final _yearParens = RegExp(r'[(\[]((?:19|20)\d{2})[)\]]');
final _yearBare = RegExp(r'(?<!\d)((?:19|20)\d{2})(?!\d)');

/// Analiza [fileName]. [folders] son las carpetas que lo contienen, de la más
/// cercana a la más lejana: «Serie/Temporada 2/03.mkv» se entiende así.
///
/// Para una carpeta entera, [parseDriveFolderVideos]: ve además lo que solo se
/// nota comparando los archivos entre sí.
DriveVideoName parseDriveVideoName(
  String fileName, [
  List<String> folders = const [],
]) {
  final raw = _stripExtension(fileName);
  // El año entre paréntesis se busca antes de limpiar los corchetes.
  final parens = _yearParens.allMatches(raw).lastOrNull;
  final text = _normalize(raw);

  for (final re in [_sxe, _nxe, _words]) {
    final m = re.firstMatch(text);
    if (m == null) continue;
    final head = _title(text.substring(0, m.start));
    final show = head.$1.isNotEmpty ? head : _showFromFolders(folders);
    if (show.$1.isEmpty) break;
    return DriveVideoName(
      title: show.$1,
      year: show.$2,
      season: int.parse(m.group(1)!),
      episode: int.parse(m.group(2)!),
    );
  }

  // Dentro de una carpeta de temporada basta con el número del episodio.
  final folderSeason = _seasonOf(folders);
  if (folderSeason != null) {
    final show = _showFromFolders(folders);
    final episode = _episodeWord.firstMatch(text)?.group(1) ??
        _leadingNumber.firstMatch(text)?.group(1) ??
        _trailing(text)?.number;
    if (episode != null && show.$1.isNotEmpty) {
      return DriveVideoName(
        title: show.$1,
        year: show.$2,
        season: folderSeason,
        episode: int.parse('$episode'),
      );
    }
  }

  // «Serie [Cap.102]»: el número ya dice la temporada. Un «Cap 02» o un
  // «Episodio 4» sin temporada puede ser el título de una película («Star
  // Wars Episodio 4»): eso solo lo decide el conjunto de la carpeta.
  final alone = _wordNumber(text, folders);
  if (alone != null && alone.season != null) {
    return alone.asEpisode(alone.season!);
  }

  if (parens != null) {
    final before = _title(_normalize(raw.substring(0, parens.start)),
        keepYear: true);
    if (before.$1.isNotEmpty) {
      return DriveVideoName(
        title: before.$1,
        year: int.parse(parens.group(1)!),
      );
    }
  }
  final (title, year) = _title(text);
  return DriveVideoName(title: title.isEmpty ? raw.trim() : title, year: year);
}

/// Los vídeos de UNA carpeta, en el mismo orden que [fileNames]. Además de lo
/// que dice cada nombre por sí solo, reconoce capítulos en las formas ambiguas
/// («Serie - 01», «Serie 01», «Serie Cap 2», «01 - Piloto»), pero solo con la
/// evidencia del conjunto, porque las mismas formas nombran películas («El
/// Padrino - 02», «Rocky 3», «Star Wars Episodio 4», «01 - Casablanca»). Ante
/// la duda, película. Hace falta todo esto:
///
/// - tres o más archivos de la misma carpeta con el mismo título (o, los
///   numerados al principio, una carpeta con nombre que haga de título);
/// - numerados desde el 1, sin repetir y sin huecos grandes;
/// - todos con la misma marca clara: números de anchura fija en todo el
///   conjunto («01»…«24») o «Cap»; con guion o «Episodio» solo si se conocen
///   las duraciones. Un número pelado de otra anchura («Rocky 3» junto a
///   «Rocky 04») anula el grupo;
/// - duraciones ([durations], si Drive las da) parecidas y de capítulo, no de
///   película;
/// - que la carpeta no diga que es de películas («Películas», «Saga», «Top
///   100»…).
///
/// Por prudencia quedan como vídeos sueltos, y es lo querido: un capítulo solo
/// o dos («Cap 02», «E05»), una miniserie con capítulos de 90 minutos, y una
/// tanda que no trae el 1 («13»…«24»). Con `S01E02`, `1x02` o dentro de una
/// carpeta «Temporada N» se reconocen siempre.
List<DriveVideoName> parseDriveFolderVideos(
  List<String> fileNames, [
  List<String> folders = const [],
  List<Duration?> durations = const [],
]) {
  final out = [for (final n in fileNames) parseDriveVideoName(n, folders)];
  if (fileNames.length < _minEpisodes) return out;
  if (folders.isNotEmpty && _movieFolder.hasMatch(driveTitleKey(folders.first))) {
    return out;
  }
  final season = _seasonOf(folders) ?? 1;
  Duration? duration(int i) => i < durations.length ? durations[i] : null;

  final byTitle = <String, List<(int, _Numbered)>>{};
  for (final (i, name) in fileNames.indexed) {
    if (out[i].isEpisode) continue;
    final text = _normalize(_stripExtension(name));
    final n = _wordNumber(text, folders) ?? _trailing(text);
    if (n != null) (byTitle[driveTitleKey(n.title)] ??= []).add((i, n));
  }
  for (final group in byTitle.values) {
    if (!_looksLikeSeries(
        [for (final (_, n) in group) n],
        [for (final (i, _) in group) duration(i)])) {
      continue;
    }
    for (final (i, n) in group) {
      out[i] = n.asEpisode(season);
    }
  }

  // Numerados al principio: el título es el de la carpeta.
  final show = _showFromFolders(folders);
  if (show.$1.isEmpty) return out;
  final leading = <(int, _Numbered)>[];
  final rest = <int, String>{};
  for (final (i, name) in fileNames.indexed) {
    if (out[i].isEpisode) continue;
    final m = _leadingRaw
        .firstMatch(_stripExtension(name).replaceAll(_brackets, ''));
    if (m == null) continue;
    rest[i] = m.input.substring(m.end);
    final digits = m.group(1)!;
    final padded = digits.length > 1 && digits.startsWith('0');
    final clear = m.group(2) != null || m.end == m.input.length;
    leading.add((
      i,
      _Numbered(
        show.$1,
        show.$2,
        int.parse(digits),
        width: digits.length,
        mark: padded
            ? _Mark.padded
            : clear
                ? _Mark.dashed
                : _Mark.none,
      ),
    ));
  }
  bool series(List<(int, _Numbered)> g) => _looksLikeSeries(
      [for (final (_, n) in g) n], [for (final (i, _) in g) duration(i)]);
  // Si no cuadran todos, sin los de número pelado: «12 Monos» junto a
  // «1. Piloto», «2. …» no es un archivo numerado.
  if (!series(leading)) {
    leading.removeWhere((e) => e.$2.mark == _Mark.none);
  }
  // «01 - El Padrino (1972)», «02 - Casablanca»: películas numeradas. Los
  // capítulos no llevan año, y o no llevan título tras el número o comparten
  // uno («01 - Capítulo 1»). Con títulos distintos solo se aceptan si las
  // duraciones dicen que son capítulos («01 - Piloto», «02 - El faro»).
  final texts = [for (final (i, _) in leading) rest[i]!];
  if (texts.any(_yearParens.hasMatch)) return out;
  final timed = leading.every((e) => duration(e.$1) != null);
  if (!timed && !_shareBase(texts)) return out;
  if (series(leading)) {
    for (final (i, n) in leading) {
      out[i] = n.asEpisode(season);
    }
  }
  return out;
}

/// Lo que sigue al número es lo mismo en todos (o nada): empiezan por la
/// misma palabra, sin contar artículos.
bool _shareBase(List<String> texts) {
  const articles = {'el', 'la', 'los', 'las', 'un', 'una', 'the', 'a', 'de'};
  String? base;
  for (final t in texts) {
    final words = driveTitleKey(_title(_normalize(t)).$1)
        .split(' ')
        .where((w) => w.isNotEmpty && !articles.contains(w));
    final first = words.firstOrNull;
    if (first == null) {
      if (_normalize(t).isNotEmpty) return false;
      continue;
    }
    if (RegExp(r'^\d+$').hasMatch(first)) return false;
    if ((base ??= first) != first) return false;
  }
  return true;
}

const _minEpisodes = 3;

/// A partir de aquí es una película, no un capítulo.
const _movieLength = Duration(minutes: 75);

/// Carpetas que dicen ser de películas (sobre la clave sin tildes).
final _movieFolder = RegExp(
  r'\b(peliculas?|pelis?|movies?|films?|filmes?|cine|cinema|saga|sagas|'
  r'coleccion|colecciones|collection|trilogia|trilogy|filmografia|top|'
  r'mejores|best|lista|listas|ranking)\b',
);

/// La evidencia de conjunto (ver [parseDriveFolderVideos]).
bool _looksLikeSeries(List<_Numbered> group, List<Duration?> durations) {
  final n = group.length;
  if (n < _minEpisodes) return false;
  final numbers = {for (final g in group) g.number};
  if (numbers.length != n || !numbers.contains(1)) return false;
  final last = numbers.reduce((a, b) => a > b ? a : b);
  if (last > n + n ~/ 2) return false;
  // Anchura fija en TODO el conjunto («01»…«24»): es lo que delata una
  // numeración de capítulos, no que cada número empiece por cero («10» no
  // empieza). Como el 1 está, con anchura 2 o más hay un «01».
  // Al pasar de 99 a 100 la anchura crece sin dejar de ser numeración.
  final width =
      group.map((g) => g.width).reduce((a, b) => a < b ? a : b);
  final fixed = width >= 2 &&
      group.every((g) {
        final natural = '${g.number}'.length;
        return g.width == (natural > width ? natural : width);
      });
  if (!fixed && group.any((g) => g.mark == _Mark.none)) return false;

  final known = durations.nonNulls.toList()..sort();
  if (known.length < n) {
    // Sin duraciones solo valen las marcas que una película casi nunca lleva.
    return fixed ||
        group.every((g) => g.mark == _Mark.padded || g.mark == _Mark.cap);
  }
  if (known[n ~/ 2] >= _movieLength) return false;
  return known.last.inSeconds <= known.first.inSeconds * 1.6 + 120;
}

/// Cómo va marcado el número de un nombre.
enum _Mark {
  /// Pelado: «Rocky 3».
  none,

  /// Tras un guion o un punto: «Serie - 3», «3. Piloto».
  dashed,

  /// Con cero delante: «03».
  padded,

  /// «Episodio 3», «Ep 3», «E03».
  episode,

  /// «Cap 3», «Capítulo 3».
  cap,
}

class _Numbered {
  const _Numbered(this.title, this.year, this.number,
      {required this.mark, this.season, this.width = 0});
  final String title;
  final int? year;
  final int number;
  final _Mark mark;

  /// Cuántas cifras lleva escrito el número («03» → 2); 0 si va tras una
  /// palabra («Cap 3»), donde la anchura no dice nada.
  final int width;

  /// La temporada, si el propio número la dice («Cap 102»).
  final int? season;

  DriveVideoName asEpisode(int season) => DriveVideoName(
      title: title, year: year, season: season, episode: number);
}

/// «Serie Cap 02», «Serie - Capítulo 2», «Serie Episodio 4», «Serie E05»,
/// «Serie [Cap.102]». Si el nombre no trae título, el de la carpeta.
_Numbered? _wordNumber(String text, List<String> folders) {
  final m = _episodeAlone.firstMatch(text);
  if (m == null) return null;
  final head = _title(text.substring(0, m.start));
  final show = head.$1.isNotEmpty ? head : _showFromFolders(folders);
  if (show.$1.isEmpty) return null;
  var number = int.parse(m.group(3) ?? m.group(4)!);
  final cap = m.group(2) != null;
  int? season;
  if (cap && number >= 100 && number % 100 != 0) {
    season = number ~/ 100;
    number %= 100;
  }
  if (number >= 1000) return null;
  return _Numbered(show.$1, show.$2, number,
      mark: cap ? _Mark.cap : _Mark.episode, season: season);
}

/// El número con el que acaba el nombre (quitadas las marcas de calidad).
_Numbered? _trailing(String text) {
  var s = text;
  final tag = _release.firstMatch(s);
  if (tag != null && tag.start > 0) s = s.substring(0, tag.start);
  s = s.replaceAll(RegExp(r'[\s\-–(\[]+$'), '');
  final m = _trailingNumber.firstMatch(s);
  if (m == null) return null;
  final (title, year) = _title(m.group(1)!);
  if (title.isEmpty) return null;
  final digits = m.group(3)!;
  return _Numbered(
    title,
    year,
    int.parse(digits),
    width: digits.length,
    mark: digits.length > 1 && digits.startsWith('0')
        ? _Mark.padded
        : m.group(2)!.trim().isNotEmpty
            ? _Mark.dashed
            : _Mark.none,
  );
}

/// La temporada que dice la carpeta más cercana, o null.
int? _seasonOf(List<String> folders) {
  if (folders.isEmpty) return null;
  final m = _seasonFolder.firstMatch(_normalize(folders.first));
  return m == null ? null : int.parse(m.group(2)!);
}

/// La carpeta que mejor agrupa a [n] en el catálogo: la más cercana que no sea
/// la suya propia («Dune (2021)/Dune.mkv», «Serie/Temporada 1/01.mkv»). Vacía si
/// no hay ninguna.
String driveFolderLabel(DriveVideoName n, List<String> folders) {
  final own = driveTitleKey(n.title);
  for (final folder in folders) {
    final name = _normalize(folder);
    if (name.isEmpty || (n.isEpisode && _seasonFolder.hasMatch(name))) continue;
    if (driveTitleKey(parseDriveVideoName(folder).title) == own ||
        driveTitleKey(name) == own) {
      continue;
    }
    return folder.trim();
  }
  return '';
}

(String, int?) _showFromFolders(List<String> folders) {
  for (final folder in folders) {
    final name = _normalize(folder);
    final m = _seasonFolder.firstMatch(name);
    final base = m == null ? name : (m.group(1) ?? '');
    final t = _title(base);
    if (t.$1.isNotEmpty) return t;
  }
  return ('', null);
}

/// Título limpio y año. El año es el ÚLTIMO número de cuatro cifras plausible
/// que no abre el nombre: «2001 A Space Odyssey 1968», «1917 2019».
(String, int?) _title(String text, {bool keepYear = false}) {
  var s = text;
  final tag = _release.firstMatch(s);
  if (tag != null && tag.start > 0) s = s.substring(0, tag.start);
  int? year;
  if (!keepYear) {
    final m = _yearBare.allMatches(s).where((m) {
      return s.substring(0, m.start).contains(RegExp(r'[^\s(\[\-]'));
    }).lastOrNull;
    if (m != null) {
      year = int.parse(m.group(1)!);
      s = s.substring(0, m.start);
    }
  }
  s = s
      .replaceAll(RegExp(r'^[\s\-–()\[\]]+|[\s\-–(\[]+$'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return (s, year);
}

String _stripExtension(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || name.length - dot > 6) return name;
  return RegExp(r'^\.[a-zA-Z][a-zA-Z0-9]*$|^\.3gp$').hasMatch(name.substring(dot))
      ? name.substring(0, dot)
      : name;
}

String _normalize(String s) => s
    .replaceAllMapped(_brackets, (m) {
      final inner = m[0]!.substring(1, m[0]!.length - 1);
      return _bracketEpisode.hasMatch(inner) ? ' $inner ' : ' ';
    })
    .replaceFirst(_site, '')
    .replaceAll(RegExp('[._]+'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// Clave para comparar títulos: sin tildes, signos ni mayúsculas.
String driveTitleKey(String title) {
  const from = 'áàäâãåéèëêíìïîóòöôõúùüûñçý';
  const to = 'aaaaaaeeeeiiiiooooouuuuncy';
  final out = StringBuffer();
  for (final c in title.toLowerCase().split('')) {
    final i = from.indexOf(c);
    out.write(i < 0 ? c : to[i]);
  }
  final key = out
      .toString()
      .replaceAll('&', ' ')
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
      .trim();
  return key.isEmpty ? title.toLowerCase().trim() : key;
}
