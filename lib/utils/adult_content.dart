/// Tells by its name what is only for adults. Playlists carry no other mark, so
/// this is a guess: use it where showing too little is better than too much.
library;

/// Whole words, in lower case and without accents. Add to it freely.
const adultWords = {
  'xxx', 'xrated', 'x-rated', 'nsfw', 'sex', 'sexo', 'sexe', 'sexy', //
  'adult', 'adults', 'adulto', 'adultos', 'adulta', 'adultas', 'adulte',
  'adultes', 'adulti', 'erwachsene', 'erwachsenen', 'yetiskin', 'hentai',
  'playboy', 'brazzers', 'milf', 'onlyfans', 'fsk18', 'fsk 18',
};

/// Parts of words, also for the languages that do not separate them.
const adultParts = {
  'porn', 'erotic', 'erotik', 'erotiq', //
  '🔞', 'порн', 'эроти', 'взросл', '成人', '色情', '情色', 'للكبار', 'إباح',
  'اباح', 'वयस्क', 'पोर्न',
};

/// Names with one of [adultWords] that are something else.
const notAdult = {'adult swim', 'young adult', 'young adults'};

// The ones that a film for everybody does not have in its title.
const _titleWords = {'xxx', 'nsfw', 'hentai', 'brazzers', 'onlyfans'};
const _titleParts = {'porn', '🔞', 'порно'};

final _eighteen = RegExp(r'\+ ?18(?!\d)|(?<!\d)18 ?\+');

/// Whether a category or group called [name] is for adults.
bool isAdultCategory(String? name) => _has(name, adultWords, adultParts);

/// The same for a title, only when it leaves no doubt.
bool isAdultTitle(String? title) => _has(title, _titleWords, _titleParts);

bool _has(String? raw, Set<String> words, Set<String> parts) {
  if (raw == null || raw.isEmpty) return false;
  var name = _fold(raw);
  for (final other in notAdult) {
    name = name.replaceAll(other, ' ');
  }
  return parts.any(name.contains) ||
      _eighteen.hasMatch(name) ||
      words.any((w) => _wordIn(name, w));
}

bool _wordIn(String name, String word) {
  for (var i = name.indexOf(word); i >= 0; i = name.indexOf(word, i + 1)) {
    final end = i + word.length;
    if ((i == 0 || !_isLetter(name.codeUnitAt(i - 1))) &&
        (end == name.length || !_isLetter(name.codeUnitAt(end)))) {
      return true;
    }
  }
  return false;
}

bool _isLetter(int c) =>
    (c >= 0x61 && c <= 0x7a) || (c >= 0x30 && c <= 0x39);

String _fold(String text) {
  const from = 'áàâãäåéèêëíìîïıóòôõöúùûüñçşğ';
  const to = 'aaaaaaeeeeiiiiiooooouuuuncsg';
  final out = StringBuffer();
  for (final c in text.toLowerCase().split('')) {
    // Accents apart from their letter.
    final code = c.codeUnitAt(0);
    if (code >= 0x300 && code <= 0x36f) continue;
    final i = from.indexOf(c);
    out.write(i < 0 ? c : to[i]);
  }
  return out.toString();
}
