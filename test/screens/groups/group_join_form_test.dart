import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/screens/groups/group_join_form.dart';
import 'package:rensi_iptv/screens/groups/group_join_page.dart';

GroupJoinPageTexts texts({
  String nick = 'Salón',
  bool share = true,
  bool rtl = false,
  String title = 'Unirme con un código',
}) =>
    GroupJoinPageTexts(
      language: rtl ? 'ar' : 'es',
      rtl: rtl,
      title: title,
      intro: 'Pega aquí la invitación.',
      codeLabel: 'Código o invitación',
      nickLabel: 'Tu nombre en el grupo',
      nick: nick,
      shareLabel: 'Compartir lo que veo',
      share: share,
      privacy: 'Los demás verán tu nombre.',
      send: 'Unirme',
      working: 'Un momento…',
      replies: const {
        GroupJoinReply.joined: 'Esta TV ya está en el grupo.',
        GroupJoinReply.badCode: 'Ese código no es correcto.',
        GroupJoinReply.codeExpired: 'Ese código ha caducado.',
        GroupJoinReply.failed: 'No se pudo unir.',
      },
    );

void main() {
  test('el formulario: campos con su tope, apodo propuesto y casilla', () {
    final html = GroupJoinForm.page(texts());
    expect(html, startsWith('<!doctype html>'));
    expect(html, contains('<html lang="es" dir="ltr">'));
    expect(html, contains('<form method="post"'));
    expect(html, contains('name="code"'));
    expect(html, contains('maxlength="400"'));
    expect(html, contains('name="nick" type="text" maxlength="20" '
        'value="Salón"'));
    expect(html, contains('name="share" type="checkbox" value="1" checked>'));
    expect(html, contains('>Unirme</button>'));
    expect(html, contains('Los demás verán tu nombre.'));
    expect(html, isNot(contains('role="alert"')));
    expect(GroupJoinForm.page(texts(share: false)),
        contains('name="share" type="checkbox" value="1">'));
    expect(GroupJoinForm.page(texts(rtl: true)),
        contains('<html lang="ar" dir="rtl">'));
  });

  test('cabe en la puerta: ni scripts, ni nada de fuera, ni manejadores', () {
    for (final html in [
      GroupJoinForm.page(texts()),
      GroupJoinForm.page(texts(), GroupJoinReply.badCode),
      GroupJoinForm.done(texts(), GroupJoinReply.joined),
      GroupJoinForm.done(texts(), GroupJoinReply.failed),
    ]) {
      expect(html.toLowerCase(), isNot(contains('<script')));
      expect(html, isNot(contains('http')));
      expect(html, isNot(contains('url(')));
      expect(html, isNot(contains('@import')));
      expect(RegExp(r'\son\w+=').hasMatch(html), isFalse);
      expect(html, isNot(contains('action=')));
      // El estilo de dentro y poco más: una página pequeña.
      expect(html.length, lessThan(4000));
    }
  });

  test('lo que viene de fuera entra escapado', () {
    const evil = '"><script>alert(1)</script><img src=x onerror=a>';
    final html = GroupJoinForm.page(texts(nick: evil, title: evil));
    expect(html, isNot(contains('<script>')));
    expect(html, isNot(contains('<img')));
    expect(html, contains('&lt;script&gt;'));
    expect(html, contains('value="&quot;&gt;&lt;script&gt;'));
  });

  test('con el código mal: el formulario otra vez, con el aviso, y sigue '
      'viva', () {
    for (final (reply, said) in [
      (GroupJoinReply.badCode, 'Ese código no es correcto.'),
      (GroupJoinReply.codeExpired, 'Ese código ha caducado.'),
    ]) {
      final a = GroupJoinForm.answer(texts(), reply);
      expect(a.retry, isTrue);
      expect(a.code, reply.name);
      expect(a.html, contains('<p class="e" role="alert">$said</p>'));
      expect(a.html, contains('<form method="post"'));
    }
  });

  test('unida o con un fallo de la TV: se dice y la página se retira', () {
    final ok = GroupJoinForm.answer(texts(), GroupJoinReply.joined);
    expect(ok.retry, isFalse);
    expect(ok.html, contains('Esta TV ya está en el grupo.'));
    expect(ok.html, isNot(contains('<form')));
    final failed = GroupJoinForm.answer(texts(), GroupJoinReply.failed);
    expect(failed.retry, isFalse);
    expect(failed.html, contains('No se pudo unir.'));
    expect(failed.html, isNot(contains('<form')));
  });

  test('lo que manda el teléfono', () {
    final all = GroupJoinForm.request(
        {'code': ' k7qm-2xrd ', 'nick': '  Cocina ', 'share': '1'});
    expect(all.code, ' k7qm-2xrd ');
    expect(all.nick, 'Cocina');
    expect(all.share, isTrue);
    // Casilla desmarcada: no llega. Campo demasiado largo: tampoco.
    final bare = GroupJoinForm.request({});
    expect(bare.code, '');
    expect(bare.nick, '');
    expect(bare.share, isFalse);
    expect(GroupJoinForm.request({'share': 'on'}).share, isFalse);
    expect(GroupJoinForm.fields.keys, ['code', 'nick', 'share']);
  });
}
