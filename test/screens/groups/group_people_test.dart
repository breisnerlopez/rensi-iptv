import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/screens/groups/group_device_screen.dart';
import 'package:rensi_iptv/screens/groups/group_home_screen.dart';
import 'package:rensi_iptv/screens/groups/group_invite_screen.dart';
import 'package:rensi_iptv/screens/groups/group_sensitive.dart';
import 'package:rensi_iptv/screens/groups/group_ui.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';

import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';

import 'group_screen_support.dart';

/// Personas y aparatos: añadir otro aparato mío, mis aparatos, quitar uno,
/// traspasar el grupo.
void main() {
  groupScreenSetUp();

  late GroupWorld world;
  late Person ana, movil, beto;

  setUp(() async {
    world = GroupWorld();
    ana = await world.person('Ana');
    movil = await world.person('Ana', deviceName: 'Móvil de Ana');
    beto = await world.person('Beto');
    await ana.device.use();
  });

  tearDown(() => world.close());

  Widget home(Person p) => GroupHomeScreen(
        service: p.service,
        now: () => p.device.now,
        askPin: (_) async => true,
      );

  String me(Person p) => p.service.members.firstWhere((m) => m.isMe).id;

  /// El móvil de Ana entra con un código de aparato y todos se ponen al día.
  Future<void> addPhone() async {
    await ana.device.use();
    final code = (await ana.service.inviteDevice()).code;
    await movil.device.use();
    await movil.service.join(code: code, nick: 'da igual');
    await world.syncAll([movil, ana, beto]);
    await ana.device.use();
  }

  String codeOnScreen(WidgetTester tester) =>
      tester.widget<GroupCodeView>(find.byType(GroupCodeView)).code;

  for (final (name, surface) in [
    ('TV 960×540', tvSurface),
    ('teléfono 390×844', phoneSurface),
  ]) {
    final tv = surface == tvSurface;
    group('añadir otro aparato mío · $name', () {
      testWidgets('código con cuenta atrás; al usarlo, el aparato entra como '
          'yo y la pantalla lo dice y se cierra', (tester) async {
        await world.together(ana, [beto]);
        await ana.device.use();
        await show(tester, home(ana), surface);
        expect(find.text('Añadir otro aparato mío'), findsOneWidget);
        await tapKey(tester, 'f:grupo:aparato');
        expect(find.byType(GroupDeviceScreen), findsOneWidget);
        expect(find.textContaining('Entrará como tú, con tu mismo nombre'),
            findsOneWidget);
        expect(find.text('Caduca en 9:00'), findsOneWidget);
        expect(find.textContaining('No lo envíes a nadie'), findsOneWidget);
        // Ni compartir, ni copiar, ni QR: es una llave de mi sitio.
        expect(find.text('Compartir invitación'), findsNothing);
        expect(find.text('Copiar código'), findsNothing);
        if (tv) expect(focused(), 'f:grupo-aparato:listo');

        final code = codeOnScreen(tester);
        world.clock.advance(const Duration(minutes: 2, seconds: 5));
        await tester.pump(const Duration(seconds: 1));
        expect(find.text('Caduca en 6:55'), findsOneWidget);

        await movil.device.use();
        await movil.service.join(code: code, nick: 'Otro nombre');
        await world.syncAll([movil, ana]);
        await ana.device.use();
        await settle(tester);

        expect(find.byType(GroupDeviceScreen), findsNothing);
        expect(find.text('«Móvil de Ana» ya está en el grupo'), findsOneWidget);
        expect(find.byType(GroupHomeScreen), findsOneWidget);
        // Sigue habiendo dos personas, y Ana tiene dos aparatos.
        expect(ana.service.members, hasLength(2));
        expect(movil.service.membership!.nick, 'Ana');
        expect(find.textContaining('2 aparatos'), findsOneWidget);
        await finish(tester);
      });

      testWidgets('caducado: lo dice y ofrece otro', (tester) async {
        await world.together(ana, []);
        await ana.device.use();
        await show(tester, GroupDeviceScreen(service: ana.service,
            now: () => ana.device.now), surface);
        final first = codeOnScreen(tester);
        world.clock.advance(const Duration(minutes: 9, seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        await settle(tester);
        expect(find.byType(GroupCodeView), findsNothing);
        expect(find.textContaining('Este código ha caducado'), findsOneWidget);
        if (tv) expect(hasLiveFocus(), isTrue);
        await tester.tap(find.text('Nuevo código'));
        await settle(tester);
        expect(codeOnScreen(tester), isNot(first));
        expect(find.text('Caduca en 9:00'), findsOneWidget);
        await finish(tester);
      });

      testWidgets('con todos mis aparatos puestos, o sin red, lo explica',
          (tester) async {
        await world.together(ana, []);
        await ana.device.use();
        ana.net.fail = GroupError.tooManyDevices;
        await show(tester, GroupDeviceScreen(service: ana.service), surface);
        expect(find.textContaining('Ya tienes 4 aparatos en este grupo'),
            findsOneWidget);
        expect(find.text('Reintentar'), findsNothing);
        expect(find.text('Volver'), findsOneWidget);
        if (tv) expect(hasLiveFocus(), isTrue);

        ana.net.fail = GroupError.offline;
        await show(tester, GroupDeviceScreen(service: ana.service), surface);
        expect(find.textContaining('Sin conexión.'), findsOneWidget);
        ana.net.fail = null;
        await tester.tap(find.text('Reintentar'));
        await settle(tester);
        expect(find.byType(GroupCodeView), findsOneWidget);
        await finish(tester);
      });
    });

    group('mis aparatos y traspaso · $name', () {
      testWidgets('mi ficha enseña mis aparatos; quitar el otro pide '
          'confirmación con el foco en «Cancelar»', (tester) async {
        await world.together(ana, [beto]);
        await addPhone();
        await show(tester, home(ana), surface);
        await tapKey(tester, 'f:grupo:miembro:${me(ana)}');
        expect(find.text('Mis aparatos'), findsOneWidget);
        expect(find.text('TV de Ana'), findsOneWidget);
        expect(find.text('Este aparato · Lleva el grupo'), findsOneWidget);
        expect(find.text('Móvil de Ana'), findsOneWidget);
        final other = ana.service.devicesOf(me(ana)).firstWhere((d) => !d.isThis);
        await tapKey(tester, 'f:grupo-miembro:aparato:${other.id}');
        expect(find.text('¿Quitar «Móvil de Ana» del grupo?'), findsOneWidget);
        expect(find.textContaining('Podrás volver a añadirlo'), findsOneWidget);
        expect(focused(), 'f:dialogo:0');
        await tapKey(tester, 'f:dialogo:0');
        expect(ana.service.devicesOf(me(ana)), hasLength(2));

        await tapKey(tester, 'f:grupo:miembro:${me(ana)}');
        await tapKey(tester, 'f:grupo-miembro:aparato:${other.id}');
        await tapKey(tester, 'f:dialogo:1');
        expect(find.text('Aparato quitado'), findsOneWidget);
        expect(ana.service.devicesOf(me(ana)), hasLength(1));
        expect(ana.service.members, hasLength(2));
        if (tv) expect(hasLiveFocus(), isTrue);
        await finish(tester);
      });

      testWidgets('traspasar a otra persona: confirma, y desde entonces este '
          'aparato ya no invita ni borra', (tester) async {
        await world.together(ana, [beto]);
        await ana.device.use();
        await show(tester, home(ana), surface);
        final betoId = ana.service.members.firstWhere((m) => !m.isMe).id;
        await tapKey(tester, 'f:grupo:miembro:$betoId');
        expect(find.text('Traspasar el grupo a Beto'), findsOneWidget);
        await tapKey(tester, 'f:grupo-miembro:traspasar');
        expect(find.text('¿Traspasar el grupo a Beto?'), findsOneWidget);
        expect(find.textContaining('solo Beto podrá devolvértelo'),
            findsOneWidget);
        expect(focused(), 'f:dialogo:0');
        await tapKey(tester, 'f:dialogo:1');
        expect(find.text('Beto lleva ahora el grupo'), findsOneWidget);
        expect(ana.service.membership!.isOwner, isFalse);
        expect(find.byKey(const ValueKey('f:grupo:invitar')), findsNothing);
        expect(find.byKey(const ValueKey('f:grupo:borrar')), findsNothing);
        expect(find.byKey(const ValueKey('f:grupo:salir')), findsOneWidget);
        expect(find.textContaining('Solo Beto puede invitar'), findsOneWidget);
        if (tv) expect(hasLiveFocus(), isTrue);

        // Y en el aparato de Beto aparece lo de quien lleva el grupo.
        await finish(tester);
        await world.syncAll([beto, ana]);
        await beto.device.use();
        await show(tester, home(beto), surface);
        expect(beto.service.membership!.isOwner, isTrue);
        expect(find.byKey(const ValueKey('f:grupo:invitar')), findsOneWidget);
        await finish(tester);
      });

      testWidgets('llevar el grupo desde mi otro aparato', (tester) async {
        await world.together(ana, [beto]);
        await addPhone();
        await show(tester, home(ana), surface);
        await tapKey(tester, 'f:grupo:miembro:${me(ana)}');
        expect(find.text('Llevar el grupo desde «Móvil de Ana»'),
            findsOneWidget);
        await tapKey(tester, 'f:grupo-miembro:traspasar');
        expect(find.text('¿Llevar el grupo desde «Móvil de Ana»?'),
            findsOneWidget);
        expect(focused(), 'f:dialogo:0');
        await tapKey(tester, 'f:dialogo:1');
        expect(find.text('El grupo se lleva ahora desde «Móvil de Ana»'),
            findsOneWidget);
        expect(find.textContaining('Llevas el grupo desde «Móvil de Ana»'),
            findsOneWidget);
        expect(find.byKey(const ValueKey('f:grupo:invitar')), findsNothing);
        await finish(tester);
      });

      testWidgets('quien no lleva el grupo no traspasa ni quita aparatos de '
          'otros, pero sí añade los suyos', (tester) async {
        await world.together(ana, [beto]);
        await addPhone();
        await beto.device.use();
        await show(tester, home(beto), surface);
        expect(find.byKey(const ValueKey('f:grupo:aparato')), findsOneWidget);
        final anaId = beto.service.members.firstWhere((m) => !m.isMe).id;
        await tapKey(tester, 'f:grupo:miembro:$anaId');
        expect(find.byKey(const ValueKey('f:grupo-miembro:traspasar')),
            findsNothing);
        expect(find.text('Aparatos de Ana'), findsNothing);
        expect(find.byKey(const ValueKey('f:grupo-miembro:quitar')),
            findsNothing);
        await finish(tester);
      });
    });
  }

  testWidgets('TV: el traspaso entero con el mando', (tester) async {
    await world.together(ana, [beto]);
    await ana.device.use();
    await show(tester, home(ana), tvSurface);
    final betoId = ana.service.members.firstWhere((m) => !m.isMe).id;
    for (var i = 0; i < 14 && focused() != 'f:grupo:miembro:$betoId'; i++) {
      await key(tester, down);
    }
    await key(tester, ok);
    expect(focused(), 'f:grupo-miembro:actividad');
    await key(tester, down);
    expect(focused(), 'f:grupo-miembro:traspasar');
    await key(tester, ok);
    expect(focused(), 'f:dialogo:0');
    await key(tester, right);
    await key(tester, ok);
    expect(ana.service.membership!.isOwner, isFalse);
    expect(hasLiveFocus(), isTrue);
    await finish(tester);
  });

  testWidgets('el código de aparato y las confirmaciones delicadas se marcan '
      '«solo en este aparato» mientras están en pantalla', (tester) async {
    final log = <String>[];
    GroupSensitive.onEnter = () => log.add('entra');
    GroupSensitive.onLeave = () => log.add('sale');
    addTearDown(GroupSensitive.reset);
    await world.together(ana, [beto]);
    await ana.device.use();
    await show(tester, home(ana), phoneSurface);
    expect(GroupSensitive.open, 0);

    await tapKey(tester, 'f:grupo:aparato');
    expect(find.byType(GroupCodeView), findsOneWidget);
    expect(GroupSensitive.open, 1);
    await back(tester);
    expect(GroupSensitive.open, 0);
    expect(log, ['entra', 'sale']);

    final betoId = ana.service.members.firstWhere((m) => !m.isMe).id;
    for (final (row, confirm) in [
      ('f:grupo-miembro:traspasar', '¿Traspasar el grupo a Beto?'),
      ('f:grupo-miembro:quitar', '¿Quitar a Beto del grupo?'),
    ]) {
      await tapKey(tester, 'f:grupo:miembro:$betoId');
      expect(GroupSensitive.open, 0, reason: 'la ficha no es delicada');
      await tapKey(tester, row);
      expect(find.text(confirm), findsOneWidget);
      expect(GroupSensitive.open, 1, reason: confirm);
      await tapKey(tester, 'f:dialogo:0');
      expect(GroupSensitive.open, 0, reason: confirm);
    }
    await tapKey(tester, 'f:grupo:borrar');
    expect(find.text('¿Borrar el grupo para todos?'), findsOneWidget);
    expect(GroupSensitive.open, 1);
    await tapKey(tester, 'f:dialogo:0');
    expect(GroupSensitive.open, 0);
    expect(log, hasLength(8));
    await finish(tester);
  });

  group('con PIN parental, lo que no tiene vuelta lo pide siempre', () {
    test('por defecto es el PIN sin periodo de gracia', () {
      final screen = GroupHomeScreen(service: ana.service);
      expect(screen.confirmPin, same(confirmParentalPin));
      expect(screen.askPin, same(showParentalPinDialog));
    });

    testWidgets('quitar un aparato, traspasar, expulsar y borrar: tras '
        'confirmar se pide el PIN, y sin él no pasa nada', (tester) async {
      var asked = 0, allow = false;
      final sensitive = <int>[];
      await world.together(ana, [beto]);
      await addPhone();
      await show(
        tester,
        GroupHomeScreen(
          service: ana.service,
          now: () => ana.device.now,
          askPin: (_) async => true,
          confirmPin: (_) async {
            asked++;
            sensitive.add(GroupSensitive.open);
            return allow;
          },
        ),
        phoneSurface,
      );
      final mine = me(ana);
      final betoId = ana.service.members.firstWhere((m) => !m.isMe).id;
      final other =
          ana.service.devicesOf(mine).firstWhere((d) => !d.isThis);

      // Cancelar el diálogo no llega a pedir el PIN.
      await tapKey(tester, 'f:grupo:miembro:$mine');
      await tapKey(tester, 'f:grupo-miembro:aparato:${other.id}');
      await tapKey(tester, 'f:dialogo:0');
      expect(asked, 0);

      await tapKey(tester, 'f:grupo:miembro:$mine');
      await tapKey(tester, 'f:grupo-miembro:aparato:${other.id}');
      await tapKey(tester, 'f:dialogo:1');
      expect(asked, 1);
      expect(ana.service.devicesOf(mine), hasLength(2));
      expect(find.text('Aparato quitado'), findsNothing);

      await tapKey(tester, 'f:grupo:miembro:$betoId');
      await tapKey(tester, 'f:grupo-miembro:traspasar');
      await tapKey(tester, 'f:dialogo:1');
      expect(asked, 2);
      expect(ana.service.membership!.isOwner, isTrue);

      await tapKey(tester, 'f:grupo:miembro:$betoId');
      await tapKey(tester, 'f:grupo-miembro:quitar');
      await tapKey(tester, 'f:dialogo:1');
      expect(asked, 3);
      expect(ana.service.members, hasLength(2));

      await tapKey(tester, 'f:grupo:borrar');
      await tapKey(tester, 'f:dialogo:1');
      expect(asked, 4);
      expect(ana.service.hasGroup, isTrue);
      // El PIN se pide dentro de la parte «solo en este aparato».
      expect(sensitive, [1, 1, 1, 1]);
      expect(GroupSensitive.open, 0);

      // Con el PIN dado, se hace.
      allow = true;
      await tapKey(tester, 'f:grupo:miembro:$betoId');
      await tapKey(tester, 'f:grupo-miembro:quitar');
      await tapKey(tester, 'f:dialogo:1');
      expect(asked, 5);
      expect(ana.service.members, hasLength(1));
      await tapKey(tester, 'f:grupo:borrar');
      await tapKey(tester, 'f:dialogo:1');
      expect(asked, 6);
      expect(ana.service.hasGroup, isFalse);
      await finish(tester);
    });

    testWidgets('si el PIN no se puede comprobar, no se hace', (tester) async {
      await world.together(ana, [beto]);
      await ana.device.use();
      await show(
        tester,
        GroupHomeScreen(
          service: ana.service,
          now: () => ana.device.now,
          askPin: (_) async => true,
          confirmPin: (_) async => throw StateError('sin almacén'),
        ),
        tvSurface,
      );
      await tapKey(tester, 'f:grupo:borrar');
      await tapKey(tester, 'f:dialogo:1');
      expect(ana.service.hasGroup, isTrue);
      expect(hasLiveFocus(), isTrue);
      await finish(tester);
    });

    testWidgets('salir del grupo también lo pide', (tester) async {
      var asked = 0, allow = false;
      await world.together(ana, [beto]);
      await beto.device.use();
      await show(
        tester,
        GroupHomeScreen(
          service: beto.service,
          now: () => beto.device.now,
          askPin: (_) async => true,
          confirmPin: (_) async {
            asked++;
            return allow;
          },
        ),
        phoneSurface,
      );
      await tapKey(tester, 'f:grupo:salir');
      await tapKey(tester, 'f:dialogo:0');
      expect(asked, 0);
      await tapKey(tester, 'f:grupo:salir');
      await tapKey(tester, 'f:dialogo:1');
      expect(asked, 1);
      expect(beto.service.hasGroup, isTrue);
      allow = true;
      await tapKey(tester, 'f:grupo:salir');
      await tapKey(tester, 'f:dialogo:1');
      expect(asked, 2);
      expect(beto.service.hasGroup, isFalse);
      await finish(tester);
    });

    testWidgets('invitar (haya o no código vivo) y «Añadir otro aparato mío» '
        'lo piden antes de enseñar ningún código', (tester) async {
      var asked = 0, allow = false;
      await world.together(ana, [beto]);
      await ana.device.use();
      await ana.service.revokeInvite();
      await show(
        tester,
        GroupHomeScreen(
          service: ana.service,
          now: () => ana.device.now,
          askPin: (_) async => true,
          confirmPin: (_) async {
            asked++;
            return allow;
          },
        ),
        tvSurface,
      );
      await tapKey(tester, 'f:grupo:invitar');
      expect(asked, 1);
      expect(find.byType(GroupInviteScreen), findsNothing);
      expect(ana.service.liveInvite, isNull);
      expect(hasLiveFocus(), isTrue);
      await tapKey(tester, 'f:grupo:aparato');
      expect(asked, 2);
      expect(find.byType(GroupDeviceScreen), findsNothing);
      expect(world.server.invites, isEmpty);

      allow = true;
      await tapKey(tester, 'f:grupo:invitar');
      expect(asked, 3);
      expect(find.byType(GroupInviteScreen), findsOneWidget);
      expect(ana.service.liveInvite, isNotNull);
      await back(tester);
      // Con un código ya vivo también: la pantalla lo enseña.
      allow = false;
      await tapKey(tester, 'f:grupo:invitar');
      expect(asked, 4);
      expect(find.byType(GroupInviteScreen), findsNothing);
      allow = true;
      await tapKey(tester, 'f:grupo:aparato');
      expect(asked, 5);
      expect(find.byType(GroupDeviceScreen), findsOneWidget);
      await finish(tester);
    });
  });

  testWidgets('salir llevando el grupo: «antes traspásalo o bórralo»',
      (tester) async {
    await show(
      tester,
      Builder(
        builder: (context) => Text(groupErrorText(
            context, GroupError.notOwner,
            task: GroupTask.leave)),
      ),
      phoneSurface,
    );
    expect(
        find.text('Este aparato lleva el grupo. Antes de salir, traspásalo a '
            'otra persona o bórralo.'),
        findsOneWidget);
    expect(GroupService.maxDevicesPerMember, 4);
    await finish(tester);
  });
}
