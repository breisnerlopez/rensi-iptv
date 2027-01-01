import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/screens/groups/group_device_screen.dart';
import 'package:rensi_iptv/screens/groups/group_home_screen.dart';
import 'package:rensi_iptv/screens/groups/group_ui.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';

import 'group_screen_support.dart';

const _languages = ['es', 'en', 'de', 'fr', 'pt', 'ru', 'tr', 'hi', 'ar', 'zh'];

/// Accesibilidad y estados sin red de «Añadir otro aparato mío», «Mis
/// aparatos» y el traspaso.
void main() {
  groupScreenSetUp();

  late GroupWorld world;
  late Person ana, movil, beto;

  setUp(() async {
    world = GroupWorld();
    ana = await world.person('Ana');
    movil = await world.person('Ana', deviceName: 'Móvil de Ana');
    beto = await world.person('Beto');
    // Nombres largos: lo que más aprieta.
    await ana.device.use();
    await ana.service.create(
        name: 'Los del cine de los viernes ya', nick: 'Maximiliana Fernanda');
    final code = (await ana.service.invite()).code;
    await beto.device.use();
    await beto.service.join(code: code, nick: 'Bartolomé el del 4.º B');
    await ana.device.use();
    final mine = (await ana.service.inviteDevice()).code;
    await movil.device.use();
    await movil.service.join(code: mine, nick: '');
    await world.syncAll([movil, beto, ana]);
    await ana.device.use();
  });

  tearDown(() => world.close());

  Widget home() => GroupHomeScreen(
        service: ana.service,
        now: () => ana.device.now,
        askPin: (_) async => true,
      );
  Widget device() =>
      GroupDeviceScreen(service: ana.service, now: () => ana.device.now);

  String me() => ana.service.members.firstWhere((m) => m.isMe).id;
  String other() => ana.service.members.firstWhere((m) => !m.isMe).id;
  String phoneId() =>
      ana.service.devicesOf(me()).firstWhere((d) => !d.isThis).id;

  for (final (name, surface) in [
    ('TV 960×540', tvSurface),
    ('teléfono 390×844', phoneSurface),
  ]) {
    final tv = surface == tvSurface;
    group('nada cortado a 1,3× · $name', () {
      for (final lang in _languages) {
        testWidgets(lang, (tester) async {
          final locale = Locale(lang);
          void ok(String what) {
            expect(tester.takeException(), isNull, reason: '$lang · $what');
            if (tv) expect(hasLiveFocus(), isTrue, reason: '$lang · $what');
          }

          await show(tester, device(), surface, locale: locale, textScale: 1.3);
          expect(find.byType(GroupCodeView), findsOneWidget);
          ok('código de aparato');
          // El código no se invierte ni en árabe.
          expect(
              Directionality.of(tester.element(find
                  .descendant(
                      of: find.byType(GroupCodeView),
                      matching: find.byType(Row))
                  .first)),
              TextDirection.ltr);

          world.clock.advance(const Duration(minutes: 10));
          await tester.pump(const Duration(seconds: 1));
          await settle(tester);
          ok('caducado');

          ana.net.fail = GroupError.offline;
          await show(tester, device(), surface, locale: locale, textScale: 1.3);
          ok('sin red');
          ana.net.fail = GroupError.tooManyDevices;
          await show(tester, device(), surface, locale: locale, textScale: 1.3);
          ok('demasiados aparatos');
          ana.net.fail = null;

          await show(tester, home(), surface, locale: locale, textScale: 1.3);
          ok('mi grupo');
          await tapKey(tester, 'f:grupo:miembro:${me()}');
          ok('mis aparatos');
          await tapKey(tester, 'f:grupo-miembro:aparato:${phoneId()}');
          ok('quitar aparato');
          expect(focused(), 'f:dialogo:0');
          await tapKey(tester, 'f:dialogo:0');

          await tapKey(tester, 'f:grupo:miembro:${me()}');
          await tapKey(tester, 'f:grupo-miembro:traspasar');
          ok('llevar el grupo desde mi otro aparato');
          await tapKey(tester, 'f:dialogo:0');

          await tapKey(tester, 'f:grupo:miembro:${other()}');
          ok('ficha de otra persona');
          await tapKey(tester, 'f:grupo-miembro:traspasar');
          ok('traspasar');
          expect(focused(), 'f:dialogo:0');
          await tapKey(tester, 'f:dialogo:0');
          expect(ana.service.membership!.isOwner, isTrue);
          await finish(tester);
        });
      }
    });

    group('lector de pantalla · $name', () {
      testWidgets('el código se deletrea y la cuenta atrás se dice por '
          'minutos, no por segundos', (tester) async {
        final handle = tester.ensureSemantics();
        await show(tester, device(), surface);
        final code =
            tester.widget<GroupCodeView>(find.byType(GroupCodeView)).code;
        expect(
            tester.getSemantics(find.byType(GroupCodeView)).label,
            contains(code.split('').join(' ')));
        final left = find.byKey(const ValueKey('f:grupo-aparato:caduca'));
        expect(tester.getSemantics(left).label, 'Caduca en menos de 9 minutos');
        expect(find.text('Caduca en 9:00'), findsOneWidget);

        // 59 segundos después la vista cambia; lo que se lee, no.
        world.clock.advance(const Duration(seconds: 59));
        await tester.pump(const Duration(seconds: 1));
        expect(find.text('Caduca en 8:01'), findsOneWidget);
        expect(tester.getSemantics(left).label, 'Caduca en menos de 9 minutos');
        world.clock.advance(const Duration(seconds: 2));
        await tester.pump(const Duration(seconds: 1));
        expect(tester.getSemantics(left).label, 'Caduca en menos de 8 minutos');

        // El título es un encabezado y el aviso de «solo tus aparatos» se lee.
        expect(
            tester
                .getSemantics(find.text('Añadir otro aparato mío'))
                .getSemanticsData()
                .flagsCollection
                .isHeader,
            isTrue);
        expect(
            tester
                .getSemantics(find.textContaining('No lo envíes a nadie'))
                .label,
            contains('Solo para tus aparatos'));
        handle.dispose();
        await finish(tester);
      });

      testWidgets('ningún control sin nombre y todos con tamaño de sobra',
          (tester) async {
        final handle = tester.ensureSemantics();
        Future<void> check() async {
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          if (!tv) {
            await expectLater(
                tester, meetsGuideline(androidTapTargetGuideline));
          }
        }

        await show(tester, device(), surface);
        await check();
        await show(tester, home(), surface);
        await check();
        await tapKey(tester, 'f:grupo:miembro:${me()}');
        await check();
        // Este aparato no se puede quitar: se lee, pero no se pulsa.
        final mine = ana.service.devicesOf(me()).firstWhere((d) => d.isThis).id;
        final row = tester.getSemantics(
            find.byKey(ValueKey('f:grupo-miembro:aparato:$mine')));
        expect(row.label, contains('TV de Ana'));
        expect(row.getSemanticsData().flagsCollection.isEnabled, isNot(true));
        await tapKey(tester, 'f:grupo-miembro:aparato:${phoneId()}');
        await check();
        handle.dispose();
        await finish(tester);
      });
    });

    group('sin red · $name', () {
      testWidgets('traspasar y quitar un aparato sin red: se dice, nada '
          'cambia y el foco sigue vivo', (tester) async {
        await show(tester, home(), surface);
        ana.net.fail = GroupError.offline;

        await tapKey(tester, 'f:grupo:miembro:${other()}');
        await tapKey(tester, 'f:grupo-miembro:traspasar');
        await tapKey(tester, 'f:dialogo:1');
        expect(find.byKey(const ValueKey('f:grupo:fallo')), findsOneWidget);
        expect(find.textContaining('Sin conexión.'), findsWidgets);
        expect(ana.service.membership!.isOwner, isTrue);
        expect(find.byKey(const ValueKey('f:grupo:invitar')), findsOneWidget);
        if (tv) expect(hasLiveFocus(), isTrue);

        await tapKey(tester, 'f:grupo:miembro:${me()}');
        await tapKey(tester, 'f:grupo-miembro:aparato:${phoneId()}');
        await tapKey(tester, 'f:dialogo:1');
        expect(find.byKey(const ValueKey('f:grupo:fallo')), findsOneWidget);
        expect(ana.service.devicesOf(me()), hasLength(2));
        if (tv) expect(hasLiveFocus(), isTrue);

        // Vuelve la red: lo mismo sale bien.
        ana.net.fail = null;
        await tapKey(tester, 'f:grupo:miembro:${me()}');
        await tapKey(tester, 'f:grupo-miembro:aparato:${phoneId()}');
        await tapKey(tester, 'f:dialogo:1');
        expect(find.byKey(const ValueKey('f:grupo:fallo')), findsNothing);
        expect(ana.service.devicesOf(me()), hasLength(1));
        await finish(tester);
      });

      testWidgets('con el límite del día agotado no se ofrece reintentar el '
          'código de aparato', (tester) async {
        ana.net.fail = GroupError.quota;
        await show(tester, device(), surface);
        expect(find.byType(GroupCodeView), findsNothing);
        expect(find.text('Reintentar'), findsNothing);
        expect(find.text('Volver'), findsOneWidget);
        if (tv) expect(hasLiveFocus(), isTrue);
        await finish(tester);
      });
    });
  }

  testWidgets('TV: al volver de «Añadir otro aparato mío» el foco está en su '
      'fila', (tester) async {
    await show(tester, home(), tvSurface);
    for (var i = 0; i < 20 && focused() != 'f:grupo:aparato'; i++) {
      await key(tester, down);
    }
    expect(focused(), 'f:grupo:aparato');
    await key(tester, ok);
    expect(find.byType(GroupDeviceScreen), findsOneWidget);
    expect(focused(), 'f:grupo-aparato:listo');
    await back(tester);
    expect(focused(), 'f:grupo:aparato');
    await key(tester, ok);
    await key(tester, ok); // «Listo»
    expect(find.byType(GroupDeviceScreen), findsNothing);
    expect(focused(), 'f:grupo:aparato');
    await finish(tester);
  });
}
