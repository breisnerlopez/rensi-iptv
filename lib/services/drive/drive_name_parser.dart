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
final _release = RegExp(
  r'\b(2160p|1080[pi]|720p|576p|480p|4k|uhd|hdr10?|hdr|dv|x26[45]|h ?26[45]|'
  r'hevc|avc|blu-?ray|b[rd]-?rip|web-?rip|web-?dl|hd-?rip|dvd-?rip|hdtv|xvid|'
  r'divx|aac|e?ac3|ddp?5|dts|truehd|atmos|remux|proper|repack|unrated|'
  r'extended|castellano|latino|dual|vose|multi|10bit)\b',
  caseSensitive: false,
);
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
final _leadingNumber = RegExp(r'^(\d{1,3})(?:\s*[-. ]\s*|$)');
final _seasonFolder = RegExp(
  r'^(?:(.*?)[ \-]*)?\b(?:season|temporada|temp|saison|staffel|s|t)[ .\-_]*(\d{1,2})\b',
  caseSensitive: false,
);
final _yearParens = RegExp(r'[(\[]((?:19|20)\d{2})[)\]]');
final _yearBare = RegExp(r'(?<!\d)((?:19|20)\d{2})(?!\d)');

/// Analiza [fileName]. [folders] son las carpetas que lo contienen, de la más
/// cercana a la más lejana: «Serie/Temporada 2/03.mkv» se entiende así.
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
  if (folders.isNotEmpty) {
    final seasonMatch = _seasonFolder.firstMatch(_normalize(folders.first));
    if (seasonMatch != null) {
      final ep = _episodeWord.firstMatch(text) ?? _leadingNumber.firstMatch(text);
      final show = _showFromFolders(folders);
      if (ep != null && show.$1.isNotEmpty) {
        return DriveVideoName(
          title: show.$1,
          year: show.$2,
          season: int.parse(seasonMatch.group(2)!),
          episode: int.parse(ep.group(1)!),
        );
      }
    }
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
    .replaceAll(_brackets, ' ')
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
