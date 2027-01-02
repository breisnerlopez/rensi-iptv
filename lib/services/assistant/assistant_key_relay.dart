import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:rensi_iptv/services/assistant/assistant_presets.dart';
import 'package:rensi_iptv/services/local_hub/lan_listener.dart';

/// Qué pasó con la clave que llegó del teléfono.
enum KeyCheck {
  /// Vale y se ha guardado.
  saved,

  /// El servicio no la reconoce. No se guarda.
  invalid,

  /// Es buena, pero la cuenta no tiene saldo. Se guarda: al recargar, funciona.
  noBalance,

  /// No se pudo comprobar (sin internet, servicio caído). No se guarda.
  unreachable,

  /// La clave vale, pero el servicio no ofrece ningún modelo que la app sepa
  /// usar. Se guarda: el modelo se elige en Ajustes.
  noModel,

  /// El servicio contestó otra cosa. No se guarda.
  failed,
}

/// Textos de la página del teléfono, ya en el idioma de la TV.
class KeyRelayTexts {
  const KeyRelayTexts({
    required this.language,
    required this.rtl,
    required this.title,
    required this.steps,
    required this.field,
    required this.send,
    required this.saved,
    required this.invalid,
    required this.noBalance,
    required this.unreachable,
    required this.failed,
    required this.expired,
    required this.privacy,
    this.noModel = '',
  });

  final String language;
  final bool rtl;
  final String title;

  /// Qué hacer, paso a paso.
  final List<String> steps;
  final String field, send;

  /// Con `{end}` donde van las últimas letras de la clave.
  final String saved;
  final String invalid, noBalance, unreachable, failed, expired, privacy;

  /// La clave vale pero no hay modelo; vacío, se dice [failed].
  final String noModel;
}

/// Página local por la que el teléfono pasa la clave del asistente a la TV.
///
/// Vive mientras la pantalla del código QR está abierta, en un puerto libre y
/// bajo una ruta al azar que solo sale en el QR. La clave va del teléfono a la
/// TV por la red de casa y de ahí, cifrada, al servicio para comprobarla; no se
/// escribe en ningún registro. La página caduca sola, vale para una clave y se
/// cierra tras varios intentos fallidos.
class AssistantKeyRelay {
  AssistantKeyRelay._(
    this._listener,
    this._path,
    this.url,
    this.texts,
    this.onKey,
    this.expiresAt,
    this._now,
  );

  /// Crear la clave en la web del servicio lleva unos minutos.
  static const lifetime = Duration(minutes: 15);
  static const maxFailures = 8;
  static const _maxBody = 4096;

  /// El puerto lo abre la base (`LanListener`): solo en las direcciones
  /// privadas del aparato, nunca en «todas», y solo atiende a la red local.
  final LanListener _listener;
  final String _path;

  /// Dirección para el QR.
  final String url;
  final KeyRelayTexts texts;

  /// Comprueba la clave y, si procede, la guarda.
  final Future<KeyCheck> Function(String key) onKey;
  final DateTime expiresAt;
  final DateTime Function() _now;

  int _failures = 0;
  bool _used = false, _busy = false, _stopped = false;

  bool get isExpired => _used || _failures >= maxFailures || !_now().isBefore(expiresAt);

  /// Las que están abiertas ahora, para cerrarlas al apagar el asistente.
  static final Set<AssistantKeyRelay> _live = {};

  /// Cierra todas las páginas abiertas (al apagar el asistente en Ajustes).
  static Future<void> stopAll() async {
    for (final relay in _live.toList()) {
      await relay.stop();
    }
  }

