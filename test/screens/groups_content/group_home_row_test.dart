import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/navigation/home/home_customize_screen.dart';
import 'package:rensi_iptv/navigation/home/home_layout.dart';
import 'package:rensi_iptv/redesign/home_redesign.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/groups_content/group_list_screen.dart';
import 'package:rensi_iptv/widgets/groups/group_scope.dart';
import 'package:rensi_iptv/widgets/groups/group_shelf.dart';

import '../../navigation/nav_harness.dart';
import '../../widgets/groups/group_world.dart';

/// La fila «De tu grupo» del Inicio REAL: solo lo que está en MI catálogo, el
/// resto contado en la tarjeta final, y nada si la función está apagada.
void main() {
  setUpAll(loadFonts);

  late GroupWorld w;
  late GroupDevice ana, beto;
  final opened = <ContentItem>[];

  tearDown(() async {
    RensiToast.hide();
    await w.close();
    await tearDownHarness();
  });

  Future<void> world(WidgetTester tester,
      {bool tv = true, bool attach = true, bool recommend = true}) async {
    await setUpHarness(tv: tv);
    opened.clear();
    await tester.runAsync(() async {
      w = GroupWorld();
      ana = await w.device('Ana');
      beto = await w.device('Beto');
      await beto.movie('b-77', 'The Matrix', tmdb: 603);
      await w.together(ana, [beto]);
      if (recommend) {
        await w.use(ana);
        await ana.service.addToList(
            isShow: false, tmdb: 13, title: 'Forrest Gump', year: 1994);
        w.clock.advance(const Duration(seconds: 1));
        await ana.service.addToList(
            isShow: false, tmdb: 603, title: 'Matrix', year: 1999);
      }
      await w.settle();
      await w.use(beto);
      await UserPreferences.setSetupCardDismissed(true);
    });
    if (attach) GroupScope.attach(beto.service);
  }

  Future<void> wait(WidgetTester tester) async {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)));
    await settle(tester);
  }

  Future<void> home(WidgetTester tester, {bool tv = true}) async {
    await pumpAt(
      tester,
      Scaffold(
        body: RedesignHome(
          movieCategories: const [],
          seriesCategories: const [],
          onOpen: (it) => opened.add(it),
          onPlay: (_) {},
          onResume: (_) {},
          onRemove: (_) {},
        ),
      ),
      tv ? tv960 : phone390,
    );
    await wait(tester);
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey k) async {
    await key(tester, k);
    await wait(tester);
  }

  testWidgets('nace apagada: sin servicio inyectado no hay fila',
      (tester) async {
    await world(tester, attach: false);
    await home(tester);
    expect(find.text('De tu grupo'), findsNothing);
    expect(find.byType(GroupShelfTile), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV: solo lo que está en MI proveedor, con quién lo recomienda; '
      'lo demás, contado', (tester) async {
    await world(tester);
    await home(tester);

    expect(find.text('De tu grupo'), findsOneWidget);
    final cards = tester
        .widgetList<RensiPosterCard>(find.byType(RensiPosterCard))
        .toList();
    expect([for (final c in cards) c.title], ['The Matrix']);
    expect(cards.single.badge, 'Lo recomienda Ana');
    expect(find.text('Forrest Gump'), findsNothing);
    expect(find.text('No está en tu proveedor (1)'), findsOneWidget);

    expect(focusedKey(), 'f:home:vod:b-77');
    await press(tester, kOk);
    expect(opened.single.id, 'b-77');
    expect(opened.single.url, contains('proveedor-de-Beto'));

    await press(tester, kRight);
    expect(focusedKey(), 'f:home:grupo:lista');
    await press(tester, kOk);
    expect(find.byType(GroupListScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV: grupo sin recomendaciones: una tarjeta que lo dice y '
      'lleva a la lista, nunca una fila vacía', (tester) async {
    await world(tester, recommend: false);
    await home(tester);
    expect(find.text('De tu grupo'), findsOneWidget);
    expect(find.text('Aún no hay recomendaciones'), findsOneWidget);
    expect(focusedKey(), 'f:home:grupo:lista');
  });

  testWidgets('la fila se rehace sola cuando llega una recomendación',
      (tester) async {
    await world(tester, recommend: false);
    await home(tester);
    expect(find.byType(RensiPosterCard), findsNothing);
    await tester.runAsync(() async {
      await w.use(ana);
      await ana.service.addToList(
          isShow: false, tmdb: 603, title: 'Matrix', year: 1999);
      await w.settle();
      await w.use(beto);
    });
    await wait(tester);
    expect(find.byType(RensiPosterCard), findsOneWidget);
    expect(find.text('Ver toda la lista del grupo'), findsOneWidget);
  });

  testWidgets('se puede ocultar desde «Personalizar Inicio»', (tester) async {
    await world(tester);
    await tester.runAsync(() => HomeLayout.decode(['-group']).save());
    await home(tester);
    expect(find.text('De tu grupo'), findsNothing);
  });

  testWidgets('lo oculto en este aparato no asoma en la fila', (tester) async {
    await world(tester);
    await tester.runAsync(() => UserPreferences.setHiddenCategories(['1']));
    await home(tester);
    expect(find.byType(RensiPosterCard), findsNothing);
    // Ni se cuenta como «no está»: solo Forrest Gump falta de verdad.
    expect(find.text('No está en tu proveedor (1)'), findsOneWidget);
  });

  testWidgets('teléfono: la fila y su tarjeta final se tocan', (tester) async {
    await world(tester, tv: false);
    await home(tester, tv: false);
    expect(find.text('De tu grupo'), findsOneWidget);
    expect(find.text('No está en tu proveedor (1)'), findsOneWidget);
    await tester.tap(find.byType(GroupShelfTile));
    await wait(tester);
    expect(find.byType(GroupListScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final group in [true, false]) {
    testWidgets(
        '«Personalizar Inicio» ${group ? 'ofrece' : 'no ofrece'} la fila '
        '${group ? 'con' : 'sin'} grupo', (tester) async {
      await world(tester, attach: group);
      await pumpAt(tester, const HomeCustomizeScreen(), tv960);
      await wait(tester);
      expect(find.text('De tu grupo'), group ? findsOneWidget : findsNothing);
      expect(find.text('Mi lista'), findsOneWidget);
    });
  }

  test('una copia de seguridad antigua no pierde ni descoloca la fila', () {
    final old = HomeLayout.decode(['popular', '-mylist', 'continue']);
    expect(old.order.toSet(), HomeBlock.values.toSet());
    expect(old.order.indexOf(HomeBlock.group),
        old.order.indexOf(HomeBlock.myList) + 1);
    expect(old.hidden, {HomeBlock.myList});
  });
}
