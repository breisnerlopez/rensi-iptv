import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/services/local_hub/lan_listener.dart';
import 'package:rensi_iptv/services/drive/drive_auth.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';

/// Textos de las páginas que abre el navegador, ya en el idioma de la app.
class DriveConsentTexts {
  const DriveConsentTexts({
    required this.title,
    required this.intro,
    required this.codeLabel,
    required this.stepOne,
    required this.openGoogle,
    required this.pickNote,
    required this.openGoogleAll,
    required this.allNote,
    this.needAll = '',
    required this.warning,
    required this.stepTwo,
    required this.pasteHint,
    required this.send,
    required this.success,
    required this.wrongCode,
    required this.wrongAddress,
    required this.failed,
    this.rtl = false,
  });

  final String title;
  final String intro;
  final String codeLabel;
  final String stepOne;
  /// Elegir en Google qué ve Rensi.
  final String openGoogle;
  final String pickNote;

  /// Lectura de todo el Drive.
  final String openGoogleAll;
  final String allNote;

  /// Por qué hace falta leerlo todo para ver carpetas enteras.
  final String needAll;
  final String warning;
  final String stepTwo;
  final String pasteHint;
  final String send;
  final String success;
  final String wrongCode;
  final String wrongAddress;
  final String failed;
  final bool rtl;
}

/// Camino A (TV): permiso de lectura desde el navegador de cualquier teléfono,
/// sin instalar nada.
///
/// Google solo admite redirecciones de bucle local con este cliente, así que
/// tras aceptar el teléfono acaba en `http://127.0.0.1/…`, que no carga; esa
/// dirección lleva el código y el usuario la pega en esta página. El servidor
/// vive lo que la pantalla y pide el código de 4 cifras que enseña la TV (el QR
/// ya lo lleva).
class DriveConsentServer {
  DriveConsentServer({
    required this.auth,
    required this.texts,
    InternetAddress? bindAddress,
    this.host,
    this.onLink,
    this.fullOnly = false,
    this.lockTime = const Duration(seconds: 30),
  }) : _bind = bindAddress;

  final DriveAuth auth;
  final DriveConsentTexts texts;
  final InternetAddress? _bind;

  /// Dirección que se enseña; null → la IP de la red local.
  final String? host;

  /// Con esto la página no pide permiso a Google: solo un enlace de carpeta,
  /// que se entrega aquí. Lanza [DriveException] si no vale.
  final Future<void> Function(String link)? onLink;

  /// La página ofrece solo la lectura de todo el Drive: un paso, para quien
  /// ya eligió y necesita ver carpetas enteras.
  final bool fullOnly;

  static const _redirect = 'http://127.0.0.1:8976/';
  static const _maxWrongCodes = 10;
  static const _maxBody = 16384;

  /// Pausa tras demasiados códigos erróneos.
  final Duration lockTime;

  final _result = Completer<DriveTokens?>();

  /// El código que enseña la pantalla. Cambia si alguien falla demasiadas
  /// veces: así nadie de la red puede dejar la página bloqueada.
  final ValueNotifier<String> pinChanges = ValueNotifier(_newPin());
  String get pin => pinChanges.value;
  static String _newPin() => '${1000 + Random.secure().nextInt(9000)}';
  DateTime? _lockedUntil;
  LanListener? _server;
  late var _requests = _newRequests();

  /// Elegir y leerlo todo. Lo pegado dice con su estado a cuál responde.
  List<DriveConsentRequest> _newRequests() => [
        auth.startConsent(_redirect, pick: true),
        auth.startConsent(_redirect),
      ];
  int _wrongCodes = 0;
  String _address = '';
  bool _busy = false;

  /// Se completa al recibir el permiso (o el enlace, con null).
  Future<DriveTokens?> get result => _result.future;

  /// Para teclear a mano: `http://192.168.1.20:41235/drive`.
  String get address => _address;

  /// Para el QR: la misma dirección con el código puesto.
  String get qrData => '$_address?k=$pin';

  Future<void> start() async {
    // Solo en las direcciones privadas del aparato (LanListener).
    final bind = _bind;
    final server =
        await LanListener.open(addresses: bind == null ? null : [bind]);
    final ip = host ?? server?.bases().first.host;
    if (server == null || ip == null) {
      await server?.close();
      throw const DriveException(DriveError.offline, 'lan');
    }
    _server = server;
    _address = 'http://$ip:${server.port}/drive';
    server.requests.listen((r) => unawaited(_handle(r)), onError: (_) {});
  }

  Future<void> stop() async {
    final s = _server;
    _server = null;
    await s?.close();
    if (!_result.isCompleted) {
      // Nadie tiene por qué estar esperando ya.
      _result.future.ignore();
      _result.completeError(const DriveException(DriveError.cancelled));
    }
  }