  /// Null si el aparato no está en una red local, o si el asistente está
  /// apagado en Ajustes: apagado, este puerto no se abre nunca.
  static Future<AssistantKeyRelay?> start({
    required KeyRelayTexts texts,
    required Future<KeyCheck> Function(String key) onKey,
    InternetAddress? address,
    DateTime Function() now = DateTime.now,
  }) async {
    if (!AssistantSettings.instance.on.value) return null;
    try {
      final listener = await LanListener.open(
          addresses: address == null ? null : [address]);
      if (listener == null) return null;
      // Se apagó mientras se abría.
      if (!AssistantSettings.instance.on.value) {
        await listener.close();
        return null;
      }
      final rng = Random.secure();
      final token = List.generate(
        16,
        (_) => 'abcdefghjkmnpqrstuvwxyz23456789'[rng.nextInt(31)],
      ).join();
      final relay = AssistantKeyRelay._(
        listener,
        '/$token',
        // La dirección preferida (cable o Wi-Fi) es la del código QR.
        '${listener.bases().first}/$token',
        texts,
        onKey,
        now().add(lifetime),
        now,
      );
      _live.add(relay);
      void serve(HttpRequest r) => unawaited(relay._serve(r));
      listener.requests.listen(serve, onError: (Object _) {});
      return relay;
    } catch (_) {
      return null;
    }
  }

  /// La respuesta a una clave que se está comprobando: cerrar espera a que
  /// el teléfono la reciba.
  Completer<void>? _answering;

  /// Cierra el puerto. Desde ya no atiende nada nuevo; si un teléfono está
  /// esperando el resultado de su clave, se le contesta antes de cerrar.
  Future<void> stop() async {
    if (_stopped) return;
    _stopped = true;
    _live.remove(this);
    try {
      await _answering?.future.timeout(const Duration(seconds: 20));
    } catch (_) {
      // No acabó a tiempo: se cierra igual.
    }
    await _listener.close();
  }

  /// Cómo acabó, para quien recargue la página.
  String? _result;
  bool _resultOk = false;

  Future<void> _serve(HttpRequest req) async {
    final res = req.response;
    Completer<void>? answering;
    try {
      if (req.uri.path != _path || _stopped) {
        res.statusCode = HttpStatus.notFound;
        return;
      }
      res.headers
        ..contentType = ContentType.html
        ..set('Cache-Control', 'no-store')
        ..set('Referrer-Policy', 'no-referrer')
        ..set('X-Content-Type-Options', 'nosniff')
        ..set('Content-Security-Policy',
            "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'");
      final kept = _result;
      if (kept != null) {
        // Ya se guardó: quien recarga ve cómo acabó, además de que la
        // página está cerrada.
        res.statusCode = HttpStatus.gone;
        res.write(_page(
            done: _resultOk ? kept : null,
            alert: _resultOk ? texts.expired : '$kept ${texts.expired}',
            form: false));
        return;
      }
      if (isExpired) {
        res.statusCode = HttpStatus.gone;
        res.write(_page(alert: texts.expired, form: false));
        return;
      }
      if (req.method != 'POST') {
        res.write(_page());
        return;
      }
      final bytes = <int>[];
      await for (final chunk in req) {
        bytes.addAll(chunk);
        if (bytes.length > _maxBody) {
          res.statusCode = HttpStatus.requestEntityTooLarge;
          return;
        }
      }
      String key;
      try {
        final form =
            Uri.splitQueryString(utf8.decode(bytes, allowMalformed: true));
        // Al pegar se cuelan espacios y saltos de línea.
        key = (form['key'] ?? '').replaceAll(RegExp(r'\s+'), '');
      } catch (_) {
        key = ''; // un «%» suelto u otro formulario roto
      }
      if (key.length < 8 || key.length > 400) {
        res.write(_page(alert: texts.invalid));
        return;
      }
      if (_busy) {
        // Otro teléfono está a medias: su clave no es «inválida».
        res.write(_page(alert: texts.failed));
        return;
      }
      _busy = true;
      answering = _answering = Completer<void>();
      KeyCheck check;
      try {
        check = await onKey(key);
      } catch (_) {
        check = KeyCheck.failed;
      } finally {
        _busy = false;
      }
      switch (check) {
        case KeyCheck.saved:
          _used = true;
          _resultOk = true;
          _result = texts.saved.replaceAll('{end}', _ending(key));
          res.write(_page(done: _result, form: false));
        case KeyCheck.noBalance:
          _used = true;
          _resultOk = false;
          _result = texts.noBalance;
          res.write(_page(alert: texts.noBalance, form: false));
        case KeyCheck.noModel:
          _used = true;
          _resultOk = false;
          _result = texts.noModel.isEmpty ? texts.failed : texts.noModel;
          res.write(_page(alert: _result, form: false));
        case KeyCheck.invalid:
          _failures++;
          res.write(_page(alert: isExpired ? texts.expired : texts.invalid,
              form: !isExpired));
        case KeyCheck.unreachable:
          res.write(_page(alert: texts.unreachable));
        case KeyCheck.failed:
          _failures++;
          res.write(_page(alert: isExpired ? texts.expired : texts.failed,
              form: !isExpired));
      }
    } catch (_) {
      // El teléfono se fue a mitad de la petición.
    } finally {
      try {
        await res.close();
      } catch (_) {}
      if (answering != null) {
        answering.complete();
        if (identical(_answering, answering)) _answering = null;
      }
    }
  }

