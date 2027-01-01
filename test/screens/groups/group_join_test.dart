import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/screens/groups/group_code_keyboard.dart';
import 'package:rensi_iptv/screens/groups/group_join_page.dart';
import 'package:rensi_iptv/screens/groups/group_join_screen.dart';
import 'package:rensi_iptv/screens/groups/group_links.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_crypto.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';

import 'group_screen_support.dart';

void main() {
  groupScreenSetUp();

  late GroupWorld world;
  late Person ana, beto;
  late String code;

  setUp(() async {
    world = GroupWorld();
    ana = await world.person('Ana');
    beto = await world.person('Beto');
    await ana.device.use();
    await ana.service.create(name: 'Casa', nick: 'Ana');
    code = (await ana.service.invite()).code;
    await beto.device.use();
  });

  tearDown(() => world.close());

  group('el código en un texto', () {
    test('suelto, con guion, en minúsculas o con letras que se confunden', () {
      expect(GroupInviteLinks.codeIn('K7QM2XRD9ABC'), 'K7QM2XRD9ABC');
      expect(GroupInviteLinks.codeIn(' k7qm-2xrd-9abc '), 'K7QM2XRD9ABC');
      expect(GroupInviteLinks.codeIn('KOQM-IXRL-9abc'), 'K0QM1XR19ABC');
      // El de ocho de antes ya no es un código.
      expect(GroupInviteLinks.codeIn('K7QM-2XRD'), isNull);
      expect(GroupInviteLinks.codeIn('rensi-grupo:K7QM2XRD9ABC'), 'K7QM2XRD9ABC');
    });

    test('dentro del enlace y del mensaje entero que se compartió', () {
      expect(
          GroupInviteLinks.codeIn('https://ejemplo.org/grupo/#K7QM2XRD9ABC'),
          'K7QM2XRD9ABC');
      expect(
        GroupInviteLinks.codeIn('Únete a «Casa», mi grupo en Rensi IPTV.\n'
            'https://ejemplo.org/grupo/#K7QM2XRD9ABC\n'
            'Código: K7QM-2XRD-9ABC\nCaduca el 12 ene 2027 a las 20:00.'),
        'K7QM2XRD9ABC',
      );
      expect(
          GroupInviteLinks.codeIn('Código: K7QM-2XRD-9ABC (caduca mañana)'),
          'K7QM2XRD9ABC');
    });

    test('un texto sin código no da ninguno', () {
      expect(GroupInviteLinks.codeIn(''), isNull);
      expect(GroupInviteLinks.codeIn('hola, ¿quedamos mañana?'), isNull);
      expect(GroupInviteLinks.codeIn('PELICULA estupenda'), isNull);
      expect(GroupInviteLinks.codeIn('https://ejemplo.org/otra-cosa'), isNull);
    });

    test('el enlace lleva el código en el fragmento, y solo con https', () {
      const links = GroupInviteLinks('https://ejemplo.org/grupo/');
      expect('${links.linkFor('K7QM2XRD9ABC')}',
          'https://ejemplo.org/grupo/#K7QM2XRD9ABC');
      expect(const GroupInviteLinks('').linkFor('K7QM2XRD9ABC'), isNull);
      expect(const GroupInviteLinks('http://ejemplo.org/').linkFor('K7QM2XRD9ABC'),
          isNull);
      expect(const GroupInviteLinks('').available, isFalse);
    });
  });

  group('TV 960×540', () {
    testWidgets('teclado de 32 teclas con el mando: escribir, repasar y '
        'unirse sin tocar nada más', (tester) async {
      final result = <Object?>[];
      await showPushed(tester, GroupJoinScreen(service: beto.service),
          tvSurface,
          result: result);
      expect(focused(), 'f:grupo-teclado:0');
      expect(find.text('0 de 12 caracteres'), findsOneWidget);
      // Las 32 teclas del alfabeto, ni una más: sin O, I, L ni U.
      for (final c in GroupCode.alphabet.split('')) {
        expect(find.byKey(ValueKey('f:grupo-teclado:$c')), findsOneWidget);
      }
      for (final c in ['O', 'I', 'L', 'U']) {
        expect(find.byKey(ValueKey('f:grupo-teclado:$c')), findsNothing);
      }
      await typeWithRemote(tester, code.substring(0, 3));
      expect(find.text('3 de 12 caracteres'), findsOneWidget);
      await typeWithRemote(tester, code.substring(3));
      // Con el último carácter pasa al repaso, con el foco en «Unirme».
      expect(find.text('Vas a unirte con este código:'), findsOneWidget);
      expect(focused(), 'f:grupo-unirse:unirme');
      expect(find.text('Qué ven los demás de ti'), findsOneWidget);
      await key(tester, ok);
      expect(beto.service.hasGroup, isTrue);
      expect(beto.service.membership!.nick, 'Hisense 55');
      expect(result, [true]);
      expect(find.text('Ya estás en el grupo'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('borrar y vaciar con el mando', (tester) async {
      await show(tester, GroupJoinScreen(service: beto.service), tvSurface);
      await typeWithRemote(tester, 'K7Q');
      expect(find.text('3 de 12 caracteres'), findsOneWidget);
      // Abajo hasta la fila de «Borrar» y «Vaciar».
      while (!(focused() ?? '').endsWith(':borrar') &&
          !(focused() ?? '').endsWith(':vaciar')) {
        await key(tester, down);
      }
      await key(tester, left);
      expect(focused(), 'f:grupo-teclado:borrar');
      await key(tester, ok);
      expect(find.text('2 de 12 caracteres'), findsOneWidget);
      await key(tester, right);
      expect(focused(), 'f:grupo-teclado:vaciar');
      await key(tester, ok);
      expect(find.text('0 de 12 caracteres'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('código mal escrito: lo dice, vuelve al teclado y no lo borra',
        (tester) async {
      final wrong = '${code.substring(0, 11)}${code[11] == '2' ? '3' : '2'}';
      await show(tester, GroupJoinScreen(service: beto.service), tvSurface);
      await typeWithRemote(tester, wrong);
      await key(tester, ok);
      expect(find.text('Código incorrecto. Revísalo e inténtalo de nuevo.'),
          findsOneWidget);
      expect(find.text('12 de 12 caracteres'), findsOneWidget);
      expect(beto.service.hasGroup, isFalse);
      expect(focused(), startsWith('f:grupo-teclado:'));
      expect(tester.takeException(), isNull);
      await finish(tester);
    });

    testWidgets('código caducado', (tester) async {
      world.clock.advance(const Duration(hours: 49));
      await show(tester,
          GroupJoinScreen(service: beto.service, initialCode: code), tvSurface);
      expect(focused(), 'f:grupo-unirse:unirme');
      await key(tester, ok);
      expect(find.text('Este código ha caducado. Pide uno nuevo.'),
          findsOneWidget);
      expect(beto.service.hasGroup, isFalse);
      await finish(tester);
    });

    testWidgets('sin red: lo dice y se puede repetir', (tester) async {
      await show(tester,
          GroupJoinScreen(service: beto.service, initialCode: code), tvSurface);
      beto.net.fail = GroupError.offline;
      await key(tester, ok);
      expect(find.textContaining('Sin conexión.'), findsOneWidget);
      expect(focused(), 'f:grupo-unirse:unirme');
      beto.net.fail = null;
      await key(tester, ok);
      expect(beto.service.hasGroup, isTrue);
      await finish(tester);
    });

    testWidgets('límite del día agotado: «prueba mañana» y ningún botón que '
        'vuelva a gastar', (tester) async {
      await show(tester,
          GroupJoinScreen(service: beto.service, initialCode: code), tvSurface);
      beto.net.fail = GroupError.quota;
      await key(tester, ok);
      expect(
          find.text('Hoy no se pueden crear ni unir grupos. Prueba mañana.'),
          findsOneWidget);
      expect(find.byKey(const ValueKey('f:grupo-unirse:unirme')), findsNothing);
      expect(hasLiveFocus(), isTrue);
      final calls = beto.net.calls;
      await key(tester, ok); // lo que tenga el foco no llama al servicio
      expect(beto.net.calls, calls);
      await finish(tester);
    });

    testWidgets('grupo lleno (8)', (tester) async {
      for (var i = 0; i < 7; i++) {
        final p = await world.person('P$i');
        await p.device.use();
        await p.service.join(code: code, nick: 'P$i');
      }
      await beto.device.use();
      await show(tester,
          GroupJoinScreen(service: beto.service, initialCode: code), tvSurface);
      await key(tester, ok);
      expect(find.text('El grupo está lleno (8).'), findsOneWidget);
      expect(beto.service.hasGroup, isFalse);
      await finish(tester);
    });

    testWidgets('a quien se quitó no se le deja volver, y se le dice',
        (tester) async {
      await beto.service.join(code: code, nick: 'Beto');
      await ana.device.use();
      await ana.service.sync(full: true);
      await ana.service.expel(beto.service.membership!.person);
      final again = (await ana.service.invite()).code;
      await beto.device.use();
      await beto.service.sync(full: true);
      expect(beto.service.hasGroup, isFalse);
      await show(
          tester,
          GroupJoinScreen(service: beto.service, initialCode: again),
          tvSurface);
      await key(tester, ok);
      expect(find.textContaining('No puedes volver a este grupo'),
          findsOneWidget);
      await finish(tester);
    });

    testWidgets('ATRÁS desde el repaso vuelve al código; al salir y volver '
        'a entrar sigue escrito', (tester) async {
      await showPushed(
          tester, GroupJoinScreen(service: beto.service), tvSurface);
      await typeWithRemote(tester, code);
      expect(focused(), 'f:grupo-unirse:unirme');
      await back(tester);
      expect(find.text('12 de 12 caracteres'), findsOneWidget);
      expect(focused(), startsWith('f:grupo-teclado:'));
      await back(tester);
      expect(find.text('abrir'), findsOneWidget);
      await tester.tap(find.text('abrir'));
      await settle(tester);
      expect(find.text('Vas a unirte con este código:'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('un teclado físico también escribe, y corrige O, I y L',
        (tester) async {
      await show(tester, GroupJoinScreen(service: beto.service), tvSurface);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyO, character: 'o');
      await tester.sendKeyEvent(LogicalKeyboardKey.keyL, character: 'l');
      await tester.sendKeyEvent(LogicalKeyboardKey.keyU, character: 'u');
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK, character: 'k');
      await settle(tester);
      expect(find.text('3 de 12 caracteres'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await settle(tester);
      expect(find.text('2 de 12 caracteres'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('sin página local no hay QR: queda el teclado', (tester) async {
      await show(tester, GroupJoinScreen(service: beto.service), tvSurface);
      expect(find.byKey(const ValueKey('f:grupo-unirse:qr')), findsNothing);
      expect(find.byType(GroupCodeKeyboard), findsOneWidget);
      await finish(tester);
    });

    testWidgets('el móvil mete a la TV: la página local manda el código y la '
        'TV se une sola', (tester) async {
      final page = FakeJoinPage();
      final result = <Object?>[];
      await showPushed(
          tester,
          GroupJoinScreen(service: beto.service, page: page),
          tvSurface,
          result: result);
      expect(find.byKey(const ValueKey('f:grupo-unirse:qr')), findsOneWidget);
      expect(page.published, 1);
      expect(page.texts!.nick, 'Hisense 55');
      expect(page.texts!.replies.keys, containsAll(GroupJoinReply.values));
      GroupJoinReply? reply;
      // El teléfono pega el mensaje entero y pone su nombre.
      final sent = page
          .send('Únete a «Casa».\nCódigo: ${GroupCode.format(code)}',
              nick: 'Salón')
          .then((r) => reply = r);
      await settle(tester);
      await sent;
      expect(reply, GroupJoinReply.joined);
      expect(beto.service.hasGroup, isTrue);
      expect(beto.service.membership!.nick, 'Salón');
      expect(beto.service.membership!.share, isTrue);
      expect(result, [true]);
      await finish(tester);
      expect(page.closed, 1);
    });

    testWidgets('la página local con un código malo contesta al teléfono y '
        'deja repetir', (tester) async {
      final page = FakeJoinPage();
      await show(tester, GroupJoinScreen(service: beto.service, page: page),
          tvSurface);
      expect(await page.send('hola'), GroupJoinReply.badCode);
      await settle(tester);
      expect(find.text('Código incorrecto. Revísalo e inténtalo de nuevo.'),
          findsOneWidget);
      GroupJoinReply? reply;
      world.clock.advance(const Duration(hours: 49));
      final sent = page.send(code).then((r) => reply = r);
      await settle(tester);
      await sent;
      expect(reply, GroupJoinReply.codeExpired);
      expect(beto.service.hasGroup, isFalse);
      await finish(tester);
    });

    testWidgets('la página local también decide «Compartir lo que veo»',
        (tester) async {
      final page = FakeJoinPage();
      await show(tester, GroupJoinScreen(service: beto.service, page: page),
          tvSurface);
      expect(page.texts!.shareLabel, 'Compartir lo que veo');
      expect(page.texts!.share, isTrue);
      final sent = page.send(code, share: false);
      await settle(tester);
      expect(await sent, GroupJoinReply.joined);
      expect(beto.service.membership!.share, isFalse);
      await finish(tester);
    });

    testWidgets('un fallo que no se arregla desde el teléfono retira la '
        'página y la TV publica otra', (tester) async {
      final page = FakeJoinPage();
      await show(tester, GroupJoinScreen(service: beto.service, page: page),
          tvSurface);
      beto.net.fail = GroupError.offline;
      final sent = page.send(code);
      await settle(tester);
      expect(await sent, GroupJoinReply.failed);
      await settle(tester);
      expect(find.textContaining('Sin conexión.'), findsOneWidget);
      expect(page.closed, 1);
      expect(page.published, 2);
      await finish(tester);
    });

    testWidgets('si la página no se puede publicar, ni error ni QR',
        (tester) async {
      final page = FakeJoinPage()..available = false;
      await show(tester, GroupJoinScreen(service: beto.service, page: page),
          tvSurface);
      expect(find.byKey(const ValueKey('f:grupo-unirse:qr')), findsNothing);
      expect(find.byKey(const ValueKey('f:grupo-unirse:error')), findsNothing);
      expect(focused(), 'f:grupo-teclado:0');
      await finish(tester);
    });
  });

  group('teléfono 390×844', () {
    testWidgets('el enlace la abre rellena: un toque y dentro', (tester) async {
      final result = <Object?>[];
      await showPushed(
        tester,
        GroupJoinScreen(
          service: beto.service,
          initialCode: 'https://ejemplo.org/grupo/#$code',
        ),
        phoneSurface,
        result: result,
      );
      expect(find.text(GroupCode.format(code)), findsOneWidget);
      expect(find.text('Qué ven los demás de ti'), findsOneWidget);
      await tapKey(tester, 'f:grupo-unirse:unirme');
      expect(beto.service.hasGroup, isTrue);
      expect(result, [true]);
      await finish(tester);
    });

    testWidgets('«Pegar» acepta el mensaje entero', (tester) async {
      await show(
        tester,
        GroupJoinScreen(
          service: beto.service,
          readClipboard: () async =>
              'Únete a «Casa».\nhttps://ejemplo.org/g#$code\nCódigo: '
              '${GroupCode.format(code)}',
        ),
        phoneSurface,
      );
      await tapKey(tester, 'f:grupo-unirse:pegar');
      expect(find.text(GroupCode.format(code)), findsOneWidget);
      expect(find.text('12 de 12 caracteres'), findsOneWidget);
      await tapKey(tester, 'f:grupo-unirse:unirme');
      expect(beto.service.hasGroup, isTrue);
      await finish(tester);
    });

    testWidgets('«Pegar» sin código en el portapapeles lo explica',
        (tester) async {
      await show(
        tester,
        GroupJoinScreen(
            service: beto.service, readClipboard: () async => 'la compra'),
        phoneSurface,
      );
      await tapKey(tester, 'f:grupo-unirse:pegar');
      expect(find.textContaining('no trae ningún código'), findsOneWidget);
      expect(beto.net.calls, 0);
      await finish(tester);
    });

    testWidgets('escrito a mano: mayúsculas, guion y letras que se confunden; '
        '«Unirme» solo con los doce', (tester) async {
      await show(tester, GroupJoinScreen(service: beto.service), phoneSurface);
      final field = find.byKey(const ValueKey('f:grupo-unirse:codigo'));
      await tester.enterText(field, 'koqm');
      await settle(tester);
      expect(find.text('K0QM'), findsOneWidget);
      expect(find.text('4 de 12 caracteres'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('f:grupo-unirse:unirme')),
          warnIfMissed: false);
      await settle(tester);
      expect(beto.net.calls, 0);
      await tester.enterText(field, code.toLowerCase());
      await settle(tester);
      expect(find.text(GroupCode.format(code)), findsOneWidget);
      await tapKey(tester, 'f:grupo-unirse:unirme');
      expect(beto.service.hasGroup, isTrue);
      await finish(tester);
    });

    testWidgets('código incorrecto y caducado: cada uno con su texto, sin '
        'perder lo escrito', (tester) async {
      await show(
          tester,
          GroupJoinScreen(service: beto.service, initialCode: 'ZZZZ2222ZZZZ'),
          phoneSurface);
      await tapKey(tester, 'f:grupo-unirse:unirme');
      expect(find.text('Código incorrecto. Revísalo e inténtalo de nuevo.'),
          findsOneWidget);
      expect(find.text('ZZZZ-2222-ZZZZ'), findsOneWidget);
      world.clock.advance(const Duration(hours: 49));
      await tester.enterText(
          find.byKey(const ValueKey('f:grupo-unirse:codigo')), code);
      await settle(tester);
      await tapKey(tester, 'f:grupo-unirse:unirme');
      expect(find.text('Este código ha caducado. Pide uno nuevo.'),
          findsOneWidget);
      await finish(tester);
    });

    testWidgets('sin «Compartir lo que veo» se entra sin compartir, desde el '
        'primer momento', (tester) async {
      await show(
          tester,
          GroupJoinScreen(service: beto.service, initialCode: code),
          phoneSurface);
      expect(find.text('Compartir lo que veo'), findsOneWidget);
      expect(find.textContaining('Los demás verán las películas'),
          findsOneWidget);
      await tapKey(tester, 'f:grupo-unirse:compartir');
      expect(find.textContaining('Los demás no verán lo que ves'),
          findsOneWidget);
      await tapKey(tester, 'f:grupo-unirse:unirme');
      expect(beto.service.membership!.share, isFalse);
      expect(
          world.server.docs.values.single.keys,
          isNot(contains(
              '${beto.service.membership!.memberId}|${GroupPart.progress.name}')));
      await ana.device.use();
      world.clock.advance(const Duration(minutes: 2));
      await ana.service.sync(full: true);
      expect(ana.service.members.firstWhere((m) => !m.isMe).share, isFalse);
      await finish(tester);
    });

    testWidgets('el nombre no pasa de 20 y se puede cambiar antes de entrar',
        (tester) async {
      await show(
          tester,
          GroupJoinScreen(service: beto.service, initialCode: code),
          phoneSurface);
      expect(find.text('10 de 20'), findsOneWidget); // «Hisense 55»
      await tester.enterText(find.byKey(const ValueKey('f:grupo-unirse:apodo')),
          'Un nombre larguísimo de verdad');
      await settle(tester);
      expect(find.text('20 de 20'), findsOneWidget);
      await tapKey(tester, 'f:grupo-unirse:unirme');
      expect(beto.service.membership!.nick.length, lessThanOrEqualTo(20));
      expect(GroupService.maxNick, 20);
      await finish(tester);
    });
  });
}
