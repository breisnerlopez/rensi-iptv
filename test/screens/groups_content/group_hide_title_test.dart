import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart' show RensiToast;
import 'package:rensi_iptv/screens/groups_content/group_activity_screen.dart';

import '../../navigation/nav_harness.dart';
import '../../widgets/groups/group_world.dart';

/// «No compartir este título», desde mi propia actividad.
void main() {
  setUpAll(loadFonts);

  late GroupWorld w;
  late GroupDevice ana, beto;

  tearDown(() async {
    RensiToast.hide();
    await w.close();
    await tearDownHarness();
  });

  Future<void> world(WidgetTester tester, {bool tv = true}) async {
    await setUpHarness(tv: tv);
    await tester.runAsync(() async {
      w = GroupWorld();
      ana = await w.device('Ana');
      beto = await w.device('Beto');
      await ana.movie('a-1', 'Matrix (1999)', tmdb: 603);
      await ana.movie('a-2', 'Solo de Ana (2001)', tmdb: 77);
      await w.together(ana, [beto]);
      await ana.watch('a-1', 0.4, title: 'Matrix (1999)');
      w.clock.advance(const Duration(minutes: 1));
      await ana.watch('a-2', 0.2, title: 'Solo de Ana (2001)');
      await w.settle();
      await w.use(ana);
    });
  }

  Future<void> wait(WidgetTester tester) async {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)));
    await settle(tester);
  }

  String me() => ana.service.members.firstWhere((m) => m.isMe).id;

  Future<void> show(WidgetTester tester, {bool tv = true}) async {
    await pumpAt(
      tester,
      GroupMemberActivityScreen(service: ana.service, memberId: me()),
      tv ? tv960 : phone390,
    );
    await wait(tester);
  }

  Future<void> tap(WidgetTester tester, String k) async {
    await tester.tap(find.byKey(ValueKey(k)));
    await wait(tester);
  }

  List<String> seenByBeto() =>
      [for (final a in beto.service.activityOf(beto.idOf(ana))) a.title];

  for (final tv in [true, false]) {
    final where = tv ? 'TV' : 'teléfono';
    groupTest('$where: ocultar un título lo saca de lo que ve el grupo, y '
        'se puede deshacer', (tester) async {
      await world(tester, tv: tv);
      expect(seenByBeto(), hasLength(2));
      await show(tester, tv: tv);
      expect(find.byKey(const ValueKey('f:grp:act:ocultos')), findsNothing);

      if (tv) {
        await key(tester, kOk);
        await wait(tester);
      } else {
        await tester.tap(find.text('Solo de Ana'));
        await wait(tester);
      }
      expect(find.text('No compartir este título'), findsOneWidget);
      expect(find.text('El grupo no ve que lo has visto ni por dónde vas'),
          findsOneWidget);
      await tap(tester, 'f:grp:act:ocultar');

      expect(ana.service.hidden, hasLength(1));
      expect(find.text('«Solo de Ana» ya no se comparte'), findsOneWidget);
      // El aviso lleva «Deshacer» al tacto; en la TV no tiene botones.
      expect(find.text('Deshacer'), tv ? findsNothing : findsOneWidget);
      // Ya no está en mi actividad; en su sitio, cuántos no comparto.
      expect(find.text('Solo de Ana'), findsNothing);
      expect(find.text('No compartes 1 título'), findsOneWidget);

      await tester.runAsync(() async {
        await w.settle();
        await w.use(ana);
      });
      expect(seenByBeto(), hasLength(1));

      if (tv) {
        // En la TV se recupera desde la fila de lo que no comparto.
        expect(find.textContaining('todos a la vez'), findsOneWidget);
        await tap(tester, 'f:grp:act:ocultos');
        await tap(tester, 'f:dialogo:1');
      } else {
        await tester.tap(find.text('Deshacer'));
        await wait(tester);
      }
      expect(ana.service.hidden, isEmpty);
      expect(find.text('Solo de Ana'), findsOneWidget);
      expect(find.byKey(const ValueKey('f:grp:act:ocultos')), findsNothing);
    });
  }

  groupTest('TV: con todo oculto queda la fila para volver a compartirlo, '
      'con confirmación y el foco en «Cancelar»', (tester) async {
    await world(tester);
    await tester.runAsync(() async {
      for (final a in ana.service.activityOf(me())) {
        await ana.service.setHidden(a.key, true);
      }
    });
    await show(tester);
    expect(find.text('No compartes 2 títulos'), findsOneWidget);
    expect(focusedKey(), 'f:grp:act:ocultos');
    await key(tester, kOk);
    await wait(tester);
    expect(find.text('¿Volver a compartir esos títulos?'), findsOneWidget);
    expect(focusedKey(), 'f:dialogo:0');
    // Cancelar no cambia nada.
    await key(tester, kOk);
    await wait(tester);
    expect(ana.service.hidden, hasLength(2));
    await key(tester, kOk);
    await wait(tester);
    await tap(tester, 'f:dialogo:1');
    expect(ana.service.hidden, isEmpty);
    expect(find.text('Vuelves a compartirlos'), findsOneWidget);
    expect(find.text('Matrix'), findsOneWidget);
  });

  groupTest('en la actividad de otra persona no se ofrece', (tester) async {
    await world(tester);
    await tester.runAsync(() => w.use(beto));
    await pumpAt(
      tester,
      GroupMemberActivityScreen(
          service: beto.service, memberId: beto.idOf(ana)),
      tv960,
    );
    await wait(tester);
    await key(tester, kOk);
    await wait(tester);
    expect(find.byKey(const ValueKey('f:grp:act:ocultar')), findsNothing);
  });
}
