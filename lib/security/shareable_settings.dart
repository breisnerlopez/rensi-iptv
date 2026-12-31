import 'dart:convert';

/// Parámetros de una URL que identifican una cuenta.
const _secretParams = {
  'username', 'user', 'u', 'password', 'pass', 'pwd', 'p', 'token', //
  'access_token', 'auth', 'key', 'apikey', 'api_key', 'sid', 'mac', 'sig',
};

final _streamPath = RegExp(r'/(live|movie|series|timeshift)/[^/]+/[^/]+');

/// Verdadero si [text] es una URL que lleva una cuenta dentro, como la guía
/// `xmltv.php?username=…&password=…` de un panel.
bool urlCarriesCredentials(String text) {
  final uri = Uri.tryParse(text.trim());
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) return false;
  if (uri.userInfo.isNotEmpty || _streamPath.hasMatch(uri.path)) return true;
  return uri.query.split('&').any(
      (pair) => _secretParams.contains(pair.split('=').first.toLowerCase()));
}

/// [settings] sin las direcciones que llevan una cuenta dentro, para una copia
/// que se anuncia sin secretos. Quita solo la fuente afectada, no la lista.
Map<String, dynamic> withoutEmbeddedCredentials(Map<String, dynamic> settings) {
  final out = <String, dynamic>{};
  settings.forEach((key, value) {
    final (keep, clean) = _clean(value);
    if (keep) out[key] = clean;
  });
  return out;
}

/// (se conserva, valor limpio)
(bool, Object?) _clean(Object? value) {
  switch (value) {
    case final String s:
      final start = s.trimLeft();
      if (start.startsWith('[') || start.startsWith('{')) {
        try {
          final before = jsonDecode(s);
          final (keep, after) = _clean(before);
          if (!keep) return (false, null);
          // Sin cambios se devuelve tal cual, letra por letra.
          return (true, jsonEncode(before) == jsonEncode(after) ? s : jsonEncode(after));
        } on FormatException {
          // Texto normal que empieza por un corchete.
        }
      }
      return (!urlCarriesCredentials(s), s);
    case final List<Object?> list:
      final kept = [
        for (final item in list)
          if (_clean(item) case (true, final clean)) clean,
      ];
      return (true, list is List<String> ? kept.cast<String>().toList() : kept);
    case final Map<String, dynamic> map:
      final clean = withoutEmbeddedCredentials(map);
      // Una fuente a medias no sirve: se quita entera.
      return (clean.length == map.length, clean);
    default:
      return (true, value);
  }
}
