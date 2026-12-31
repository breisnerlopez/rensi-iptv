import 'package:http/http.dart' as http;

/// De dónde se acepta una actualización: lista cerrada y solo HTTPS.
///
/// La firma del APK ya impide instalar otra app; esto evita además pedir nada a
/// un servidor ajeno si la respuesta de la API viniera alterada.
class UpdateHosts {
  const UpdateHosts.github() : simulated = null;

  /// Variante QA: además, el mismo servidor que la fuente simulada.
  const UpdateHosts.simulated(Uri this.simulated);

  final Uri? simulated;

  static const _downloads = '/breisnerlopez/rensi-iptv/releases/download/';

  /// Adonde redirige GitHub las descargas (comprobado con la 2.23.0:
  /// `release-assets`; `objects` es la dirección anterior).
  static const _redirects = {
    'api.github.com',
    'github.com',
    'objects.githubusercontent.com',
    'release-assets.githubusercontent.com',
  };

  bool _isSimulated(Uri u) {
    final s = simulated;
    return s != null &&
        u.scheme == s.scheme &&
        u.host == s.host &&
        u.port == s.port;
  }

  static bool _isSecure(Uri u) =>
      u.scheme == 'https' && u.port == 443 && u.userInfo.isEmpty;

  /// Dirección publicada en una versión.
  bool allowsAsset(Uri u) =>
      _isSimulated(u) ||
      (_isSecure(u) && u.host == 'github.com' && u.path.startsWith(_downloads));

  bool _allows(Uri u) =>
      _isSimulated(u) || (_isSecure(u) && _redirects.contains(u.host));

  /// GET que sigue las redirecciones una a una y solo a [_redirects].
  Future<http.StreamedResponse> get(
    http.Client client,
    Uri uri,
    Map<String, String> headers,
  ) async {
    var target = uri;
    for (var hop = 0; hop <= 5; hop++) {
      if (!_allows(target)) {
        throw http.ClientException('servidor no permitido', target);
      }
      final response = await client.send(
        http.Request('GET', target)
          ..followRedirects = false
          ..headers.addAll(headers),
      );
      final location = response.headers['location'];
      if (!const {301, 302, 303, 307, 308}.contains(response.statusCode) ||
          location == null) {
        return response;
      }
      await response.stream.drain<void>();
      target = target.resolve(location);
    }
    throw http.ClientException('demasiadas redirecciones', uri);
  }
}
