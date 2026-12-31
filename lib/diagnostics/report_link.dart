import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:rensi_iptv/security/lan_guard.dart';
import 'package:rensi_iptv/services/cast/local_file_server.dart';

/// Sirve el informe en la red de casa para bajarlo con el teléfono.
///
/// La dirección lleva una parte al azar y vale mientras la pantalla está
/// abierta. Nada pasa por internet.
class ReportLink {
  ReportLink._(this._server, this.uri);

  final HttpServer _server;
  final Uri uri;

  static Future<ReportLink> open(
    Uint8List bytes,
    String fileName, {
    InternetAddress? address,
  }) async {
    final host = address?.address ?? await LocalFileServer().lanIp();
    if (host == null) throw const SocketException('sin red local');
    final server = await HttpServer.bind(address ?? InternetAddress.anyIPv4, 0);
    final random = Random.secure();
    final token = base64Url.encode(
      List.generate(9, (_) => random.nextInt(256)),
    );
    final link = ReportLink._(
      server,
      Uri(scheme: 'http', host: host, port: server.port, path: '/$token'),
    );
    server.lanOnly.listen((request) async {
      try {
        final response = request.response;
        if (request.method != 'GET' || request.uri.path != link.uri.path) {
          response.statusCode = HttpStatus.notFound;
        } else {
          response.headers
            ..contentType = ContentType('text', 'plain', charset: 'utf-8')
            ..set('content-disposition', 'attachment; filename="$fileName"')
            ..set(HttpHeaders.cacheControlHeader, 'no-store');
          response.add(bytes);
        }
        await response.close();
      } catch (_) {
        // El teléfono cortó: puede volver a intentarlo.
      }
    }, onError: (Object _) {});
    return link;
  }

  Future<void> close() => _server.close(force: true);
}
