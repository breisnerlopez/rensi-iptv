import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/screens/groups/group_create_screen.dart';
import 'package:rensi_iptv/screens/groups/group_invite_screen.dart';
import 'package:rensi_iptv/screens/groups/group_links.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_crypto.dart';

import 'group_screen_support.dart';

void main() {
  groupScreenSetUp();

  late GroupWorld world;
  late Person ana;

  setUp(() async {
    world = GroupWorld();
    ana = await world.person('Ana');
    await ana.device.use();
  });

  tearDown(() => world.close());

  for (final (name, surface) in [
    ('TV 960×540', tvSurface),
    ('teléfono 390×844', phoneSurface),
  ]) {
    final tv = surface == tvSurface;
    group('crear · $name', () {
      testWidgets('con lo propuesto basta: un OK o un toque', (tester) async {
        final result = <Object?>[];
        await showPushed(
            tester, GroupCreateScreen(service: ana.service), surface,
            result: result);
        expect(find.text('Mi grupo'), findsOneWidget);
        expect(find.text('Hisense 55'), findsOneWidget);
        expect(find.text('Qué ven los demás de ti'), findsOneWidget);
        if (tv) {
          expect(focused(), 'f:grupo-crear:crear');
          await key(tester, ok);
        } else {
          await tapKey(tester, 'f:grupo-crear:crear');
        }
        expect(ana.service.hasGroup, isTrue);
        expect(ana.service.membership!.name, 'Mi grupo');
        expect(ana.service.membership!.nick, 'Hisense 55');
        expect(ana.service.membership!.isOwner, isTrue);
        expect(ana.service.membership!.share, isTrue);
        expect(result, [true]);
        await finish(tester);
      });

      testWidgets('sin red lo dice y deja repetir; con el límite agotado, '
          '«prueba mañana» y sin botón de crear', (tester) async {
        await show(tester, GroupCreateScreen(service: ana.service), surface);
        ana.net.fail = GroupError.offline;
        await tapKey(tester, 'f:grupo-crear:crear');
        expect(find.textContaining('Sin conexión.'), findsOneWidget);
        expect(ana.service.hasGroup, isFalse);
        ana.net.fail = GroupError.quota;
        await tapKey(tester, 'f:grupo-crear:crear');
        expect(
            find.text('Hoy no se pueden crear ni unir grupos. Prueba mañana.'),
            findsOneWidget);
        expect(find.byKey(const ValueKey('f:grupo-crear:crear')), findsNothing);
        if (tv) expect(focused(), 'f:grupo-crear:cancelar');
        await finish(tester);
      });

      testWidgets('se puede crear sin compartir lo que se ve', (tester) async {
        await show(tester, GroupCreateScreen(service: ana.service), surface);
        await tapKey(tester, 'f:grupo-crear:compartir');
        await tapKey(tester, 'f:grupo-crear:crear');
        expect(ana.service.membership!.share, isFalse);
        await finish(tester);
      });

      testWidgets('sin nombre no se crea', (tester) async {
        await show(tester, GroupCreateScreen(service: ana.service), surface);
        await typeIn(tester, 'f:grupo-crear:nombre', '   ');
        await tester.tap(find.byKey(const ValueKey('f:grupo-crear:crear')),
            warnIfMissed: false);
        await settle(tester);
        expect(ana.net.calls, 0);
        expect(ana.service.hasGroup, isFalse);
        await finish(tester);
      });
    });

    group('invitar · $name', () {
      setUp(() => ana.service.create(name: 'Casa', nick: 'Ana'));

      testWidgets('al entrar prepara un código y dice cuándo caduca',
          (tester) async {
        await show(
            tester,
            GroupInviteScreen(
                service: ana.service, now: () => ana.device.now),
            surface);
        final invite = ana.service.liveInvite!;
        expect(find.byKey(const ValueKey('f:grupo-invitar:codigo')),
            findsOneWidget);
        for (final c in invite.code.split('').toSet()) {
          expect(find.text(c), findsWidgets);
        }
        expect(find.text('Caduca en 48 horas'), findsOneWidget);
        expect(find.text('Personas: 1 de 8'), findsOneWidget);
        expect(find.text('Añadir una TV'), findsOneWidget);
        if (tv) expect(focused(), 'f:grupo-invitar:listo');
        // Volver a entrar no gasta otro código.
        final calls = ana.net.calls;
        await show(
            tester,
            GroupInviteScreen(
                service: ana.service, now: () => ana.device.now),
            surface);
        expect(ana.net.calls, calls);
        expect(ana.service.liveInvite!.code, invite.code);
        await finish(tester);
      });

      testWidgets('el código se lee carácter a carácter y no se invierte en '
          'árabe', (tester) async {
        final handle = tester.ensureSemantics();
        await show(tester, GroupInviteScreen(service: ana.service), surface,
            locale: const Locale('ar'));
        final code = ana.service.liveInvite!.code;
        expect(find.bySemanticsLabel(code.split('').join(' ')), findsOneWidget);
        final view = find.byKey(const ValueKey('f:grupo-invitar:codigo'));
        final first = tester.getCenter(
            find.descendant(of: view, matching: find.byType(Text)).first);
        final last = tester.getCenter(
            find.descendant(of: view, matching: find.byType(Text)).last);
        expect(first.dx, lessThan(last.dx));
        handle.dispose();
        await finish(tester);
      });

      testWidgets('«Nuevo código» pide confirmar con el foco en «Cancelar» y '
          'anula el anterior', (tester) async {
        await show(tester, GroupInviteScreen(service: ana.service), surface);
        final old = ana.service.liveInvite!.code;
        await tapKey(tester, 'f:grupo-invitar:nuevo');
        expect(find.text('¿Crear un código nuevo?'), findsOneWidget);
        expect(focused(), 'f:dialogo:0');
        expect(find.descendant(
                of: find.byKey(const ValueKey('f:dialogo:0')),
                matching: find.text('Cancelar')),
            findsOneWidget);
        await tapKey(tester, 'f:dialogo:0');
        expect(ana.service.liveInvite!.code, old);
        await tapKey(tester, 'f:grupo-invitar:nuevo');
        await tapKey(tester, 'f:dialogo:1');
        expect(ana.service.liveInvite!.code, isNot(old));
        expect(world.server.invites.length, 1);
        await finish(tester);
      });

      testWidgets('«Anular código» deja la pantalla sin código y con salida',
          (tester) async {
        await show(tester, GroupInviteScreen(service: ana.service), surface);
        await tapKey(tester, 'f:grupo-invitar:anular');
        expect(find.text('¿Anular el código?'), findsOneWidget);
        expect(focused(), 'f:dialogo:0');
        await tapKey(tester, 'f:dialogo:1');
        expect(ana.service.liveInvite, isNull);
        expect(world.server.invites, isEmpty);
        expect(find.text('No hay ningún código activo'), findsOneWidget);
        if (tv) expect(hasLiveFocus(), isTrue);
        await tester.tap(find.text('Nuevo código'));
        await settle(tester);
        expect(ana.service.liveInvite, isNotNull);
        await finish(tester);
      });

      testWidgets('con PIN parental: código nuevo, anular y volver a crear lo '
          'piden siempre; sin él, el código no cambia', (tester) async {
        var asked = 0, allow = false;
        await show(
          tester,
          GroupInviteScreen(
            service: ana.service,
            confirmPin: (_) async {
              asked++;
              return allow;
            },
          ),
          surface,
        );
        // El primero lo pidió quien abrió la pantalla («Mi grupo»).
        expect(asked, 0);
        final old = ana.service.liveInvite!.code;
        await tapKey(tester, 'f:grupo-invitar:nuevo');
        await tapKey(tester, 'f:dialogo:0');
        expect(asked, 0, reason: 'cancelar no llega a pedirlo');
        await tapKey(tester, 'f:grupo-invitar:nuevo');
        await tapKey(tester, 'f:dialogo:1');
        expect(asked, 1);
        expect(ana.service.liveInvite!.code, old);
        await tapKey(tester, 'f:grupo-invitar:anular');
        await tapKey(tester, 'f:dialogo:1');
        expect(asked, 2);
        expect(ana.service.liveInvite!.code, old);
        if (tv) expect(hasLiveFocus(), isTrue);

        allow = true;
        await tapKey(tester, 'f:grupo-invitar:anular');
        await tapKey(tester, 'f:dialogo:1');
        expect(asked, 3);
        expect(ana.service.liveInvite, isNull);
        // Sin código: crear otro también lo pide.
        allow = false;
        await tester.tap(find.text('Nuevo código'));
        await settle(tester);
        expect(asked, 4);
        expect(ana.service.liveInvite, isNull);
        allow = true;
        await tester.tap(find.text('Nuevo código'));
        await settle(tester);
        expect(asked, 5);
        expect(ana.service.liveInvite, isNotNull);
        await finish(tester);
      });

      testWidgets('sin red: lo dice y «Reintentar» funciona al volver',
          (tester) async {
        ana.net.fail = GroupError.offline;
        await show(tester, GroupInviteScreen(service: ana.service), surface);
        expect(find.textContaining('Sin conexión.'), findsOneWidget);
        ana.net.fail = null;
        await tester.tap(find.text('Reintentar'));
        await settle(tester);
        expect(ana.service.liveInvite, isNotNull);
        await finish(tester);
      });

      testWidgets('límite del día agotado: «prueba mañana» y solo «Volver»',
          (tester) async {
        ana.net.fail = GroupError.quota;
        await showPushed(
            tester, GroupInviteScreen(service: ana.service), surface);
        expect(
            find.text('Hoy no se pueden crear ni unir grupos. Prueba mañana.'),
            findsOneWidget);
        expect(find.text('Reintentar'), findsNothing);
        final calls = ana.net.calls;
        await tester.tap(find.text('Volver'));
        await settle(tester);
        expect(ana.net.calls, calls);
        expect(find.text('abrir'), findsOneWidget);
        await finish(tester);
      });

      testWidgets('grupo lleno: no crea código y explica qué hacer',
          (tester) async {
        final code = (await ana.service.invite()).code;
        for (var i = 0; i < 7; i++) {
          final p = await world.person('P$i');
          await p.device.use();
          await p.service.join(code: code, nick: 'P$i');
        }
        await ana.device.use();
        await ana.service.sync(full: true);
        await ana.service.revokeInvite();
        final calls = ana.net.calls;
        await show(tester, GroupInviteScreen(service: ana.service), surface);
        expect(find.textContaining('El grupo está lleno (8).'), findsOneWidget);
        expect(ana.net.calls, calls);
        await finish(tester);
      });
    });
  }

  group('invitar · compartir', () {
    setUp(() => ana.service.create(name: 'Casa', nick: 'Ana'));

    testWidgets('«Compartir invitación» manda enlace, código y caducidad',
        (tester) async {
      final shared = <String>[];
      await show(
        tester,
        GroupInviteScreen(
          service: ana.service,
          links: const GroupInviteLinks('https://ejemplo.org/grupo/'),
          share: (text, subject) async => shared.add(text),
        ),
        phoneSurface,
      );
      final code = ana.service.liveInvite!.code;
      await tapKey(tester, 'f:grupo-invitar:compartir');
      expect(shared.single, contains('«Casa»'));
      expect(shared.single, contains('https://ejemplo.org/grupo/#$code'));
      expect(shared.single, contains('Código: ${GroupCode.format(code)}'));
      expect(shared.single, contains('Caduca el'));
      // Lo que se comparte se puede pegar tal cual en «Unirme».
      expect(GroupInviteLinks.codeIn(shared.single), code);
      await finish(tester);
    });

    testWidgets('sin página publicada se comparte solo el código',
        (tester) async {
      final shared = <String>[];
      await show(
        tester,
        GroupInviteScreen(
          service: ana.service,
          share: (text, subject) async => shared.add(text),
        ),
        phoneSurface,
      );
      await tapKey(tester, 'f:grupo-invitar:compartir');
      expect(shared.single, isNot(contains('http')));
      expect(GroupInviteLinks.codeIn(shared.single),
          ana.service.liveInvite!.code);
      await finish(tester);
    });

    testWidgets('«Copiar código» lo deja en el portapapeles', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      await show(tester, GroupInviteScreen(service: ana.service), phoneSurface);
      await tapKey(tester, 'f:grupo-invitar:copiar');
      expect(copied, GroupCode.format(ana.service.liveInvite!.code));
      expect(find.text('Código copiado'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('en la TV el QR solo aparece si hay página de invitación',
        (tester) async {
      await show(tester, GroupInviteScreen(service: ana.service), tvSurface);
      expect(find.byKey(const ValueKey('f:grupo-invitar:qr')), findsNothing);
      expect(find.textContaining('Dicta este código'), findsOneWidget);
      await show(
          tester,
          GroupInviteScreen(
            service: ana.service,
            links: const GroupInviteLinks('https://ejemplo.org/grupo/'),
          ),
          tvSurface);
      expect(find.byKey(const ValueKey('f:grupo-invitar:qr')), findsOneWidget);
      await finish(tester);
    });
  });
}
