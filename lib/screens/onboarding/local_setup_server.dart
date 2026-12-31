import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:rensi_iptv/security/lan_guard.dart';
import 'package:rensi_iptv/services/cast/local_file_server.dart';

/// Lista que alguien ha escrito en su teléfono.
class SetupRequest {
  const SetupRequest({
    required this.isXtream,
    required this.name,
    required this.url,
    this.username = '',
    this.password = '',
  });

  final bool isXtream;
  final String name, url, username, password;

  /// Completa lo que la gente no escribe: `http://`, y el usuario y la clave de
  /// una dirección `get.php?username=…`, que en realidad es una cuenta Xtream.
  static SetupRequest fromForm(Map<String, String> form) {
    var url = (form['url'] ?? '').trim();
    if (url.isNotEmpty && !url.contains('://')) url = 'http://$url';
    var xtream = form['type'] != 'm3u';
    var user = (form['username'] ?? '').trim();
    var pass = (form['password'] ?? '').trim();
    final uri = Uri.tryParse(url);
    if (uri != null && xtream) {
      user = user.isEmpty ? uri.queryParameters['username'] ?? '' : user;
      pass = pass.isEmpty ? uri.queryParameters['password'] ?? '' : pass;
      if (uri.host.isNotEmpty) {
        url = Uri(
          scheme: uri.scheme,
          host: uri.host,
          port: uri.hasPort ? uri.port : null,
          // `/player_api.php` o `/get.php` sobran: la app pone el suyo.
          path: uri.path.replaceFirst(RegExp(r'/[^/]*\.php$|/+$'), ''),
        ).toString();
      }
    }
    if (xtream &&
        user.isEmpty &&
        pass.isEmpty &&
        uri != null &&
        RegExp(r'\.m3u8?$').hasMatch(uri.path)) {
      xtream = false;
    }
    final name = (form['name'] ?? '').trim();
    return SetupRequest(
      isXtream: xtream,
      name: name.isEmpty ? (uri?.host ?? '') : name,
      url: url,
      username: user,
      password: pass,
    );
  }

  /// Primer campo que falta o no vale (`url`, `username`, `password`), o null.
  String? get invalidField {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.host.isEmpty ||
        uri.host.contains('%') ||
        !(uri.isScheme('http') || uri.isScheme('https'))) {
      return 'url';
    }
    if (isXtream && username.isEmpty) return 'username';
    if (isXtream && password.isEmpty) return 'password';
    return null;
  }
}

/// Textos de la página que ve el teléfono, en el idioma de la TV.
class SetupPageTexts {
  const SetupPageTexts({
    required this.language,
    required this.rtl,
    required this.title,
    required this.intro,
    required this.code,
    required this.addList,
    required this.name,
    required this.url,
    required this.username,
    required this.password,
    required this.m3u,
    required this.send,
    required this.restore,
    required this.backupPassword,
    required this.chooseFile,
    required this.working,
    required this.done,
    required this.errors,
  });

  final String language;
  final bool rtl;
  final String title,
      intro,
      code,
      addList,
      name,
      url,
      username,
      password,
      m3u,
      send,
      restore,
      backupPassword,
      chooseFile,
      working,
      done;

  /// Clave de error → mensaje. `other` es la de los demás.
  final Map<String, String> errors;
}

/// Página web que sirve la TV mientras la pantalla «Configurar con el
/// teléfono» está abierta: un formulario para la lista y un hueco para subir
/// una copia. Todo queda en la red de casa.
///
/// Pide un código de cuatro cifras que solo se ve en la TV. Al quinto intento
/// fallido se cambia y, desde el tercero, cada fallo obliga a esperar el doble
/// (hasta 30 s): a ese ritmo, acertar uno de 10.000 lleva días.
class LocalSetupServer {
  LocalSetupServer._(
    this._server,
    this._host,
    this.texts,
    this.onPlaylist,
    this.onBackup,
    this.onVisit,
    this.onCodeChanged,
  ) : _code = _newCode();

  static const maxBackupBytes = 50 * 1024 * 1024;

  final HttpServer _server;
  final String _host;
  final SetupPageTexts texts;

  /// Guarda la lista. Null si todo fue bien, o la clave del error.
  final Future<String?> Function(SetupRequest) onPlaylist;
  final Future<String?> Function(Uint8List bytes, String password) onBackup;
  final void Function()? onVisit;
  final void Function(String code)? onCodeChanged;

  String _code;
  int _failures = 0, _streak = 0;
  final Stopwatch _sinceFailure = Stopwatch();
  bool _busy = false;