  /// La dirección de este aparato en la red de casa, o null. Con wifi y datos
  /// a la vez hay varias: la de los datos no sirve a nadie más.
  static Future<String?> lanIp() async {
    try {
      final all = await NetworkInterface.list(type: InternetAddressType.IPv4);
      return pickLanIp([
        for (final i in all)
          for (final a in i.addresses)
            if (!a.isLoopback) (i.name, a.address),
      ]);
    } catch (_) {
      return null;
    }
  }

  @visibleForTesting
  static String? pickLanIp(List<(String, String)> addresses) {
    int rank((String, String) a) {
      final (name, ip) = a;
      if (RegExp(r'^(wl|eth|en|ap|swlan)').hasMatch(name)) return 0;
      if (RegExp(r'^(rmnet|ccmni|pdp|tun|ppp|tailscale|docker|veth|br-)')
          .hasMatch(name)) {
        return 2;
      }
      return RegExp(r'^(10|192\.168|172\.(1[6-9]|2\d|3[01]))\.').hasMatch(ip)
          ? 1
          : 2;
    }

    final usable = addresses.where((a) => rank(a) < 2).toList()
      ..sort((a, b) => rank(a) - rank(b));
    return usable.firstOrNull?.$2;
  }

  Future<void> _handle(HttpRequest r) async {
    try {
      if (r.uri.path != '/drive') {
        return await _reply(r, HttpStatus.notFound, '');
      }
      if (r.method == 'GET') {
        final k = r.uri.queryParameters['k'];
        if (k == null) return await _reply(r, HttpStatus.ok, _pinPage());
        if (!_checkPin(k)) {
          return await _reply(
              r, HttpStatus.forbidden, _pinPage(texts.wrongCode));
        }
        return await _reply(r, HttpStatus.ok, _formPage());
      }
      if (r.method != 'POST') {
        return await _reply(r, HttpStatus.methodNotAllowed, '');
      }
      final body = await _readBody(r);
      if (body == null) {
        return await _reply(r, HttpStatus.requestEntityTooLarge, '');
      }
      final form = Uri.splitQueryString(body);
      if (!_checkPin(form['k'] ?? '')) {
        return await _reply(r, HttpStatus.forbidden, _pinPage(texts.wrongCode));
      }
      if (_busy || _result.isCompleted) {
        return await _reply(r, HttpStatus.ok, _donePage());
      }
      _busy = true;
      try {
        final text = form['url'] ?? '', link = onLink;
        final DriveTokens? tokens;
        if (link != null) {
          await link(text);
          tokens = null;
        } else {
          final request = _requests.firstWhere(
            (r) => text.contains(r.state),
            orElse: () => _requests.first,
          );
          tokens = await auth.finishConsent(request, request.readCode(text));
        }
        await _reply(r, HttpStatus.ok, _donePage());
        if (!_result.isCompleted) _result.complete(tokens);
      } on DriveException catch (e) {
        final notAnAddress = e.error == DriveError.invalidResponse;
        // Un código de Google solo vale una vez: tras un fallo del canje hay
        // que empezar con otra petición.
        if (!notAnAddress && onLink == null) _requests = _newRequests();
        await _reply(r, HttpStatus.badRequest,
            _formPage(notAnAddress ? texts.wrongAddress : texts.failed));
      } finally {
        _busy = false;
      }
    } catch (_) {
      // El navegador cerró la conexión.
    }
  }

  /// Null si pasa del tope, contado al leer: por trozos no se anuncia tamaño.
  static Future<String?> _readBody(HttpRequest r) async {
    if (r.contentLength > _maxBody) return null;
    final bytes = <int>[];
    await for (final chunk in r) {
      if (bytes.length + chunk.length > _maxBody) return null;
      bytes.addAll(chunk);
    }
    return utf8.decode(bytes);
  }

  bool _checkPin(String value) {
    final until = _lockedUntil;
    if (until != null && DateTime.now().isBefore(until)) return false;
    if (value.trim() == pin) return true;
    if (++_wrongCodes >= _maxWrongCodes) {
      _wrongCodes = 0;
      _lockedUntil = DateTime.now().add(lockTime);
      pinChanges.value = _newPin();
    }
    return false;
  }

  Future<void> _reply(HttpRequest r, int status, String html) async {
    r.response
      ..statusCode = status
      ..headers.contentType = ContentType.html
      ..headers.set('cache-control', 'no-store')
      ..headers.set('referrer-policy', 'no-referrer')
      ..write(html);
    await r.response.close();
  }

  static String _e(String s) => const HtmlEscape().convert(s);

  String _pinPage([String error = '']) => _page('''
<p>${_e(texts.intro)}</p>${_errorHtml(error)}
<form method="get" action="/drive"><label>${_e(texts.codeLabel)}
<input name="k" inputmode="numeric" maxlength="4" autocomplete="off" autofocus></label>
<button>OK</button></form>''');

