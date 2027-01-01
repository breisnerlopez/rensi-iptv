// Los avisos «Recibido de…» y «Ahora se ve en…»: no toman el foco, duran 10 s,
// se leen en voz alta y su acción se hace una sola vez.
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/widgets/cast/handoff_notice.dart';
import 'package:rensi_iptv/widgets/cast/handoff_sheet.dart';

import '../../design/design_harness.dart';

const _under = ValueKey('debajo');
const _bar = ValueKey('enviar:aviso');

void main() {
  setUpAll(loadDesignFonts);

  late int pressedUnder;
  late int undone;
  late AppHandoffNotices notices;

  Future<void> mount(
    WidgetTester tester, {
    Size surface = tvSurface,
    Locale locale = const Locale('es'),
    bool reader = false,
    double textScale = 1,
  }) async {
    pressedUnder = 0;
    undone = 0;
    final overlayKey = GlobalKey();
    notices = AppHandoffNotices(
      overlay: () => Overlay.of(overlayKey.currentContext!, rootOverlay: true),
      actionFor: const Duration(minutes: 2),
    );
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    if (reader) {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(accessibleNavigation: true);
      addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    }
    await pumpDesign(
      tester,
      Center(
        key: overlayKey,
        child: ElevatedButton(
          key: _under,
          autofocus: true,
          onPressed: () => pressedUnder++,
          child: const Text('lo que había'),
        ),
      ),
      surface: surface,
      locale: locale,
    );
  }

  void receive({String title = 'Dune', bool live = false}) => notices.received(
      from: 'Salón', title: title, live: live, undo: () async => undone++);

  testWidgets('«Recibido de Salón: Dune»: no toma el foco y un OK que iba a '
      'otra cosa llega a esa otra cosa, no a «Deshacer»', (tester) async {
    await mount(tester);
    final before = FocusManager.instance.primaryFocus;
    receive();
    await tester.pump();
    expect(find.text('Recibido de ${handoffName('Salón')}: Dune'),
        findsOneWidget);
    expect(find.text('Para deshacer, mantén pulsado OK.'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus, same(before));
    await press(tester, LogicalKeyboardKey.select);
    expect(pressedUnder, 1);
    expect(undone, 0);
    // Ni con la cruceta se entra en el aviso.
    for (final key in [
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowLeft,
    ]) {
      await press(tester, key);
      await press(tester, LogicalKeyboardKey.select);
    }
    expect(undone, 0);
    notices.clear();
  });

  testWidgets('dura 10 s y se va solo; su acción sigue disponible en las '
      'opciones del reproductor y se hace una sola vez', (tester) async {
    await mount(tester);
    receive();
    await tester.pump();
    await tester.pump(const Duration(seconds: 9));
    expect(find.byKey(_bar), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.byKey(_bar), findsNothing);
    final pending = notices.pending.value!;
    expect(pending.kind, HandoffPendingKind.undo);
    expect(pending.device, 'Salón');
    await notices.run(pending);
    await notices.run(pending);
    expect(undone, 1);
    expect(notices.pending.value, isNull);
  });

  testWidgets('la acción caduca: pasado su plazo ya no se ofrece',
      (tester) async {
    await mount(tester);
    receive();
    await tester.pump();
    final pending = notices.pending.value!;
    await tester.pump(const Duration(minutes: 2, seconds: 1));
    expect(notices.pending.value, isNull);
    await notices.run(pending);
    expect(undone, 0);
  });

  testWidgets('con lector de pantalla no caduca solo, y se lee entero',
      (tester) async {
    final handle = tester.ensureSemantics();
    await mount(tester, reader: true);
    receive(live: true);
    await tester.pump();
    await tester.pump(const Duration(seconds: 60));
    expect(find.byKey(_bar), findsOneWidget);
    final node = tester.getSemantics(find
        .ancestor(of: find.byKey(_bar), matching: find.byType(Semantics))
        .first);
    expect(node.hasFlag(SemanticsFlag.isLiveRegion), isTrue);
    expect(node.label, contains('Recibido de'));
    expect(node.label, contains('Dune'));
    expect(node.label, contains('En directo: empieza desde ahora'));
    expect(node.label, contains('mantén pulsado OK'));
    notices.clear();
    await tester.pump();
    expect(find.byKey(_bar), findsNothing);
    handle.dispose();
  });

  testWidgets('en el teléfono «Deshacer» se toca', (tester) async {
    await mount(tester, surface: phoneSurface);
    receive();
    await tester.pump();
    expect(find.text('Para deshacer, mantén pulsado OK.'), findsNothing);
    await tester.tap(find.text('Deshacer'));
    await tester.pump();
    expect(undone, 1);
    expect(find.byKey(_bar), findsNothing);
  });

  testWidgets('«Ahora se ve en Dormitorio. Aquí se ha parado.» con cómo '
      'seguir aquí; un aviso nuevo sustituye al anterior', (tester) async {
    await mount(tester);
    receive();
    await tester.pump();
    var kept = 0;
    notices.movedAway(
        to: 'Dormitorio', title: 'Dune', keepHere: () async => kept++);
    await tester.pump();
    expect(find.byKey(_bar), findsOneWidget);
    expect(
        find.text(
            'Ahora se ve en ${handoffName('Dormitorio')}. Aquí se ha parado.'),
        findsOneWidget);
    expect(find.text('Para seguir aquí, elige «Traer aquí» en el menú.'),
        findsOneWidget);
    expect(notices.pending.value!.kind, HandoffPendingKind.keepHere);
    // Sin aparatos conocidos con ese nombre, se reabre aquí.
    HandoffTargets.reset();
    HandoffTargets.reader = () async => [];
    addTearDown(HandoffTargets.reset);
    await notices.run(notices.pending.value!);
    expect(kept, 1);
    expect(undone, 0);
  });

  testWidgets('PIN pedido aquí por un envío: se dice, sin acción',
      (tester) async {
    await mount(tester);
    notices.pinAsked(from: 'Salón', title: 'Dune');
    await tester.pump();
    expect(find.text('Escribe aquí el PIN para verlo.'), findsOneWidget);
    expect(notices.pending.value, isNull);
    notices.clear();
  });

  for (final lang in ['de', 'ru', 'ar']) {
    testWidgets('$lang · ×1,3: el aviso no se desborda', (tester) async {
      await mount(tester, locale: Locale(lang), textScale: 1.3);
      notices.received(
          from: 'Dormitorio de invitados',
          title: 'El señor de los anillos: La comunidad del anillo',
          live: true,
          undo: () async {});
      await tester.pump();
      expect(tester.takeException(), isNull);
      notices.movedAway(
          to: 'Dormitorio de invitados',
          title: 'El señor de los anillos: La comunidad del anillo',
          keepHere: () async {});
      await tester.pump();
      expect(tester.takeException(), isNull);
      notices.clear();
    });
  }
}
