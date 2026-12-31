import 'package:rensi_iptv/services/epg/epg_models.dart';

/// Nombre de canal reducido a lo que lo identifica.
class EpgName {
  const EpgName(this.core, this.country, this.loose);

  /// Letras y cifras, sin tildes, espacios, calidad ni país.
  final String core;

  /// Código de país del prefijo («PE:», «|ES|») o del sufijo («.pe»), o ''.
  final String country;

  /// [core] sin palabras de relleno (TV, canal, channel…). Vacío si no queda
  /// bastante para fiarse.
  final String loose;
}

/// Empareja los canales de una lista con los de las guías.
///
/// Orden: asignación manual → identificador (`tvg-id`) → nombre. Dentro de cada
/// paso gana el canal del mismo país y, a igualdad, la fuente más prioritaria.
class EpgMatcher {
  EpgMatcher(Iterable<EpgGuideChannel> guide) {
    for (final c in guide) {
      final id = c.guideId.trim().toLowerCase();
      if (id.isNotEmpty) {
        (_byId[id] ??= []).add(c);
        final n = normalize(id);
        _country[c.rowId] = n.country;
        if (n.core.isNotEmpty) (_byCore[n.core] ??= {}).add(c);
      }
      for (final name in c.name.split('\n')) {
        final n = normalize(name);
        if (n.core.isEmpty) continue;
        if ((_country[c.rowId] ?? '').isEmpty) _country[c.rowId] = n.country;
        (_byCore[n.core] ??= {}).add(c);
        if (n.loose.isNotEmpty) (_byLoose[n.loose] ??= {}).add(c);
      }
    }
  }

  final Map<String, List<EpgGuideChannel>> _byId = {};
  final Map<String, Set<EpgGuideChannel>> _byCore = {};
  final Map<String, Set<EpgGuideChannel>> _byLoose = {};
  final Map<int, String> _country = {};

  /// Candidatos para [channel], del mejor al peor. [manual]: identificador
  /// elegido a mano; vacío = «sin guía»; null = automático.
  List<(EpgGuideChannel, EpgMatchKind)> candidates(EpgChannelRef channel,
      {String? manual}) {
    if (manual != null) {
      return [
        for (final c in _sorted(_byId[manual.trim().toLowerCase()], ''))
          (c, EpgMatchKind.manual),
      ];
    }
    final out = <(EpgGuideChannel, EpgMatchKind)>[];
    final seen = <int>{};
    void take(Iterable<EpgGuideChannel>? from, EpgMatchKind kind,
        String country) {
      for (final c in _sorted(from, country)) {
        if (seen.add(c.rowId)) out.add((c, kind));
      }
    }

    final name = normalize(channel.name);
    final id = channel.guideId.trim().toLowerCase();
    if (id.isNotEmpty) {
      take(_byId[id], EpgMatchKind.id, name.country);
      final n = normalize(id);
      final country = n.country.isEmpty ? name.country : n.country;
      if (n.core.isNotEmpty) {
        take(_compatible(_byCore[n.core], country), EpgMatchKind.id, country);
      }
    }
    if (name.core.isNotEmpty) {
      take(_compatible(_byCore[name.core], name.country), EpgMatchKind.name,
          name.country);
    }
    if (name.loose.isNotEmpty) {
      // Sin las palabras de relleno el riesgo de confundir dos canales sube:
      // solo vale si apunta a UN canal de la guía (o a uno del mismo país).
      final loose = {
        ...?_byLoose[name.loose],
        ...?_byCore[name.loose],
      };
      final usable = _compatible(loose, name.country).toList();
      final distinct = {for (final c in usable) c.guideId.toLowerCase()};
      if (distinct.length == 1) {
        take(usable, EpgMatchKind.name, name.country);
      }
    }
    return out;
  }

