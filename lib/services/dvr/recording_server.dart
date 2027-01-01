// Sirve UNA grabación al reproductor por `127.0.0.1`, con saltos (Range).
//
// El reproductor abre así las grabaciones porque es el camino que tiene
// medido: una película por HTTP. Un TS abierto como archivo local se quedó sin
// imagen con el decodificador por hardware (medido en emulador: el mismo
// archivo por HTTP se ve entero).
import 'dart:async';
import 'dart:io';
import 'dart:math';

class RecordingServer {
  HttpServer? _server;
  StreamSubscription<HttpRequest>? _sub;

  /// Empieza a servir [path] y devuelve su dirección. Solo escucha en el
  /// propio aparato y la ruta lleva una clave al azar.
  Future<String> serve(String path) async {
    await close();
    final file = File(path);
    final random = Random.secure();
    final key = [
      for (var i = 0; i < 16; i++) random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
    final server = _server =
        await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _sub = server.listen((r) => unawaited(_answer(r, file, '/$key/g.ts')));
    return 'http://127.0.0.1:${server.port}/$key/g.ts';
  }

  static Future<void> _answer(HttpRequest r, File file, String route) async {
    final out = r.response;
    try {
      if (r.uri.path != route || (r.method != 'GET' && r.method != 'HEAD')) {
        out.statusCode = HttpStatus.notFound;
        return await out.close();
      }
      final length = await file.length();
      var start = 0, end = length - 1;
      final range = RegExp(r'^bytes=(\d*)-(\d*)$')
          .firstMatch(r.headers.value(HttpHeaders.rangeHeader) ?? '');
      if (range != null) {
        // Un número que no cabe en un entero es un tramo que no existe.
        final a = range[1]!, b = range[2]!;
        final from = a.isEmpty ? null : int.tryParse(a);
        final to = b.isEmpty ? null : int.tryParse(b);
        final bad = (a.isNotEmpty && from == null) ||
            (b.isNotEmpty && to == null) ||
            (a.isEmpty && b.isEmpty);
        if (a.isEmpty && to != null) {
          start = max(0, length - to);
        } else if (from != null) {
          start = from;
          if (to != null) end = min(end, to);
        }
        if (bad || start > end || start >= length) {
          out.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          out.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$length');
          return await out.close();
        }
        out.statusCode = HttpStatus.partialContent;
        out.headers
            .set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$length');
      }
      out.headers
        ..contentType = ContentType('video', 'mp2t')
        ..set(HttpHeaders.acceptRangesHeader, 'bytes')
        ..contentLength = end - start + 1;
      if (r.method == 'HEAD') return await out.close();
      await out.addStream(file.openRead(start, end + 1));
      await out.close();
    } catch (_) {
      // El reproductor cerró (un salto, salir): no pasa nada.
      try {
        await out.close();
      } catch (_) {}
    }
  }

  Future<void> close() async {
    await _sub?.cancel();
    _sub = null;
    final server = _server;
    _server = null;
    await server?.close(force: true);
  }
}
