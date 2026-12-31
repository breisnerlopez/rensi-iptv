import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:rensi_iptv/security/lan_guard.dart';

/// Textos de la página del teléfono, ya en el idioma de la app.
class TraktRelayTexts {
  const TraktRelayTexts({
    required this.approve,
    required this.open,
    required this.enter,
    required this.send,
    required this.done,
    required this.rejected,
  });
  final String approve, open, enter, send, done, rejected;
}

/// Página local que releva el código de Trakt del teléfono a la TV.
///
/// Solo vive mientras la pantalla de conexión con PKCE está abierta, en un
/// puerto libre y bajo una ruta aleatoria. Lo único que recibe es el código de
/// un uso que muestra Trakt, inútil sin el verificador que guarda la TV.
class TraktRelay {
  TraktRelay._(this._server, this.url);

  final HttpServer _server;

  /// Dirección para el QR.
  final String url;

  static const _maxBody = 2048;

  /// Null si el aparato no está en una red local.
  static Future<TraktRelay?> start({
    required String authorizeUrl,
    required TraktRelayTexts texts,
    required Future<bool> Function(String code) onCode,
    InternetAddress? address,
  }) async {
    try {
      final host = address ?? await _lanAddress();
      if (host == null) return null;
      final server = await HttpServer.bind(host, 0);
      final rng = Random.secure();
      final token = List.generate(
        12,
        (_) => 'abcdefghjkmnpqrstuvwxyz23456789'[rng.nextInt(31)],
      ).join();
      final relay = TraktRelay._(
        server,
        'http://${host.address}:${server.port}/$token',
      );
      server.lanOnly.listen(
        (req) => _serve(req, '/$token', authorizeUrl, texts, onCode),
        onError: (_) {},
      );
      return relay;
    } catch (_) {
      return null;
    }
  }

  static Future<InternetAddress?> _lanAddress() async {
    final all = await NetworkInterface.list(type: InternetAddressType.IPv4);
    final candidates = [for (final i in all) ...i.addresses];
    bool private(InternetAddress a) {
      final b = a.rawAddress;
      return b[0] == 10 ||
          (b[0] == 192 && b[1] == 168) ||
          (b[0] == 172 && b[1] >= 16 && b[1] < 32);
    }

    for (final a in candidates) {
      if (!a.isLoopback && private(a)) return a;
    }
    return null;
  }

  static Future<void> _serve(
    HttpRequest req,
    String path,
    String authorizeUrl,
    TraktRelayTexts t,
    Future<bool> Function(String) onCode,
  ) async {
    final res = req.response;
    try {
      if (req.uri.path != path) {
        res.statusCode = HttpStatus.notFound;
        return;
      }
      bool? ok;
      if (req.method == 'POST') {
        final bytes = <int>[];
        await for (final chunk in req) {
          bytes.addAll(chunk);
          if (bytes.length > _maxBody) {
            res.statusCode = HttpStatus.requestEntityTooLarge;
            return;
          }
        }
        final form = Uri.splitQueryString(utf8.decode(bytes));
        final code = (form['code'] ?? '').trim();
        ok = code.isNotEmpty && await onCode(code);
      }
      res.headers
        ..contentType = ContentType.html
        ..set('Cache-Control', 'no-store')
        ..set('Referrer-Policy', 'no-referrer');
      res.write(_page(authorizeUrl, t, ok));
    } catch (_) {
      // El teléfono se fue a mitad de la petición.
    } finally {
      try {
        await res.close();
      } catch (_) {}
    }
  }

  static String _page(String authorizeUrl, TraktRelayTexts t, bool? ok) {
    const esc = HtmlEscape();
    final body = ok == true
        ? '<h1>${esc.convert(t.done)}</h1>'
        : '${ok == false ? '<p class="e">${esc.convert(t.rejected)}</p>' : ''}'
            '<h1>1. ${esc.convert(t.approve)}</h1>'
            '<a class="b" target="_blank" rel="noopener" '
            'href="${esc.convert(authorizeUrl)}">${esc.convert(t.open)}</a>'
            '<h1>2. ${esc.convert(t.enter)}</h1>'
            '<form method="post"><input name="code" autocomplete="off" '
            'autocapitalize="off" autocorrect="off" required>'
            '<button class="b">${esc.convert(t.send)}</button></form>';
    return '<!doctype html><html><head><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width,initial-scale=1">'
        '<title>Rensi IPTV</title><style>'
        'body{background:#0c0a09;color:#f3f1ee;font:17px/1.5 sans-serif;'
        'margin:0 auto;padding:32px 20px;max-width:420px}'
        'h1{font-size:20px;margin:28px 0 12px}'
        '.b{display:block;width:100%;box-sizing:border-box;text-align:center;'
        'background:#b04c2e;color:#fff5f0;border:0;border-radius:10px;'
        'padding:14px;font:600 17px sans-serif;text-decoration:none}'
        'input{width:100%;box-sizing:border-box;font-size:20px;padding:12px;'
        'margin-bottom:12px;border-radius:10px;border:1px solid #6b6056;'
        'background:#221d18;color:#f3f1ee}.e{color:#ff8f8a}'
        '</style></head><body>$body</body></html>';
  }

  Future<void> stop() => _server.close(force: true);
}