  /// Descarta los de OTRO país; los que no lo dicen valen.
  Iterable<EpgGuideChannel> _compatible(
          Iterable<EpgGuideChannel>? from, String country) =>
      (from ?? const <EpgGuideChannel>[]).where((c) {
        final other = _country[c.rowId] ?? '';
        return country.isEmpty || other.isEmpty || other == country;
      });

  List<EpgGuideChannel> _sorted(
      Iterable<EpgGuideChannel>? from, String country) {
    if (from == null) return const [];
    int score(EpgGuideChannel c) =>
        country.isNotEmpty && _country[c.rowId] == country ? 0 : 1;
    return from.toList()
      ..sort((a, b) {
        final s = score(a) - score(b);
        if (s != 0) return s;
        final o = a.order - b.order;
        return o != 0 ? o : a.rowId - b.rowId;
      });
  }

  // --- Normalización ------------------------------------------------------------

  static final RegExp _prefix = RegExp(
      r'^[^\p{L}\p{N}]*([a-z]{2,3})\s*[:|\])•►–—┃│-]+\s*(?=\S)',
      unicode: true);
  static final RegExp _suffix = RegExp(r'^(.{2,})\.([a-z]{2})$');
  static final RegExp _plusHour = RegExp(r'\+\s*(\d{1,2})(?:\s*h)?(?!\d)');
  static final RegExp _split = RegExp(r'[^\p{L}\p{N}]+', unicode: true);
  static final RegExp _quality = RegExp(
      r'^(?:s?hd|fhd|uhd|qhd|sd|hq|lq|4k|8k|hevc|avc|[hx]26[45]|\d{3,4}[pi]|'
      r'\d{2}fps|raw|vip|backup|bk|bkp|op\d*|alt\d*|multi|hdr\d*|dolby)$');
  static const Set<String> _filler = {
    'tv', 'canal', 'channel', 'television', 'the', 'la', 'el', 'network', //
  };

  /// Códigos que las listas usan como prefijo o sufijo de país o idioma.
  static const Set<String> _countries = {
    'ad', 'ae', 'af', 'al', 'am', 'ar', 'arg', 'at', 'au', 'aus', 'az', 'ba', //
    'bd', 'be', 'bg', 'bh', 'bo', 'bol', 'br', 'bra', 'by', 'ca', 'can', 'ch',
    'chi', 'chl', 'cl', 'cn', 'co', 'col', 'cr', 'cu', 'cub', 'cy', 'cz', 'de',
    'deu', 'dk', 'do', 'dom', 'dz', 'ec', 'ecu', 'ee', 'eg', 'en', 'es', 'esp',
    'fi', 'fr', 'fra', 'gb', 'ge', 'ger', 'gr', 'gt', 'hk', 'hn', 'hr', 'hu',
    'id', 'ie', 'il', 'in', 'ind', 'iq', 'ir', 'is', 'it', 'ita', 'jo', 'jp',
    'ke', 'kr', 'kw', 'kz', 'lat', 'lb', 'lt', 'lu', 'lv', 'ly', 'ma', 'md',
    'me', 'mk', 'mt', 'mx', 'mex', 'my', 'ng', 'ni', 'nl', 'no', 'nz', 'om',
    'pa', 'pan', 'pe', 'per', 'ph', 'pk', 'pl', 'pol', 'por', 'pr', 'ps', 'pt',
    'py', 'pry', 'qa', 'ro', 'rs', 'ru', 'sa', 'se', 'sg', 'si', 'sk', 'spa',
    'sv', 'sy', 'th', 'tn', 'tr', 'tur', 'tw', 'ua', 'uk', 'us', 'usa', 'uy',
    'uru', 've', 'ven', 'vn', 'ye', 'za',
  };

