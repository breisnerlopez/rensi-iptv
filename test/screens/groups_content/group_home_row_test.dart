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

  /// Las tarjetas de «De tu grupo»: las únicas del Inicio con «Lo recomienda…»
  /// (el mismo título puede estar además en «Películas recientes»).
  List<RensiPosterCard> groupCards(WidgetTester tester) => [
        for (final c in tester
            .widgetList<RensiPosterCard>(find.byType(RensiPosterCard)))
          if (c.badge?.startsWith('Lo recomienda') ?? false) c,
      ];

  /// El foco está en una carátula de «De tu grupo».
  bool onGroupCard() {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return false;
    var card = context.findAncestorWidgetOfExactType<RensiPosterCard>();
    void look(Element e) {
      if (card != null) return;
      final w = e.widget;
      if (w is RensiPosterCard) {
        card = w;
      } else {
        e.visitChildElements(look);
      }
    }

    if (card == null) (context as Element).visitChildElements(look);
    return card?.badge?.startsWith('Lo recomienda') ?? false;
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey k) async {
    await key(tester, k);
    await wait(tester);
  }

  groupTest('nace apagada: sin servicio inyectado no hay fila',
      (tester) async {
    await world(tester, attach: false);
    await home(tester);
    expect(find.text('De tu grupo'), findsNothing);
    expect(find.byType(GroupShelfTile), findsNothing);
    expect(tester.takeException(), isNull);
  });

  groupTest('TV: solo lo que está en MI proveedor, con quién lo recomienda; '
      'lo demás, contado', (tester) async {
    await world(tester);
    await home(tester);

    expect(find.text('De tu grupo'), findsOneWidget);
    final cards = groupCards(tester);
    expect([for (final c in cards) c.title], ['The Matrix']);
    expect(cards.single.badge, 'Lo recomienda Ana');
    expect(find.text('Forrest Gump'), findsNothing);
    expect(find.text('No está en tu proveedor (1)'), findsOneWidget);

    // Con el mando se llega a la fila, y el foco cae en su primera carátula.
    for (var i = 0; i < 6 && !onGroupCard(); i++) {
      await press(tester, kUp);
    }
    expect(onGroupCard(), isTrue);
    expect(focusedKey(), 'f:home:vod:b-77');
    await press(tester, kOk);
    expect(opened.single.id, 'b-77');
    expect(opened.single.url, contains('proveedor-de-Beto'));

    await press(tester, kRight);
    expect(focusedKey(), 'f:home:grupo:lista');
    await press(tester, kOk);
    expect(find.byType(GroupListScreen), findsOneWidget);
    // Atrás devuelve el foco a la tarjeta desde la que se entró.
    await androidBack(tester);
    await wait(tester);
    expect(find.byType(GroupListScreen), findsNothing);
    expect(focusedKey(), 'f:home:grupo:lista');
    expect(tester.takeException(), isNull);
  });

  groupTest('TV: grupo sin recomendaciones: una tarjeta que lo dice y '
      'lleva a la lista, nunca una fila vacía', (tester) async {
    await world(tester, recommend: false);
    await home(tester);
    expect(find.text('De tu grupo'), findsOneWidget);
    expect(find.text('Aún no hay recomendaciones'), findsOneWidget);
    for (var i = 0; i < 6 && focusedKey() != 'f:home:grupo:lista'; i++) {
      await press(tester, kUp);
    }
    expect(focusedKey(), 'f:home:grupo:lista');
    await press(tester, kOk);
    expect(find.byType(GroupListScreen), findsOneWidget);
  });

  groupTest('la fila se rehace sola cuando llega una recomendación',
      (tester) async {
    await world(tester, recommend: false);
    await home(tester);
    expect(groupCards(tester), isEmpty);
    await tester.runAsync(() async {
      await w.use(ana);
      await ana.service.addToList(
          isShow: false, tmdb: 603, title: 'Matrix', year: 1999);
      await w.settle([ana]);
      // Llega al aparato de Beto con SU catálogo delante, como en la vida.
      await w.use(beto);
      await w.settle([beto]);
    });
    await wait(tester);
    expect(groupCards(tester), hasLength(1));
    expect(find.text('Ver toda la lista del grupo'), findsOneWidget);
  });

  groupTest('se puede ocultar desde «Personalizar Inicio»', (tester) async {
    await world(tester);
    await tester.runAsync(() => HomeLayout.decode(['-group']).save());
    await home(tester);
    expect(find.text('De tu grupo'), findsNothing);
  });

  groupTest('lo oculto en este aparato no asoma en la fila', (tester) async {
    await world(tester);
    await tester.runAsync(() => UserPreferences.setHiddenCategories(['1']));
    await home(tester);
    expect(groupCards(tester), isEmpty);
    // Ni se cuenta como «no está»: solo Forrest Gump falta de verdad.
    expect(find.text('No está en tu proveedor (1)'), findsOneWidget);
  });

  groupTest('teléfono: la fila y su tarjeta final se tocan', (tester) async {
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
    groupTest(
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
