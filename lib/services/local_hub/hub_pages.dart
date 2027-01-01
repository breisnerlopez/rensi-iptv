// Los archivos de la página del navegador, servidos por la puerta HTTP. Solo
// coincidencia exacta de ruta: sin directorios, sin normalizar, sin disco.
import 'dart:io';

class HubPage {
  const HubPage(this.type, this.bytes);

  /// `Content-Type` completo (`text/html; charset=utf-8`).
  final String type;
  final List<int> bytes;

}

class HubPages {
  HubPages(this.files);

  /// Ruta exacta (`/index.html`) → archivo.
  final Map<String, HubPage> files;

  /// Cada archivo comprimido, una sola vez ([] = no compensa).
  final Map<String, List<int>> _gzipped = {};

  List<int>? _packed(String path, HubPage page) {
    final packed = _gzipped.putIfAbsent(path, () {
      if (page.bytes.length < 1024) return const [];
      final z = gzip.encode(page.bytes);
      return z.length < page.bytes.length ? z : const [];
    });
    return packed.isEmpty ? null : packed;
  }

  static final _host = RegExp(r'^(\d{1,3}\.){3}\d{1,3}(:\d{1,5})?$');

  /// Para `LocalHub.pages` / `HubGate.pages`. false = no es mío (404).
  Future<bool> call(HttpRequest request) async {
    if (request.method != 'GET') return false;
    final path = request.uri.path == '/' ? '/index.html' : request.uri.path;
    final page = files[path];
    if (page == null) return false;
    // El Host ya pasó el filtro de red local; aun así solo se copia a la
    // cabecera si es una IP con puerto, nada más.
    final host = request.headers.value(HttpHeaders.hostHeader) ?? '';
    final ws = _host.hasMatch(host) ? ' ws://$host' : '';
    request.response.headers
      ..set(HttpHeaders.contentTypeHeader, page.type)
      ..set(
          'Content-Security-Policy',
          "default-src 'none'; script-src 'self'; style-src 'self'; "
              "img-src 'self' https://image.tmdb.org; connect-src 'self'$ws; "
              "manifest-src 'self'; base-uri 'none'; form-action 'none'; "
              "frame-ancestors 'none'");
    final packed = (request.headers.value(HttpHeaders.acceptEncodingHeader) ?? '')
            .toLowerCase()
            .split(',')
            .any((e) => e.trim().split(';').first == 'gzip')
        ? _packed(path, page)
        : null;
    request.response.headers.set(HttpHeaders.varyHeader, 'Accept-Encoding');
    if (packed != null) {
      request.response.headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
    }
    request.response.add(packed ?? page.bytes);
    await request.response.close();
    return true;
  }
}
