import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart' show RensiToast;
import 'package:rensi_iptv/screens/groups_content/group_activity_screen.dart';
import 'package:rensi_iptv/screens/groups_content/group_list_screen.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';

import '../../navigation/nav_harness.dart';
import '../../widgets/groups/group_world.dart';

/// Con PIN parental: la lista del grupo pasa por la misma puerta que la
/// actividad, y lo que no está en mi catálogo (que no hay categoría por la
/// que clasificar) no se nombra mientras el PIN esté cerrado.
void main() {
  setUpAll(loadFonts);

  late GroupWorld w;
  late GroupDevice ana, beto;

  tearDown(() async {
    RensiToast.hide();
    await w.close();
    await tearDownHarness();
    FlutterSecureStorage.setMockInitialValues({});
  });

  /// Beto tiene Matrix. Ana recomienda Matrix y dos que Beto no tiene, y ha
  /// visto una que Beto no tiene.
  Future<void> world(WidgetTester tester,
      {bool tv = true, bool pin = false}) async {
    await setUpHarness(tv: tv);
    // Hay PIN puesto y nadie lo ha dado en esta sesión.
    FlutterSecureStorage.setMockInitialValues(
        pin ? {'parental.pin': 'lo-que-sea'} : {});
    await tester.runAsync(() async {
      w = GroupWorld();
      ana = await w.device('Ana');
      beto = await w.device('Beto');
      await beto.movie('b-77', 'The Matrix [4K]', tmdb: 603);
      await ana.movie('a-2', 'Solo de Ana (2001)', tmdb: 4242);
      await w.together(ana, [beto]);
      await w.use(ana);
      for (final (id, title) in [
        (13, 'Forrest Gump'),
        (550, 'El club de la lucha'),
        (603, 'Matrix'),
      ]) {
        await ana.service
            .addToList(isShow: false, tmdb: id, title: title, year: 1999);
        w.clock.advance(const Duration(seconds: 1));
      }
      await ana.watch('a-2', 0.2, title: 'Solo de Ana (2001)');
      await w.settle();
      await w.use(beto);
    });
  }

  Future<void> wait(WidgetTester tester) async {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)));
    await settle(tester);
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey k,
      {int times = 1}) async {
    await key(tester, k, times: times);
    await wait(tester);
  }

  for (final tv in [true, false]) {
    final name = tv ? 'TV' : 'teléfono';
    groupTest('$name: sin dar el PIN, la lista del grupo no enseña ni un '
        'título; al darlo, entra', (tester) async {
      await world(tester, tv: tv);
      var allow = false;
      // Por defecto, el PIN parental de la app, como la actividad.
      expect(GroupListScreen(service: beto.service).askPin,
          same(showParentalPinDialog));
      expect(const GroupPinGate(child: SizedBox()).askPin,
          same(showParentalPinDialog));
      await pumpAt(
        tester,
        GroupListScreen(service: beto.service, askPin: (_) async => allow),
        tv ? tv960 : phone390,
      );
      await wait(tester);
      expect(find.text('La lista del grupo está protegida por el PIN parental.'),
          findsOneWidget);
      expect(find.text('Matrix'), findsNothing);
      expect(find.textContaining('No está en tu proveedor'), findsNothing);
      expect(find.text('Introducir el PIN'), findsOneWidget);
      expect(find.text('Volver'), findsOneWidget);

      allow = true;
      if (tv) {
        await press(tester, kOk);
      } else {
        await tester.tap(find.text('Introducir el PIN'));
        await wait(tester);
      }
      expect(find.text('Matrix'), findsOneWidget);
      expect(find.text('No está en tu proveedor (2)'), findsOneWidget);
    });
  }

  groupTest('TV: con el PIN cerrado, lo que no está en mi catálogo no se '
      'nombra ni se puede buscar; lo mío sí', (tester) async {
    await world(tester, pin: true);
    // La puerta ya se pasó (o el periodo de gracia venció con la pantalla
    // abierta): aun así, el PIN está cerrado.
    await pumpAt(
      tester,
      GroupListScreen(service: beto.service, askPin: (_) async => true),
      tv960,
    );
    await wait(tester);
    expect(find.text('Matrix'), findsOneWidget);
    expect(focusedKey(), 'f:grp:lista:movie|603');
    await press(tester, kDown);
    expect(focusedKey(), 'f:grp:lista:faltan');
    await press(tester, kOk);
    expect(find.text('Forrest Gump'), findsNothing);
    expect(find.text('El club de la lucha'), findsNothing);
    expect(find.text('Un título que no está en tu lista'), findsNWidgets(2));
    expect(find.textContaining('1999'), findsOneWidget,
        reason: 'solo el año de la que sí tengo');

    // Sus acciones: marcar y quitar, sin nombre y sin «Buscar».
    await press(tester, kDown);
    await press(tester, kOk);
    expect(find.byKey(const ValueKey('f:grp:titulo:vista')), findsOneWidget);
    expect(find.byKey(const ValueKey('f:grp:titulo:buscar')), findsNothing);
    expect(find.text('Forrest Gump'), findsNothing);
    expect(find.text('El club de la lucha'), findsNothing);
    expect(focusedKey(), 'f:grp:titulo:vista');
  });

  groupTest('TV: en la actividad de otra persona, igual: sin nombre, y el '
      'panel se cierra con el mando', (tester) async {
    await world(tester, pin: true);
    await pumpAt(
      tester,
      GroupMemberActivityScreen(
          service: beto.service, memberId: beto.idOf(ana)),
      tv960,
    );
    await wait(tester);
    expect(find.textContaining('Solo de Ana'), findsNothing);
    expect(find.text('Un título que no está en tu lista'), findsOneWidget);
    expect(find.textContaining('2001'), findsNothing);
    await press(tester, kOk);
    expect(find.byKey(const ValueKey('f:grp:act:buscar')), findsNothing);
    expect(focusedKey(), 'f:grp:act:cerrar');
    await press(tester, kOk);
    expect(find.byKey(const ValueKey('f:grp:act:cerrar')), findsNothing);
    expect(focusedKey(), 'f:grp:act:m:4242');
  });

  groupTest('si el PIN se cierra con la lista abierta (vence la gracia o '
      'alguien bloquea), lo que no tengo deja de nombrarse sin salir',
      (tester) async {
    await world(tester);
    // PIN puesto y recién dado.
    await tester.runAsync(() async {
      await ParentalService.instance.setPin('4821');
      expect(await ParentalService.instance.verifyPin('4821'), isTrue);
    });
    expect(ParentalService.instance.isUnlocked, isTrue);
    await pumpAt(
      tester,
      GroupListScreen(service: beto.service, askPin: (_) async => true),
      tv960,
    );
    await wait(tester);
    await press(tester, kDown);
    await press(tester, kOk);
    expect(find.text('Forrest Gump'), findsOneWidget);
    expect(find.text('Un título que no está en tu lista'), findsNothing);

    ParentalService.instance.relock();
    await tester.pump(const Duration(seconds: 6));
    await wait(tester);
    expect(find.text('Forrest Gump'), findsNothing);
    expect(find.text('El club de la lucha'), findsNothing);
    expect(find.text('Un título que no está en tu lista'), findsNWidgets(2));
    expect(find.text('Matrix'), findsOneWidget);
    expect(focusedKey(), isNotNull);
  });

  groupTest('sin PIN puesto, los títulos que no tengo se nombran como '
      'siempre', (tester) async {
    await world(tester);
    await pumpAt(
      tester,
      GroupMemberActivityScreen(
          service: beto.service, memberId: beto.idOf(ana)),
      tv960,
    );
    await wait(tester);
    expect(find.textContaining('Solo de Ana'), findsOneWidget);
    await press(tester, kOk);
    expect(find.byKey(const ValueKey('f:grp:act:buscar')), findsOneWidget);
  });
}