  static const Map<String, String> _alias = {
    'arg': 'ar', 'aus': 'au', 'bol': 'bo', 'bra': 'br', 'can': 'ca', //
    'chi': 'cl', 'chl': 'cl', 'col': 'co', 'cub': 'cu', 'deu': 'de',
    'ger': 'de', 'dom': 'do', 'ecu': 'ec', 'esp': 'es', 'spa': 'es',
    'fra': 'fr', 'gb': 'uk', 'ind': 'in', 'ita': 'it', 'mex': 'mx',
    'pan': 'pa', 'per': 'pe', 'pol': 'pl', 'por': 'pt', 'pry': 'py',
    'tur': 'tr', 'usa': 'us', 'uru': 'uy', 'ven': 've', 'lat': '', 'en': '',
  };

  static String _code(String c) => _alias[c] ?? c;

  static EpgName normalize(String input) {
    var s = fold(input).trim();
    var country = '';
    final p = _prefix.firstMatch(s);
    if (p != null && _countries.contains(p.group(1))) {
      country = _code(p.group(1)!);
      s = s.substring(p.end);
    }
    final x = _suffix.firstMatch(s);
    if (x != null && _countries.contains(x.group(2))) {
      country = _code(x.group(2)!);
      s = x.group(1)!;
    }
    s = s
        .replaceAllMapped(_plusHour, (m) => ' plus${m.group(1)} ')
        .replaceAll('+', ' plus ')
        .replaceAll('&', ' and ');
    final words = s.split(_split).where((w) => w.isNotEmpty).toList();
    var kept = [
      for (final (i, w) in words.indexed)
        // La primera palabra puede SER el nombre («4K TV», «Multi»).
        if (i == 0 || !_quality.hasMatch(w)) w,
    ];
    if (kept.length > 1 && kept.last == 'full') kept = kept..removeLast();
    final core = kept.join();
    final loose = kept.where((w) => !_filler.contains(w)).join();
    return EpgName(core, country, loose.length >= 3 ? loose : '');
  }

  static const Map<String, String> _folds = {
    'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'ā': 'a', //
    'ă': 'a', 'ą': 'a', 'æ': 'ae', 'ç': 'c', 'ć': 'c', 'č': 'c', 'ď': 'd',
    'đ': 'd', 'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', 'ē': 'e', 'ę': 'e',
    'ě': 'e', 'ğ': 'g', 'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i', 'ī': 'i',
    'ı': 'i', 'ł': 'l', 'ñ': 'n', 'ń': 'n', 'ň': 'n', 'ò': 'o', 'ó': 'o',
    'ô': 'o', 'õ': 'o', 'ö': 'o', 'ø': 'o', 'ő': 'o', 'œ': 'oe', 'ř': 'r',
    'ś': 's', 'š': 's', 'ş': 's', 'ș': 's', 'ß': 'ss', 'ť': 't', 'ţ': 't',
    'ț': 't', 'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', 'ū': 'u', 'ů': 'u',
    'ű': 'u', 'ý': 'y', 'ÿ': 'y', 'ź': 'z', 'ż': 'z', 'ž': 'z',
    // Letras voladas con que las listas decoran la calidad.
    'ᴴ': 'h', 'ᴰ': 'd', 'ᶠ': 'f', 'ᵁ': 'u', 'ᴿ': 'r', 'ᴬ': 'a', 'ᵂ': 'w',
    'ˢ': 's', 'ʰ': 'h', 'ᵈ': 'd', 'ᵛ': 'v', 'ⱽ': 'v', 'ᴵ': 'i', 'ᴾ': 'p',
    'ᴷ': 'k', '⁴': '4', '⁸': '8', '⁰': '0', '⁵': '5', '⁶': '6', '²': '2',
  };

  static final RegExp _ascii = RegExp(r'^[\x00-\x7F]*$');

  /// Minúsculas sin tildes, para comparar y buscar.
  static String fold(String input) {
    final s = input.toLowerCase();
    if (_ascii.hasMatch(s)) return s;
    final out = StringBuffer();
    for (final r in s.runes) {
      if (r >= 0x300 && r < 0x370) continue; // tilde suelta
      final ch = String.fromCharCode(r);
      out.write(_folds[ch] ?? ch);
    }
    return out.toString();
  }
}
