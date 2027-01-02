/// Reglas de escritura para los textos en español.
library;

/// Marcas, nombres de secciones de Rensi y teclas del mando. Las únicas palabras
/// que pueden llevar mayúscula en mitad de una frase.
const properNames = {
  // Marcas y nombres propios.
  'Rensi', 'Google', 'Google TV', 'Google Drive', 'Google Cloud', 'Drive',
  'Android', 'GitHub', 'OpenSubtitles', 'Trakt', 'Xtream', 'Xtream Codes',
  'Dolby Vision', 'Full HD', 'Wi-Fi', 'Wi‑Fi', 'Another IPTV Player', 'Client ID', 'OAuth',
  // Secciones y pantallas que el texto nombra.
  'Ajustes', 'Inicio', 'Películas', 'Series', 'Guía', 'Descargas',
  'Diagnóstico', 'Subtítulos', 'Mi lista', 'Recientes', 'Seguir viendo', 'Control parental', 'Buscar',
  // El juego de la sala de atrás y sus personajes.
  'El Acomodador', 'Acomodador', 'Destripe', 'Destripes',
  // Teclas y botones.
  'Atrás', 'Enviar',
};

final _names = RegExp(
    '(?<![\\p{L}])(?:${(properNames.toList()
          ..sort((a, b) => b.length - a.length)).map(RegExp.escape).join('|')})'
    '(?![\\p{L}])',
    unicode: true);

/// Una mayúscula seguida de minúscula tras otra palabra de la misma frase.
/// Tras «.», «:», «?», «!», «→», «(», ««» o salto de línea empieza otra; las
/// siglas (TMDb, EPG, URL) no cuentan.
final _capital = RegExp(
    r'(?<=[\p{Ll}\p{N}\p{Lu},;%»)][ \u00a0])\p{Lu}\p{Ll}+(?!\p{Lu})\b',
    unicode: true);

/// Palabras con mayúscula «a la inglesa» de [text].
List<String> englishCapitals(String text) {
  // Un nombre propio sigue contando como palabra para la que va detrás.
  final plain = text.replaceAll(_names, 'x');
  return [for (final m in _capital.allMatches(plain)) m[0]!];
}

/// Palabras que solo existen en inglés (en la interfaz).
final _english = RegExp(
    r'\b(?:the|and|of|with|your|you|for|from|playlists?|settings|save|select|'
    r'loading|load|search|movies?|channels?|live|watch|play|pause|next|back|'
    r'enter|password|username|user|cancel|delete|add|remove|edit|update|'
    r'downloads?|stream(?:ing|s)?|tracks?|disabled|enabled|default|cast|'
    r'casting|home|browse|favorites|history|subtitles?|backup|restore|online|'
    r'offline|buffer(?:ing)?|screen|list|type|new|name|is|not|to)\b',
    caseSensitive: false);

/// Trozos ingleses que se quedan así: cabecera HTTP, la tecla «Live TV» del
/// mando (así viene rotulada), nombre del proyecto del
/// que parte Rensi, direcciones y la palabra clave `select` de un mensaje ICU
/// (`{parte, select, …}`), que no es texto.
final _kept = RegExp(
    r'User-Agent|Another IPTV Player|Live TV|https?://\S+|\{\w+, select,');

List<String> englishWords(String text) => [
      for (final m in _english.allMatches(text.replaceAll(_kept, ''))) m[0]!
    ];

/// Se escriben igual en los dos idiomas (o son unidades).
const _shared = {
  'audio', 'cable', 'compatible', 'director', 'dvr (experimental)', 'general',
  'hardware', 'mono', 'normal', 'original', 'saga', 'series',
  'rensi · series', 'software', 'visible', 'zoom', 'trakt',
};

/// Si [text] es su original en inglés sin traducir.
bool sameAsEnglish(String text, String english) {
  if (text != english) return false;
  final core = text
      .replaceAll(_kept, '')
      .replaceAll(RegExp(r'^[\s:·]+|[\s:·]+$'), '')
      .toLowerCase();
  // Las siglas (URL, PIN, TMDb) y las unidades sueltas («h min») no se traducen.
  final word = RegExp(r'\p{Ll}{3,}', unicode: true);
  return word.hasMatch(
          text.replaceAll(_kept, '').replaceAll(RegExp(r'\bmin\b'), '')) &&
      !_shared.contains(core);
}
