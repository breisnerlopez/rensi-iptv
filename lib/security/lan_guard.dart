import 'dart:async';
import 'dart:io';

/// Verdadero si [address] es de este aparato o de la red de casa.
///
/// Los servidores locales escuchan en todas las interfaces, y en un teléfono
/// una de ellas puede ser la red móvil o una VPN.
bool isLanPeer(InternetAddress address) {
  var b = address.rawAddress;
  // IPv4 dentro de IPv6 (::ffff:a.b.c.d).
  if (b.length == 16 &&
      b.take(10).every((x) => x == 0) &&
      b[10] == 0xff &&
      b[11] == 0xff) {
    b = b.sublist(12);
  }
  if (b.length == 4) {
    return b[0] == 127 ||
        b[0] == 10 ||
        (b[0] == 172 && b[1] >= 16 && b[1] < 32) ||
        (b[0] == 192 && b[1] == 168) ||
        (b[0] == 169 && b[1] == 254);
  }
  if (b.length != 16) return false;
  return address.isLoopback ||
      (b[0] & 0xfe) == 0xfc || // fc00::/7
      (b[0] == 0xfe && (b[1] & 0xc0) == 0x80); // fe80::/10
}

/// Verdadero si la cabecera `Host` es una dirección, como las que enseña la
/// app. Un nombre delata una página de fuera que se hizo apuntar a la TV
/// (DNS rebinding) para hablarle desde el navegador de la casa.
bool isLocalHostHeader(String? host) {
  if (host == null || host.isEmpty) return true; // HTTP/1.0
  final bare = host.startsWith('[') && host.endsWith(']')
      ? host.substring(1, host.length - 1)
      : host;
  return bare == 'localhost' || InternetAddress.tryParse(bare) != null;
}

extension LanOnlyServer on HttpServer {
  /// Las peticiones que llegan de la red local; a las demás se les responde
  /// 403 sin que la pantalla se entere. No sustituye al código ni a la ruta al
  /// azar de cada servidor.
  Stream<HttpRequest> get lanOnly => where((request) {
        final peer = request.connectionInfo?.remoteAddress;
        if (peer != null &&
            isLanPeer(peer) &&
            isLocalHostHeader(request.headers.host)) {
          return true;
        }
        request.response.statusCode = HttpStatus.forbidden;
        unawaited(request.response.close().then<void>((_) {}, onError: (_) {}));
        return false;
      });
}