  /// Las cuatro últimas letras: bastan para reconocerla sin enseñarla.
  static String _ending(String key) =>
      key.length <= 8 ? '' : key.substring(key.length - 4);

  String _page({String? alert, String? done, bool form = true}) {
    const esc = HtmlEscape();
    final t = texts;
    final body = StringBuffer('<h1>${esc.convert(t.title)}</h1>');
    if (done != null) {
      body.write('<p class="ok" role="status">${esc.convert(done)}</p>');
    }
    if (alert != null) {
      body.write('<p class="e" role="alert">${esc.convert(alert)}</p>');
    }
    if (form) {
      body
        ..write('<ol>')
        ..writeAll([for (final s in t.steps) '<li>${esc.convert(s)}</li>'])
        ..write('</ol><form method="post">'
            '<label for="k">${esc.convert(t.field)}</label>'
            '<input id="k" name="key" type="password" required minlength="8" '
            'maxlength="400" autocomplete="off" autocapitalize="off" '
            'autocorrect="off" spellcheck="false" autofocus>'
            '<button>${esc.convert(t.send)}</button></form>'
            '<p class="s">${esc.convert(t.privacy)}</p>');
    }
    return '<!doctype html><html lang="${esc.convert(t.language)}" '
        'dir="${t.rtl ? 'rtl' : 'ltr'}"><head><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width,initial-scale=1">'
        '<title>Rensi IPTV</title><style>'
        'body{background:#0c0a09;color:#f3f1ee;font:17px/1.5 sans-serif;'
        'margin:0 auto;padding:32px 20px;max-width:420px}'
        'h1{font-size:22px;margin:0 0 16px}ol{padding-inline-start:22px}'
        'li{margin:6px 0}label{display:block;margin:20px 0 8px;font-weight:600}'
        'input{width:100%;box-sizing:border-box;font-size:18px;padding:14px;'
        'border-radius:10px;border:2px solid #6b6056;background:#221d18;'
        'color:#f3f1ee}input:focus{outline:3px solid #e0a070;border-color:#e0a070}'
        'button{display:block;width:100%;margin-top:14px;background:#b04c2e;'
        'color:#fff5f0;border:0;border-radius:10px;padding:16px;'
        'font:600 18px sans-serif}button:focus{outline:3px solid #e0a070}'
        '.e{background:#3a1513;color:#ffd2cf;border-radius:10px;padding:12px}'
        '.ok{background:#14301c;color:#c9f2d4;border-radius:10px;padding:12px}'
        '.s{color:#b8aea4;font-size:14px;margin-top:20px}'
        '</style></head><body>$body</body></html>';
  }
}
