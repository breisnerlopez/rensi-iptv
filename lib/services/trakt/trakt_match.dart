import 'dart:math';

/// Emparejado por título para lo que no trae id de TMDb: título normalizado,
/// año exacto y similitud ≥ 0,9. Nunca basta para subir algo a Trakt.
class TraktMatch {
  static const double threshold = 0.9;

  static final _ext = RegExp(
    r'\.(mp4|mkv|avi|ts|m3u8|mov|flv|wmv|webm)$',
    caseSensitive: false,
  );
  static final _brackets = RegExp(r'[\(\[\{][^\)\]\}]*[\)\]\}]');
  // Con dos puntos solo prefijos de idioma conocidos: «IT: Capítulo dos» y
  // «UP: …» son títulos.
  static final _prefix = RegExp(
    r'^\s*(?:[A-Z]{2,4}\s*\||(?:ES|EN|LAT|FR|DE|PT|BR|US|UK|SUB|VOSE)\s*:)\s*',
  );
  static final _tags = RegExp(
    r'\b(4k|uhd|fhd|hd|sd|2160p?|1080p?|720p?|480p?|dual|lat(ino)?|'
    r'castellano|sub(s|titulad[oa])?|cam|hdrip|bdrip|bluray|web[\s-]?dl|'
    r'x264|x265|h264|h265|hevc|hdr|\d{2,3}\s?fps)\b',
    caseSensitive: false,
  );
  static final _yearIn = RegExp(r'[\(\[]\s*((?:19|20)\d{2})\s*[\)\]]');
  static final _yearEnd = RegExp(r'\s[-–]?\s*((?:19|20)\d{2})\s*$');
  static final _notWord = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

  /// Año de estreno escrito en el título: entre paréntesis, o suelto al final
  /// si queda algo delante («Dune 2021», pero no «1917»).
  static int? yearOf(String raw) {
    final s = raw.replaceAll(_ext, '');
    final m = _yearIn.firstMatch(s) ?? _yearEnd.firstMatch(s);
    return m == null ? null : int.parse(m.group(1)!);
  }

  /// Título legible sin etiquetas de proveedor: sirve de consulta de búsqueda.
  static String clean(String raw) {
    var t = raw.replaceAll(_ext, ' ').replaceAll(_prefix, ' ');
    t = t.replaceAll(_brackets, ' ').replaceAll(_yearEnd, ' ');
    t = t.replaceAll(_tags, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.isEmpty ? raw.trim() : t;
  }

  static const _from = 'áàäâãåéèëêíìïîóòöôõúùüûñç';
  static const _to = 'aaaaaaeeeeiiiiooooouuuunc';

  static String normalize(String raw) {
    final lower = clean(raw).toLowerCase();
    final b = StringBuffer();
    for (final ch in lower.split('')) {
      final i = _from.indexOf(ch);
      b.write(i < 0 ? ch : _to[i]);
    }
    return b.toString().replaceAll('&', ' and ').replaceAll(_notWord, ' ').trim();
  }

  /// 1 = iguales, 0 = nada en común (distancia de edición relativa).
  static double similarity(String a, String b) {
    if (a == b) return 1;
    final longest = max(a.length, b.length);
    if (longest == 0) return 0;
    if ((a.length - b.length).abs() / longest > 1 - threshold) return 0;
    var prev = List<int>.generate(b.length + 1, (i) => i);
    for (var i = 1; i <= a.length; i++) {
      final cur = List<int>.filled(b.length + 1, i);
      for (var j = 1; j <= b.length; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        cur[j] = min(min(cur[j - 1], prev[j]) + 1, prev[j - 1] + cost);
      }
      prev = cur;
    }
    return 1 - prev[b.length] / longest;
  }

  /// ¿El título local [local] es el título [title] ([year]) de Trakt?
  static bool isSame(String local, String title, int? year) {
    final y = yearOf(local);
    if (y == null || year == null || y != year) return false;
    return similarity(normalize(local), normalize(title)) >= threshold;
  }
}
