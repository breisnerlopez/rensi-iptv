import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../local_hub/lan_listener.dart';

/// Textos de la página que ve el teléfono.
class LanPageTexts {
  const LanPageTexts({
    required this.title,
    required this.body,
    required this.choose,
    required this.sent,
    required this.failed,
  });
  final String title;
  final String body;
  final String choose;
  final String sent;
  final String failed;
}

/// Pasa una copia entre esta TV y un teléfono de la misma red, sin internet:
/// el teléfono abre la dirección del código QR y la descarga ([send]) o la
/// sube ([receive]).
///
/// La dirección lleva una parte al azar y deja de valer al cerrar la pantalla,
/// tras la primera descarga completa o a los [lifetime]: la copia contiene las
/// credenciales de las listas.
class BackupLanLink {
  BackupLanLink._(this._server, this.uri, Duration lifetime) {
    _expiry = Timer(lifetime, () {
      if (!_expired.isCompleted) _expired.complete();
      unawaited(close());
    });
  }

  /// Una TV olvidada en esta pantalla no debe ofrecer la copia toda la noche.
  static const lifetime = Duration(minutes: 10);

  late final Timer _expiry;

  static const maxBytes = 50 * 1024 * 1024;

  final LanListener _server;
  final Uri uri;

  final _received = Completer<Uint8List>();
  final _downloaded = Completer<void>();

  /// Se acabó el tiempo sin que nadie terminara.
  Future<void> get expired => _expired.future;
  final _expired = Completer<void>();

  /// La copia que ha enviado el teléfono.
  Future<Uint8List> get received => _received.future;

  /// El teléfono ha descargado la copia entera.
  Future<void> get downloaded => _downloaded.future;

  static Future<BackupLanLink> send(
    Uint8List bytes,
    String fileName, {
    InternetAddress? address,
    Duration lifetime = BackupLanLink.lifetime,
  }) async {
    final link = await _open(address, lifetime);
    link._serve((request) async {
      if (request.method != 'GET' && request.method != 'HEAD') {
        return _plain(request, HttpStatus.methodNotAllowed);
      }
      final response = request.response
        ..headers.contentType = ContentType('application', 'octet-stream')
        ..headers.set(
            'content-disposition', 'attachment; filename="$fileName"')
        ..headers.set(HttpHeaders.cacheControlHeader, 'no-store')
        ..contentLength = bytes.length;
      if (request.method == 'GET') response.add(bytes);
      await response.close();
      if (request.method == 'GET' && !link._downloaded.isCompleted) {
        link._downloaded.complete();
        link._expiry.cancel();
        // Sin forzar: los últimos bytes pueden estar aún de camino.
        unawaited(link._server.close());
      }
    });
    return link;
  }

  static Future<BackupLanLink> receive(
    LanPageTexts texts, {
    InternetAddress? address,
    Duration lifetime = BackupLanLink.lifetime,
  }) async {
    final link = await _open(address, lifetime);
    link._serve((request) async {
      if (request.method == 'GET') {
        request.response
          ..headers.contentType = ContentType.html
          ..headers.set(HttpHeaders.cacheControlHeader, 'no-store')
          ..write(_page(texts));
        return request.response.close();
      }
      if (request.method != 'POST') {
        return _plain(request, HttpStatus.methodNotAllowed);
      }
      final body = BytesBuilder(copy: false);
      await for (final chunk in request) {
        body.add(chunk);
        if (body.length > maxBytes) {
          return _plain(request, HttpStatus.requestEntityTooLarge);
        }
      }
      if (body.isEmpty) return _plain(request, HttpStatus.badRequest);
      await _plain(request, HttpStatus.ok);
      if (!link._received.isCompleted) {
        link._received.complete(body.takeBytes());
      }
    });
    return link;
  }

  static Future<BackupLanLink> _open(
    InternetAddress? address,
    Duration lifetime,
  ) async {
    // Solo en las direcciones privadas del aparato (LanListener).
    final server = await LanListener.open(
        addresses: address == null ? null : [address]);
    if (server == null) throw const SocketException('sin red local');
    final host = server.bases().first.host;
    final rng = Random.secure();
    final token = List.generate(
        8, (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    return BackupLanLink._(
      server,
      Uri(scheme: 'http', host: host, port: server.port, path: '/$token'),
      lifetime,
    );
  }

  void _serve(Future<void> Function(HttpRequest request) handle) {
    _server.requests.listen((request) async {
      try {
        if (request.uri.path != uri.path) {
          await _plain(request, HttpStatus.notFound);
        } else {
          await handle(request);
        }
      } catch (_) {
        // El teléfono cortó la conexión: puede volver a intentarlo.
      }
    }, onError: (_) {});
  }

  static Future<void> _plain(HttpRequest request, int status) {
    request.response.statusCode = status;
    return request.response.close();
  }

  Future<void> close() {
    _expiry.cancel();
    return _server.close();
  }

  static String _page(LanPageTexts t) {
    const escape = HtmlEscape();
    return '''
<!doctype html><html><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Rensi IPTV</title><style>
body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;background:#0B0A09;color:#F4EFEA;font:17px/1.5 system-ui,sans-serif}
main{max-width:26rem;padding:2rem;text-align:center}
label{display:block;margin-top:1.5rem;padding:1rem;border-radius:12px;background:#B34F33;color:#fff;font-weight:600}
input{display:none}#s{margin-top:1.5rem;min-height:3rem}
</style></head><body><main>
<h1>${escape.convert(t.title)}</h1><p>${escape.convert(t.body)}</p>
<label>${escape.convert(t.choose)}<input type="file" id="f"></label><p id="s"></p>
</main><script>
const f=document.getElementById('f'),s=document.getElementById('s');
f.onchange=async()=>{if(!f.files[0])return;s.textContent='…';
try{const r=await fetch(location.href,{method:'POST',body:f.files[0]});
s.textContent=r.ok?${_js(t.sent)}:${_js(t.failed)};}
catch(e){s.textContent=${_js(t.failed)};}f.value='';};
</script></body></html>''';
  }

  static String _js(String text) =>
      jsonEncode(text).replaceAll('<', r'\u003c');
}
