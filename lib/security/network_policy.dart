/// Servicios de internet con los que la app habla siempre cifrado.
///
/// El tráfico en claro queda para los servidores que añade el usuario (la
/// mayoría de los paneles de IPTV no tienen HTTPS) y para la red local. La
/// misma lista está en `res/xml/network_security_config.xml`, que solo obliga
/// al código nativo: `dart:io` y libmpv no la leen. De que coincidan y de que
/// ninguna dirección del código empiece por `http://` se encarga
/// `test/security/network_policy_test.dart`.
const secureServiceDomains = {
  'themoviedb.org',
  'tmdb.org',
  'trakt.tv',
  'google.com',
  'googleapis.com',
  'googleusercontent.com',
  'opensubtitles.com',
  'github.com',
  'githubusercontent.com',
};

/// Verdadero si [host] es de uno de [secureServiceDomains].
bool isSecureService(String host) {
  final h = host.toLowerCase();
  return secureServiceDomains.any((d) => h == d || h.endsWith('.$d'));
}

/// Falso solo para `http://` hacia uno de esos servicios.
bool isAllowedByPolicy(Uri uri) =>
    uri.scheme.toLowerCase() != 'http' || !isSecureService(uri.host);