  String get code => _code;
  int get port => _server.port;

  /// La que se teclea; la del QR ([qrUri]) lleva además el código.
  Uri get uri => Uri(scheme: 'http', host: _host, port: port, path: '/');

  /// En el fragmento: el navegador no lo manda ni queda en ningún registro.
  Uri get qrUri => uri.replace(fragment: _code);

  static String _newCode() =>
      Random.secure().nextInt(10000).toString().padLeft(4, '0');

  static Future<LocalSetupServer> start({
    required SetupPageTexts texts,
    required Future<String?> Function(SetupRequest) onPlaylist,
    required Future<String?> Function(Uint8List bytes, String password)
    onBackup,
    void Function()? onVisit,
    void Function(String code)? onCodeChanged,
    InternetAddress? address,
  }) async {
    final host = address?.address ?? await LocalFileServer().lanIp();
    if (host == null) throw const SocketException('sin red local');
    // Puerto fijo si se puede: se teclea a mano cuando no hay cámara.
    HttpServer server;
    final bind = address ?? InternetAddress.anyIPv4;
    try {
      server = await HttpServer.bind(bind, address == null ? 8765 : 0);
    } on SocketException {
      server = await HttpServer.bind(bind, 0);
    }
    final s = LocalSetupServer._(
      server,
      host,
      texts,
      onPlaylist,
      onBackup,
      onVisit,
      onCodeChanged,
    );
    server.lanOnly.listen((r) => unawaited(s._handle(r)), onError: (Object _) {});
    return s;
  }

