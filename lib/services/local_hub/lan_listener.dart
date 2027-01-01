// La única pieza de la app que abre un puerto hacia la red: lo ata a las
// direcciones privadas del aparato (nunca a «todas»), y solo deja pasar
// peticiones que vienen de la red local y piden por una dirección local.
//
// Quien necesite escuchar en la red pide un [LanListener]; un test
// (test/services/local_hub/lan_listener_guard_test.dart) impide que aparezca
// otro `HttpServer.bind` hacia la red en `lib/`.
import 'dart:async';
import 'dart:io';

import '../../security/lan_guard.dart';
import '../cast/cast_lan_address.dart';

class LanListener {
  LanListener._(this._servers, this.port) {
    for (final server in _servers) {
      // Quien abre y se va sin saludar no es un fallo del servidor.
      server.lanOnly.listen(_requests.add, onError: (_) {});
    }
  }

  final List<HttpServer> _servers;
  final _requests = StreamController<HttpRequest>();

  /// El puerto, el mismo en todas las direcciones.
  final int port;

  /// Las direcciones en las que escucha.
  List<InternetAddress> get addresses =>
      [for (final s in _servers) s.address];

  /// Peticiones de la red local. Las demás ya se contestaron con 403.
  Stream<HttpRequest> get requests => _requests.stream;

  /// `http(s)://<ip>:<puerto>` de cada dirección, la preferida primero.
  List<Uri> bases({bool secure = false}) => [
        for (final a in addresses)
          Uri(scheme: secure ? 'https' : 'http', host: a.address, port: port)
      ];

  /// Abre en las direcciones privadas del aparato ([addresses] en pruebas:
  /// `[InternetAddress.loopbackIPv4]`). Null si no hay red local o el puerto
  /// está ocupado en todas. Con [tls], sirve cifrado.
  static Future<LanListener?> open({
    int port = 0,
    List<InternetAddress>? addresses,
    SecurityContext? tls,
  }) async {
    final wanted = addresses ?? await castLanAddresses();
    final servers = <HttpServer>[];
    var bound = port;
    for (final address in wanted) {
      // Nunca «todas las interfaces» ni una dirección pública: eso sería
      // escuchar en una red que no es la de casa.
      if (!address.isLoopback && !isPrivateIPv4(address)) continue;
      try {
        final server = tls == null
            ? await HttpServer.bind(address, bound)
            : await HttpServer.bindSecure(address, bound, tls);
        bound = server.port; // las siguientes, en el mismo
        servers.add(server);
      } on SocketException {
        // Esa interfaz se fue o el puerto está ocupado en ella: bastan las
        // demás.
      }
    }
    return servers.isEmpty ? null : LanListener._(servers, bound);
  }

  Future<void> close() async {
    await Future.wait([for (final s in _servers) s.close(force: true)]);
    // Sin esperar: si nadie llegó a escuchar, ese cierre no termina nunca.
    unawaited(_requests.close());
  }
}
