import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/epg_entry.dart';
import 'package:rensi_iptv/screens/epg/epg_grid.dart';
import 'package:rensi_iptv/screens/epg/epg_guide_controller.dart';
import 'package:rensi_iptv/screens/epg/epg_guide_screen.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:rensi_iptv/services/epg/epg_panel.dart';

import '../../design/design_harness.dart';
import 'guide_support.dart';

/// Con un reloj que ANDA. Con uno parado, dos cargas seguidas parecen siempre
/// simultáneas y se aplazan: escondía que «Ir al canal» dejaba la guía en blanco.
void main() {
  setUpAll(loadDesignFonts);

  group('controlador', () {
    late FakeEpgStore store;
    late EpgGuideController c;
    late DateTime base;
    late Stopwatch watch;
    var panelAsked = 0;

    Future<void> wait(int ms) =>
        Future<void>.delayed(Duration(milliseconds: ms));

    /// Filas a la vista que siguen sin saber qué se emite.
    List<String> blank([int ahead = 0]) {
      final v = c.viewStart.value.toInt();
      return [
        for (final ch in c.channels.skip(c.topRow).take(c.rows))
          if (c.cells(ch, v, v + c.span + ahead).any((x) => x.loading)) ch.id,
      ];
    }

    setUp(() async {
      await setUpGuide();
      store = FakeEpgStore();
      base = guideNow;
      watch = Stopwatch()..start();
      panelAsked = 0;
      c = EpgGuideController(
        playlist: guidePlaylist,
        database: guideDb,
        store: store,
        panel: EpgPanel(guidePlaylist, short: (_) async {
          panelAsked++;
          return <EpgEntry>[];
        }),
        clock: () => base.add(watch.elapsed),
      );
      c.setMetrics(span: 8700, rows: 8);
      await c.load();
      await wait(250);
    });
    tearDown(() async {
      c.dispose();
      await tearDownGuide();
    });

    test('saltar a un canal lejano carga sus filas', () async {
      c.focusAt(249);
      await wait(400);
      expect(blank(), isEmpty);
      expect(c.focusedCell!.programme!.title, 'P250-20');
      c.forward();
      await wait(200);
      c.focusAt(100);
      await wait(400);
      expect(blank(), isEmpty);
      c.moveRows(c.rows);
      await wait(200);
      c.moveRows(c.rows);
      await wait(400);
      expect(blank(), isEmpty);
      expect(c.show('200', epgSeconds(DateTime(2026, 8, 18, 14, 20))), isTrue);
      await wait(400);
      expect(blank(), isEmpty);
      expect(c.focusedCell!.programme!.title, 'P200-14');
    });

    test('al cambiar la media hora, el foco no se queda detrás', () {
      c.forward();
      c.backward(); // el cursor ya no está exactamente en «ahora»
      base = base.add(const Duration(minutes: 55));
      c.refreshClock();
      expect(c.focusedCell!.end, greaterThan(c.viewStart.value));
      expect(c.focusedCell!.programme!.title, 'P1-21');
      expect(c.isHome, isTrue);
    });

    test('un fallo pasajero se reintenta y no molesta al panel', () async {
      final before = panelAsked;
      store.fail = true;
      c.focusAt(100);
      await wait(400);
      expect(blank(), isEmpty, reason: 'ni cargando para siempre');
      expect(c.isUnlinked(c.focusedChannel!), isFalse);
      store.fail = false;
      await wait(1600); // reintenta solo, sin tocar una tecla
      expect(c.focusedCell!.programme!.title, 'P101-20');
      expect(panelAsked - before, lessThanOrEqualTo(2),
          reason: 'solo los múltiplos de 7, que de verdad no tienen guía');
    });

    test('cargas solapadas con la base lenta no dejan filas cargando',
        () async {
      const block = 43200;
      final edge = (c.now.value ~/ block + 5) * block;
      await wait(300);
      store.delay = const Duration(milliseconds: 200);
      c.goTo(edge - 10800 - 8700 - 600);
      await wait(20);
      c.goTo(c.viewStart.value.toInt() + 3600);
      c.moveRows(8);
      await wait(1500);
      expect(blank(3 * 3600), isEmpty);
    });

    test('la respuesta de una guía ya sustituida se tira', () async {
      store.delay = const Duration(milliseconds: 150);
      c.focusAt(150);
      await wait(20);
      store.empty = true;
      store.changed(); // la que está en vuelo aún trae la antigua
      store.delay = Duration.zero;
      await wait(500);
      expect(c.isUnlinked(c.focusedChannel!), isTrue);
    });
  });

  group('móvil', () {
    testWidgets('la lista no se mueve sola: ni el reloj ni «Ahora»',
        (tester) async {
      await tester.runAsync(setUpGuide);
      addTearDown(() => tester.runAsync(tearDownGuide));
      addTearDown(() => tester.pumpWidget(const SizedBox()));
      var clock = guideNow;
      Future<void> settle() async {
        for (var i = 0; i < 6; i++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)));
          clock = clock.add(const Duration(milliseconds: 120));
          await tester.pump(const Duration(milliseconds: 120));
        }
      }

      await pumpDesign(
          tester,
          EpgGuideScreen(
              store: FakeEpgStore(), clock: () => clock, tune: (_, __) {}),
          surface: phoneSurface,
          raw: true);
      await settle();
      final list = find.descendant(
          of: find.byType(EpgGrid), matching: find.byType(ListView));
      double offset() => tester.widget<ListView>(list).controller!.offset;
      await tester.drag(list, const Offset(0, -500));
      await settle();
      await tester.drag(list, const Offset(0, -500));
      await settle();
      final before = offset();
      expect(before, greaterThan(500));
      for (final minutes in [0, 25]) {
        clock = clock.add(Duration(minutes: minutes, seconds: 20));
        await tester.pump(const Duration(seconds: 20));
        await settle();
        expect(offset(), before);
      }
      await tester.tap(find.text('Ahora'));
      await settle();
      expect(offset(), before);
      // Tocar una celda tampoco la recoloca.
      await tester.tapAt(tester.getTopLeft(list) + const Offset(200, 20));
      await settle();
      expect(offset(), before);
      // Lo que cambia el alto de la rejilla (aviso de «Actualizando…»), igual.
      await tester.binding.handlePopRoute();
      await settle();
      tester.view.physicalSize = const Size(390, 780) * 2;
      await settle();
      expect(offset(), before);
    });
  });

  testWidgets('TV: «Ir al canal» pinta las filas de destino', (tester) async {
    await tester.runAsync(setUpGuide);
    addTearDown(() => tester.runAsync(tearDownGuide));
    addTearDown(() => tester.pumpWidget(const SizedBox()));
    final watch = Stopwatch()..start();
    await pumpDesign(
        tester,
        EpgGuideScreen(
            store: FakeEpgStore(),
            clock: () => guideNow.add(watch.elapsed),
            tune: (_, __) {}),
        raw: true);
    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump(const Duration(milliseconds: 120));
      }
    }

    await settle();
    for (final k in [
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit5,
      LogicalKeyboardKey.digit0,
    ]) {
      await press(tester, k);
    }
    await press(tester, LogicalKeyboardKey.select);
    await settle();
    final c = tester.widget<EpgGrid>(find.byType(EpgGrid)).controller;
    final v = c.viewStart.value.toInt();
    expect(c.focusedChannel!.name, 'Canal 250');
    for (final ch in c.channels.skip(c.topRow).take(c.rows)) {
      expect(c.cells(ch, v, v + c.span).any((x) => x.loading), isFalse,
          reason: ch.name);
    }
    expect(find.text('P250-20'), findsOneWidget);
  });
}