  Future<void> close() => _server.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    try {
      final path = request.uri.path;
      if (request.method == 'GET' && path == '/') {
        onVisit?.call();
        request.response.headers
          ..contentType = ContentType.html
          ..set(HttpHeaders.cacheControlHeader, 'no-store')
          ..set(
            'content-security-policy',
            "default-src 'none'; style-src 'unsafe-inline'; "
                "script-src 'unsafe-inline'; connect-src 'self'",
          )
          ..set('x-frame-options', 'DENY');
        request.response.write(_page(texts));
        await request.response.close();
        return;
      }
      if (request.method != 'POST' || (path != '/lista' && path != '/copia')) {
        return _json(request, HttpStatus.notFound, 'other');
      }
      if (_mustWait) {
        return _json(request, HttpStatus.tooManyRequests, 'busy');
      }
      if (!_codeMatches(request.headers.value('x-codigo'))) {
        return _json(request, HttpStatus.forbidden, 'code');
      }
      if (_busy) return _json(request, HttpStatus.conflict, 'busy');
      _busy = true;
      try {
        if (path == '/copia') {
          final body = await _read(request, maxBackupBytes);
          if (body == null) {
            return _json(request, HttpStatus.requestEntityTooLarge, 'file');
          }
          if (body.isEmpty) return _json(request, HttpStatus.ok, 'file');
          final password = Uri.decodeComponent(
            request.headers.value('x-clave') ?? '',
          );
          return _json(request, HttpStatus.ok, await onBackup(body, password));
        }
        final body = await _read(request, 64 * 1024);
        if (body == null) {
          return _json(request, HttpStatus.requestEntityTooLarge, 'other');
        }
        final form = SetupRequest.fromForm(
          Uri.splitQueryString(utf8.decode(body, allowMalformed: true)),
        );
        return _json(
          request,
          HttpStatus.ok,
          form.invalidField ?? await onPlaylist(form),
        );
      } finally {
        _busy = false;
      }
    } catch (_) {
      try {
        await _json(request, HttpStatus.internalServerError, 'other');
      } catch (_) {
        // El teléfono ya no está.
      }
    }
  }

  static const _longestWait = Duration(seconds: 30);

  /// Mientras dura la espera ni se mira el código, sea el bueno o no.
  bool get _mustWait {
    if (_streak < 3) return false;
    final seconds = 1 << (_streak - 3).clamp(0, 5);
    final wait = Duration(seconds: seconds);
    return _sinceFailure.elapsed < (wait > _longestWait ? _longestWait : wait);
  }

  bool _codeMatches(String? given) {
    if (given?.trim() == _code) {
      _failures = _streak = 0;
      return true;
    }
    _streak++;
    _sinceFailure
      ..reset()
      ..start();
    if (++_failures >= 5) {
      _failures = 0;
      _code = _newCode();
      onCodeChanged?.call(_code);
    }
    return false;
  }

  static Future<Uint8List?> _read(HttpRequest request, int limit) async {
    final body = BytesBuilder(copy: false);
    await for (final chunk in request) {
      body.add(chunk);
      if (body.length > limit) return null;
    }
    return body.takeBytes();
  }

  static Future<void> _json(HttpRequest request, int status, String? error) {
    request.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(jsonEncode({'ok': error == null, 'error': error}));
    return request.response.close();
  }

  static String _js(Object value) =>
      jsonEncode(value).replaceAll('<', r'\u003c');

  static String _page(SetupPageTexts t) {
    String e(String s) => const HtmlEscape().convert(s);
    return '''
<!doctype html><html lang="${e(t.language)}" dir="${t.rtl ? 'rtl' : 'ltr'}"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>Rensi IPTV</title><style>
*{box-sizing:border-box}body{margin:0;background:#0B0A09;color:#F4EFEA;font:17px/1.5 system-ui,sans-serif}
main{max-width:28rem;margin:auto;padding:1.5rem}h1{font-size:1.5rem;margin:.5rem 0}h2{font-size:1.1rem;margin:2rem 0 .5rem}
p{color:#C9BFB5;margin:.25rem 0 1rem}label{display:block;margin:.9rem 0 .3rem;font-weight:600}
input{width:100%;padding:.8rem;border-radius:10px;border:1px solid #4A413A;background:#1B1816;color:inherit;font:inherit}
input[type=checkbox]{width:auto;margin-inline-end:.6rem;transform:scale(1.3)}#c{font-size:1.6rem;letter-spacing:.5rem;text-align:center}
button{width:100%;margin-top:1.2rem;padding:.95rem;border:0;border-radius:10px;background:#B34F33;color:#fff;font:inherit;font-weight:700}
button:disabled{opacity:.5}#s{position:sticky;bottom:0;padding:1rem 0;min-height:3rem;font-weight:600;background:#0B0A09}.bad{color:#F2A38C}
</style></head><body><main><h1>${e(t.title)}</h1><p>${e(t.intro)}</p>
<label for="c">${e(t.code)}</label><input id="c" inputmode="numeric" maxlength="4" autocomplete="off" dir="ltr">
<h2>${e(t.addList)}</h2><form id="f">
<label for="n">${e(t.name)}</label><input id="n" name="name" maxlength="60">
<label for="u">${e(t.url)}</label><input id="u" name="url" inputmode="url" autocapitalize="none" autocorrect="off" spellcheck="false" placeholder="http://" dir="ltr" required>
<label><input type="checkbox" id="m">${e(t.m3u)}</label>
<div id="x"><label for="w">${e(t.username)}</label><input id="w" name="username" autocapitalize="none" autocorrect="off" spellcheck="false" autocomplete="off" dir="ltr">
<label for="p">${e(t.password)}</label><input id="p" name="password" autocapitalize="none" autocorrect="off" spellcheck="false" autocomplete="off" dir="ltr"></div>
<button>${e(t.send)}</button></form>
<h2>${e(t.restore)}</h2><form id="g"><label for="b">${e(t.chooseFile)}</label><input type="file" id="b" required>
<label for="k">${e(t.backupPassword)}</label><input id="k" type="password" autocomplete="off" dir="ltr">
<button>${e(t.restore)}</button></form><div id="s" role="status"></div></main><script>
const \$=i=>document.getElementById(i),E=${_js(t.errors)};
\$('c').value=/^#\\d{4}\$/.test(location.hash)?location.hash.slice(1):'';history.replaceState(0,'','/');
\$('m').onchange=()=>{\$('x').hidden=\$('m').checked};
async function go(path,body,head){const s=\$('s'),b=[...document.querySelectorAll('button')];
if(!/^\\d{4}\$/.test(\$('c').value)){s.className='bad';s.textContent=E.code;\$('c').focus();return}
b.forEach(x=>x.disabled=true);s.className='';s.textContent=${_js(t.working)};let e='other';
try{const r=await fetch(path,{method:'POST',body,headers:Object.assign({'x-codigo':\$('c').value},head)});e=(await r.json()).error}catch(_){}
if(e){s.className='bad';s.textContent=E[e]||E.other;b.forEach(x=>x.disabled=false);if(e=='code')\$('c').value=''}
else{s.textContent=${_js(t.done)}}}
\$('f').onsubmit=v=>{v.preventDefault();const d=new URLSearchParams(new FormData(\$('f')));d.set('type',\$('m').checked?'m3u':'xtream');go('/lista',d.toString())};
\$('g').onsubmit=v=>{v.preventDefault();go('/copia',\$('b').files[0],{'x-clave':encodeURIComponent(\$('k').value)})};
</script></body></html>''';
  }
}
