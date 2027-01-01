import 'dart:convert';

import 'package:rensi_iptv/screens/groups/group_join_page.dart';

/// Lo que [GroupJoinPage] sirve al teléfono, sin saber quién lo sirve: el
/// HTML del formulario, cómo se leen sus campos y qué se contesta. El
/// adaptador sobre el servicio de control (ver `group_join_page.dart`) solo
/// une esto con `LocalHub.publishOnce`.
///
/// La puerta no deja ejecutar scripts ni cargar nada (`default-src 'none';
/// style-src 'unsafe-inline'`): es un formulario HTML corriente, con el
/// estilo dentro. Todo lo que no es de esta clase (textos, apodo) entra
/// escapado.
abstract final class GroupJoinForm {
  /// Campos que se aceptan y su tope de caracteres. `code` admite el mensaje
  /// entero de la invitación pegado. Un campo que pasa de su tope no llega.
  static const fields = {'code': 400, 'nick': 40, 'share': 2};

  /// Cuerpo máximo del envío: 400 caracteres pueden ser 12 bytes cada uno ya
  /// codificados.
  static const maxBytes = 8192;

  /// Envíos con el código mal antes de retirar la página.
  static const maxTries = 5;

  /// Lo que mandó el teléfono.
  static GroupJoinRequest request(Map<String, String> sent) => GroupJoinRequest(
        code: sent['code'] ?? '',
        nick: (sent['nick'] ?? '').trim(),
        // Una casilla HTML llega «1» marcada y no llega desmarcada.
        share: sent['share'] == '1',
      );

  /// Qué se contesta: con [retry] la página sigue viva y se vuelve a enseñar
  /// el formulario con el aviso (gasta un intento); sin él, se retira.
  static ({bool retry, String code, String html}) answer(
          GroupJoinPageTexts texts, GroupJoinReply reply) =>
      switch (reply) {
        GroupJoinReply.badCode || GroupJoinReply.codeExpired => (
            retry: true,
            code: reply.name,
            html: page(texts, reply),
          ),
        // Un uso: al unirse, o si el fallo no se arregla desde el teléfono.
        GroupJoinReply.joined || GroupJoinReply.failed => (
            retry: false,
            code: reply.name,
            html: done(texts, reply),
          ),
      };

  /// El formulario; con [problem], el aviso arriba.
  static String page(GroupJoinPageTexts texts, [GroupJoinReply? problem]) {
    final notice = problem == null ? null : texts.replies[problem];
    return _document(texts, [
      if (notice != null) '<p class="e" role="alert">${_e(notice)}</p>',
      '<p class="i">${_e(texts.intro)}</p>',
      '<form method="post" accept-charset="utf-8" autocomplete="off">',
      '<label for="code">${_e(texts.codeLabel)}</label>',
      '<textarea id="code" name="code" rows="3" maxlength="${fields['code']}" '
          'required autofocus autocapitalize="characters" autocorrect="off" '
          'spellcheck="false" dir="ltr"></textarea>',
      '<label for="nick">${_e(texts.nickLabel)}</label>',
      '<input id="nick" name="nick" type="text" maxlength="20" '
          'value="${_e(texts.nick)}" dir="auto">',
      '<label class="c"><input name="share" type="checkbox" value="1"'
          '${texts.share ? ' checked' : ''}> ${_e(texts.shareLabel)}</label>',
      '<p class="n">${_e(texts.privacy)}</p>',
      '<button type="submit">${_e(texts.send)}</button>',
      '</form>',
    ]);
  }

  /// La página final: unida, o un fallo que se explica en la TV.
  static String done(GroupJoinPageTexts texts, GroupJoinReply reply) =>
      _document(texts, [
        '<p class="${reply == GroupJoinReply.joined ? 'ok' : 'e'}" '
            'role="status">${_e(texts.replies[reply] ?? '')}</p>',
      ]);

  static String _e(String text) => const HtmlEscape().convert(text);

  static String _document(GroupJoinPageTexts texts, List<String> body) => [
        '<!doctype html>',
        '<html lang="${_e(texts.language)}" dir="${texts.rtl ? 'rtl' : 'ltr'}">',
        '<head><meta charset="utf-8">',
        '<meta name="viewport" content="width=device-width,initial-scale=1">',
        '<meta name="robots" content="noindex">',
        '<meta name="referrer" content="no-referrer">',
        '<meta name="color-scheme" content="dark">',
        '<title>${_e(texts.title)}</title>',
        '<style>$_style</style></head>',
        '<body><main><p class="m">Rensi IPTV</p>',
        '<h1>${_e(texts.title)}</h1>',
        ...body,
        '</main></body></html>',
      ].join('\n');

  static const _style =
      'body{margin:0;background:#0B0A09;color:#F3ECE2;font:17px/1.5 system-ui,sans-serif}'
      'main{max-width:520px;margin:0 auto;padding:24px 20px 40px}'
      '.m{margin:0;color:#E8A58C;font-weight:700}'
      'h1{font-size:26px;line-height:1.2;margin:6px 0 14px}'
      'label{display:block;margin:16px 0 6px;font-weight:600}'
      'textarea,input[type=text]{display:block;width:100%;box-sizing:border-box;'
      'padding:12px;border-radius:12px;border:1px solid #5A5048;background:#15120F;'
      'color:#F3ECE2;font:inherit}'
      'textarea{font-size:20px;letter-spacing:.04em}'
      '.c{display:flex;gap:10px;align-items:center;font-weight:400}'
      '.c input{width:24px;height:24px;flex:none}'
      'button{display:block;width:100%;min-height:52px;margin-top:20px;border:0;'
      'border-radius:12px;background:#E8A58C;color:#14100D;font:inherit;font-weight:700}'
      ':focus-visible{outline:3px solid #F3ECE2;outline-offset:2px}'
      '.i,.n{color:#B9AEA1}.n{font-size:15px;margin:16px 0 0}'
      '.e,.ok{padding:12px 14px;border-radius:12px;font-weight:600;margin:0 0 16px}'
      '.e{border:2px solid #FFB4A8;color:#FFB4A8}'
      '.ok{border:2px solid #E8A58C}';
}