  String _formPage([String error = '']) => _page('''
<p>${_e(texts.intro)}</p>${_errorHtml(error)}
${onLink == null ? _consentSteps() : '<p>${_e(texts.stepTwo)}</p>'}
<form method="post" action="/drive"><input type="hidden" name="k" value="$pin">
<textarea name="url" rows="4" autocapitalize="off" autocomplete="off" spellcheck="false" placeholder="${_e(texts.pasteHint)}"></textarea>
<button>${_e(texts.send)}</button></form>''');

  String _consentSteps() => '''
<h2>1</h2><p>${_e(texts.stepOne)}</p>
${fullOnly ? '<p>${_e(texts.needAll)}</p>' : '''
<a class="b" target="_blank" rel="noopener" href="${_e('${_requests[0].url}')}">${_e(texts.openGoogle)}</a>
<p class="s">${_e(texts.pickNote)}</p>'''}
<a class="b${fullOnly ? '' : ' o'}" target="_blank" rel="noopener" href="${_e('${_requests[1].url}')}">${_e(texts.openGoogleAll)}</a>
<p class="s">${_e(texts.allNote)}</p>
<p class="s">${_e(texts.warning)}</p>
<h2>2</h2><p>${_e(texts.stepTwo)}</p>''';

  String _donePage() => _page('<p class="ok">${_e(texts.success)}</p>');

  static String _errorHtml(String e) =>
      e.isEmpty ? '' : '<p class="err">${_e(e)}</p>';

  String _page(String body) => consentPage(texts, body);
}

/// Plantilla común de las páginas locales.
String consentPage(DriveConsentTexts t, String body) => '''
<!DOCTYPE html><html dir="${t.rtl ? 'rtl' : 'ltr'}"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>${const HtmlEscape().convert(t.title)}</title><style>
body{background:#0C0A09;color:#F3F1EE;font:17px/1.5 system-ui,sans-serif;margin:0 auto;padding:24px;max-width:560px}
h1{font-size:24px}h2{color:#DA8A56;margin:28px 0 0;font-size:20px}
.b,button{display:block;width:100%;box-sizing:border-box;text-align:center;background:#B04C2E;color:#FFF5F0;border:0;border-radius:10px;padding:14px;font:600 17px system-ui,sans-serif;text-decoration:none;margin:12px 0}
input,textarea{width:100%;box-sizing:border-box;background:#221D18;color:#F3F1EE;border:1px solid #4A4038;border-radius:10px;padding:12px;font-size:17px;margin-top:8px}
.o{background:#221D18;color:#F3F1EE;border:1px solid #4A4038}
.s{color:#B9B2A8;font-size:15px}.err{color:#FF8F8A}.ok{font-size:20px;color:#7FB77E}
</style></head><body><h1>${const HtmlEscape().convert(t.title)}</h1>$body</body></html>''';

/// Camino A′ (teléfono): el mismo permiso con escucha en bucle local. El
/// navegador del propio teléfono vuelve solo; no hay nada que pegar.
class DriveLoopbackConsent {
  DriveLoopbackConsent({
    required this.auth,
    required this.texts,
    required this.openBrowser,
    this.pick = false,
  });

  final bool pick;

  final DriveAuth auth;
  final DriveConsentTexts texts;
  final Future<bool> Function(Uri url) openBrowser;

  Future<DriveTokens> run({DriveCancelToken? cancel}) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final done = Completer<DriveTokens>();
    done.future.ignore();
    final request = auth.startConsent('http://127.0.0.1:${server.port}/', pick: pick);
    var busy = false;
    server.listen((r) async {
      final p = r.uri.queryParameters;
      // El navegador también pide /favicon.ico.
      if (r.uri.path != '/' || p['state'] != request.state || busy) {
        r.response.statusCode = HttpStatus.notFound;
        await r.response.close();
        return;
      }
      busy = true;
      DriveTokens? tokens;
      Object? error;
      try {
        tokens = await auth.finishConsent(request, request.fromParams(p));
      } catch (e) {
        error = e;
      }
      try {
        final message = tokens != null ? texts.success : texts.failed;
        r.response
          ..headers.contentType = ContentType.html
          ..write(consentPage(
              texts, '<p>${const HtmlEscape().convert(message)}</p>'));
        await r.response.close();
      } catch (_) {}
      if (done.isCompleted) return;
      if (tokens != null) {
        done.complete(tokens);
      } else {
        done.completeError(error!);
      }
    }, onError: (_) {});
    try {
      if (!await openBrowser(request.url)) {
        throw const DriveException(DriveError.invalidResponse, 'browser');
      }
      return await Future.any([
        done.future,
        if (cancel != null)
          cancel.whenCancelled.then<DriveTokens>(
            (_) => throw const DriveException(DriveError.cancelled),
          ),
      ]).timeout(
        const Duration(minutes: 10),
        onTimeout: () => throw const DriveException(DriveError.codeExpired),
      );
    } finally {
      await server.close(force: true);
    }
  }
}
