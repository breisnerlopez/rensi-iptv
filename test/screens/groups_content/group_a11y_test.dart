import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart' show RensiListRow, RensiToast;
import 'package:rensi_iptv/redesign/home_redesign.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/groups_content/group_activity_screen.dart';
import 'package:rensi_iptv/screens/groups_content/group_list_screen.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';
import 'package:rensi_iptv/widgets/groups/group_parts.dart';
import 'package:rensi_iptv/widgets/groups/group_recommend.dart';
import 'package:rensi_iptv/widgets/groups/group_scope.dart';
import 'package:rensi_iptv/widgets/groups/group_shelf.dart';
import 'package:rensi_iptv/widgets/groups/group_status.dart';

import '../../navigation/nav_harness.dart';
import '../../widgets/groups/group_world.dart';

/// Accesibilidad de las pantallas de contenido del grupo: con la letra al
/// 130 % nada se desborda en la TV (960×540) ni en el teléfono, en español,
/// alemán, ruso y árabe (derecha a izquierda); todo lo que recibe el foco
/// tiene algo que leer; y los avisos se anuncian solos.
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
      // Apodos al tope (20) y títulos largos: el peor caso para el ancho.
      ana = await w.device('Maximiliana Fernanda');
      beto = await w.device('Bartolomé Alejandro');
      await ana.movie('a-1', 'El increíble viaje del faro perdido (1999)',
          tmdb: 603);
      await ana.series('a-s', 'Los guardianes del faro', tmdb: 1399);
      await beto.movie('b-77', 'The Lighthouse Journey [4K]', tmdb: 603);
      await beto.series('b-s', 'Los guardianes del faro', tmdb: 1399);
      await w.together(ana, [beto]);
      await w.use(ana);
      for (final (show, id, title) in [
        (false, 13, 'Una película de título larguísimo que no cabe en una línea'),
        (true, 1399, 'Los guardianes del faro'),
        (false, 603, 'El increíble viaje del faro perdido'),
      ]) {
        await ana.service
            .addToList(isShow: show, tmdb: id, title: title, year: 1999);
        w.clock.advance(const Duration(seconds: 1));
      }
      await ana.service.setMark('movie|603', GroupMark.seen);
      await ana.watch('a-1', 0.4,
          title: 'El increíble viaje del faro perdido (1999)');
      w.clock.advance(const Duration(minutes: 1));
      await ana.watch('a-s-e2', 0.5, episode: true, title: 'Episodio 2');
      await w.settle();
      await w.use(beto);
      await beto.service.setMark('movie|603', GroupMark.joining);
    });
  }

  Future<void> wait(WidgetTester tester) async {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Lo que un lector de pantalla diría del elemento enfocado.
  String spoken(WidgetTester tester) {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return '';
    final out = StringBuffer();
    bool read(SemanticsNode n) {
      final d = n.getSemanticsData();
      out.write('${d.label}${d.value}${d.hint}${d.tooltip}'.trim());
      if (out.isEmpty) n.visitChildren(read);
      return out.isEmpty;
    }

    read(tester.getSemantics(find.byElementPredicate((e) => e == context)));
    return out.toString();
  }

  /// Pinta [screen], lo recorre con el mando abriendo paneles y devuelve los
  /// desbordes y los enfocables mudos.
  Future<({Set<String> overflows, Set<String> mute, int visited})> walk(
    WidgetTester tester,
    Widget screen, {
    required Locale locale,
    Size size = tv960,
    List<LogicalKeyboardKey>? keys,
  }) async {
    final overflows = <String>{}, mute = <String>{};
    final seen = <FocusNode>{};
    final previous = FlutterError.onError;
    FlutterError.onError = (d) {
      final text = d.exceptionAsString().split('\n').first;
      if (text.contains('overflowed')) {
        overflows.add(text);
      } else if (d.library != 'image resource service') {
        previous?.call(d);
      }
    };
    final semantics = tester.ensureSemantics();
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    void visit() {
      final node = FocusManager.instance.primaryFocus;
      if (node == null || node.context == null || node is FocusScopeNode) {
        return;
      }
      if (!seen.add(node)) return;
      if (spoken(tester).isEmpty) mute.add('${focusedKey()}');
    }

    try {
      await pumpAt(tester, screen, size, locale: locale);
      await wait(tester);
      visit();
      for (final k in keys ??
          [
            kDown, kDown, kDown, kOk, kDown, kDown, kOk, //
            kDown, kDown, kDown, kDown,
          ]) {
        await tester.sendKeyEvent(k);
        await wait(tester);
        visit();
      }
    } finally {
      FlutterError.onError = previous;
      semantics.dispose();
    }
    return (overflows: overflows, mute: mute, visited: seen.length);
  }

  for (final lang in ['es', 'de', 'ru', 'ar']) {
    groupTest('Lista del grupo · TV · $lang · ×1,3', (tester) async {
      await world(tester);
      final r = await walk(
          tester, GroupListScreen(service: beto.service, onOpen: (_) {}),
          locale: Locale(lang));
      expect(r.overflows, isEmpty);
      expect(r.mute, isEmpty, reason: 'un lector de pantalla no diría nada');
      expect(r.visited, greaterThan(3));
      expect(tester.takeException(), isNull);
    });

    groupTest('Actividad · TV · $lang · ×1,3', (tester) async {
      await world(tester);
      final r = await walk(
        tester,
        GroupActivityScreen(
            service: beto.service,
            onOpen: (_) {},
            askPin: (_) async => true),
        locale: Locale(lang),
        // Entra en la actividad de la otra persona, abre un título y sigue.
        keys: [kOk, kDown, kOk, kOk, kDown, kOk, kDown, kOk, kDown],
      );
      expect(r.overflows, isEmpty);
      expect(r.mute, isEmpty, reason: 'un lector de pantalla no diría nada');
      expect(r.visited, greaterThan(3));
      expect(tester.takeException(), isNull);
    });
  }

  for (final lang in ['de', 'ar']) {
    groupTest('Lista del grupo · teléfono · $lang · ×1,3', (tester) async {
      await world(tester, tv: false);
      final r = await walk(
          tester, GroupListScreen(service: beto.service, onOpen: (_) {}),
          locale: Locale(lang), size: phone390, keys: const []);
      expect(r.overflows, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  for (final lang in ['de', 'ru', 'ar']) {
    groupTest('Inicio: fila y tarjeta final · TV · $lang · ×1,3',
        (tester) async {
      await world(tester);
      await tester.runAsync(() => UserPreferences.setSetupCardDismissed(true));
      GroupScope.attach(beto.service);
      final r = await walk(
        tester,
        Scaffold(
          body: RedesignHome(
            movieCategories: const [],
            seriesCategories: const [],
            onOpen: (_) {},
            onPlay: (_) {},
            onResume: (_) {},
            onRemove: (_) {},
          ),
        ),
        locale: Locale(lang),
        // «Hacia el final de la fila»: en árabe, a la izquierda.
        keys: [kUp, kUp, kUp, for (var i = 0; i < 4; i++) lang == 'ar' ? kLeft : kRight],
      );
      expect(find.byType(GroupShelfTile), findsOneWidget);
      expect(r.overflows, isEmpty);
      expect(r.mute, isEmpty, reason: 'un lector de pantalla no diría nada');
      expect(focusedKey(), 'f:home:grupo:lista');
      expect(tester.takeException(), isNull);
    });

    groupTest('panel de «Recomendar» · TV · $lang · ×1,3', (tester) async {
      await world(tester);
      final r = await walk(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: RensiListRow(
                key: const ValueKey('f:prueba:recomendar'),
                title: 'x',
                autofocus: true,
                onPressed: () => GroupRecommend.toggle(
                  context,
                  beto.service,
                  const GroupPick(
                      isShow: false,
                      tmdb: 4242,
                      title: 'Una película cualquiera',
                      year: 2001),
                  onOpenList: () {},
                ),
              ),
            ),
          ),
        ),
        locale: Locale(lang),
        keys: [kOk, kDown, kDown, kDown],
      );
      expect(find.byKey(const ValueKey('f:grp:rec:listo')), findsOneWidget);
      expect(focusedKey(), 'f:grp:rec:lista');
      expect(r.overflows, isEmpty);
      expect(r.mute, isEmpty, reason: 'un lector de pantalla no diría nada');
      expect(tester.takeException(), isNull);
    });
  }

  groupTest('en árabe la pantalla va de derecha a izquierda', (tester) async {
    await world(tester);
    await pumpAt(tester,
        GroupListScreen(service: beto.service, onOpen: (_) {}), tv960,
        locale: const Locale('ar'));
    await wait(tester);
    final row = find.byKey(const ValueKey('f:grp:lista:movie|603'));
    expect(Directionality.of(tester.element(row)), TextDirection.rtl);
    // La carátula, al inicio de la fila: aquí, a la derecha del texto.
    final thumb = tester.getCenter(
        find.descendant(of: row, matching: find.byType(GroupThumb)));
    expect(thumb.dx, greaterThan(tester.getCenter(row).dx));
  });

  groupTest('cada fila se lee entera: título, quién, y las marcas',
      (tester) async {
    await world(tester);
    final semantics = tester.ensureSemantics();
    await pumpAt(tester,
        GroupListScreen(service: beto.service, onOpen: (_) {}), tv960);
    await wait(tester);
    final said = spoken(tester);
    expect(said, contains('El increíble viaje del faro perdido'));
    expect(said, contains('Lo recomienda Maximiliana Fernanda'));
    expect(said, contains('Película'));
    expect(said, contains('Tú te apuntas'));
    expect(said, contains('La vio Maximiliana Fernanda'));
    semantics.dispose();
  });

  groupTest('el avance de la actividad se lee con su porcentaje escrito',
      (tester) async {
    await world(tester);
    final semantics = tester.ensureSemantics();
    await pumpAt(
        tester,
        GroupMemberActivityScreen(
            service: beto.service, memberId: beto.idOf(ana), onOpen: (_) {}),
        tv960);
    await wait(tester);
    await key(tester, kDown);
    await wait(tester);
    expect(spoken(tester), contains('40 % visto'));
    semantics.dispose();
  });

  groupTest('el aviso de estado se anuncia solo (región viva) y no se '
      'enfoca', (tester) async {
    await world(tester);
    await tester.runAsync(() async {
      w.server.offline = true;
      w.clock.advance(const Duration(hours: 3));
      await beto.sync();
    });
    final semantics = tester.ensureSemantics();
    await pumpAt(tester,
        GroupListScreen(service: beto.service, onOpen: (_) {}), tv960);
    await wait(tester);
    final banner = find.byKey(const ValueKey('grp:estado'));
    expect(banner, findsOneWidget);
    final data = tester.getSemantics(banner).getSemanticsData();
    expect(data.flagsCollection.isLiveRegion, isTrue);
    expect(data.label,
        GroupStatus.message(tester.element(banner), beto.service));
    // El foco está en la lista, no en el aviso.
    expect(focusedKey(), startsWith('f:grp:lista:'));
    semantics.dispose();
  });

  groupTest('una recomendación que llega con la lista abierta se dice en '
      'voz, con quién y qué', (tester) async {
    await world(tester);
    final said = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockDecodedMessageHandler<dynamic>(
        SystemChannels.accessibility, (m) async {
      if (m is Map && m['type'] == 'announce') {
        said.add('${(m['data'] as Map)['message']}');
      }
      return null;
    });
    addTearDown(() => messenger.setMockDecodedMessageHandler<dynamic>(
        SystemChannels.accessibility, null));
    await pumpAt(tester,
        GroupListScreen(service: beto.service, onOpen: (_) {}), tv960);
    await wait(tester);
    expect(said, isEmpty, reason: 'lo que ya estaba no se anuncia al abrir');
    await tester.runAsync(() async {
      await w.use(ana);
      await ana.service.addToList(
          isShow: false, tmdb: 98, title: 'Gladiator', year: 2000);
      await w.settle();
      await w.use(beto);
    });
    await wait(tester);
    expect(said, ['Maximiliana Fernanda recomienda «Gladiator»']);
    // Lo que recomiendo yo no me lo anuncio.
    await tester.runAsync(() => beto.service.addToList(
        isShow: false, tmdb: 99, title: 'Mía', year: 2001));
    await wait(tester);
    expect(said, hasLength(1));
  });
}
