import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/catalog/catalog_controller.dart';
import 'package:rensi_iptv/screens/catalog/catalog_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';

import '../../helpers/catalog_seed.dart';
import '../../integration/harness.dart';

/// Recorrer 17 000 títulos con la cruceta. En la TV cada paso con la tecla
/// mantenida construía 25 pósteres (60–70 ms); aquí se cuentan los widgets
/// construidos, que no dependen de la máquina.
void main() {
  setUp(() async {
    await setUpHarness(tv: true);
    CatalogFocusMemory.reset();
    await loadFonts();
    AppState.currentPlaylist = catalogPlaylist;
  });
  tearDown(() async {
    debugOnRebuildDirtyWidget = null;
    await tearDownHarness();
  });

  Future<void> open(WidgetTester t) async {
    await t.runAsync(() => harnessDb.insertVodStreams(syntheticMovies(17000)));
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await UserPreferences.setCatalogView(
      const CatalogSettings(scope: CatalogScope(CatalogScopeType.all)).encode(),
      series: false,
    );
    await pumpScreen(
      t,
      const Scaffold(body: CatalogScreen(kind: CatalogKind.movies)),
      size: null,
    );
    await settle(t);
  }

  testWidgets('mantener ABAJO no construye pósteres', (t) async {
    await open(t);
    var built = 0, cards = 0;
    debugOnRebuildDirtyWidget = (e, _) {
      built++;
      if (e.widget is RensiPosterCard) cards++;
    };
    final perStep = <int>[];
    final times = <int>[];
    await t.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await t.pump(const Duration(milliseconds: 500));
    cards = 0;
    for (var i = 0; i < 60; i++) {
      built = 0;
      await t.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      final w = Stopwatch()..start();
      await t.pump(const Duration(milliseconds: 90));
      times.add(w.elapsedMicroseconds);
      perStep.add(built);
      // Las consultas de títulos son de verdad: que lleguen.
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
    }
    expect(t.takeException(), isNull);
    final sorted = [...times]..sort();
    // ignore: avoid_print
    print(
      '[medida] widgets por paso: ${perStep.skip(1).reduce((a, b) => a > b ? a : b)} '
      'máx.; pósteres: $cards; cuadro p50 ${sorted[30] / 1000} ms, '
      'p90 ${sorted[54] / 1000} ms',
    );
    expect(cards, 0);
    // El primero monta la capa y la burbuja; los demás solo la burbuja.
    expect(perStep.skip(1), everyElement(lessThan(30)));

    await t.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await settle(t);
    expect(cards, lessThanOrEqualTo(2 * 35),
        reason: 'al soltar, una pantalla, y otra vez al llegar sus títulos');
    final focused = t.widget<RensiPosterCard>(
      find.ancestor(
        of: find.byWidgetPredicate(
          (w) => w is Focus && (w.focusNode?.hasPrimaryFocus ?? false),
        ),
        matching: find.byType(RensiPosterCard),
      ),
    );
    // 60 pasos: 11 de una fila y los demás de tres, más la primera pulsación.
    final row =
        int.parse('${(focused.key! as ValueKey).value}'.split(':').last) ~/ 7;
    expect(row, greaterThan(140));
    expect(focused.title, isNotEmpty);
  });

  testWidgets('mover el foco en la fila solo rehace los dos pósteres', (
    t,
  ) async {
    await open(t);
    var cards = 0, built = 0;
    debugOnRebuildDirtyWidget = (e, _) {
      built++;
      if (e.widget is RensiPosterCard) cards++;
    };
    for (var i = 0; i < 5; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pump(const Duration(milliseconds: 200));
    }
    // ignore: avoid_print
    print('[medida] mover el foco 5 veces: $built widgets, $cards pósteres');
    expect(cards, 0);
    expect(built, lessThan(5 * 60));
  });

  testWidgets('una fila nueva cuesta una fila', (t) async {
    await open(t);
    var cards = 0;
    debugOnRebuildDirtyWidget = (e, _) {
      if (e.widget is RensiPosterCard) cards++;
    };
    for (var i = 0; i < 5; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await settle(t);
    }
    // ignore: avoid_print
    print('[medida] bajar 5 filas: $cards pósteres');
    // 7 por fila, y otra vez los que esperaban a que llegara su página.
    expect(cards, lessThanOrEqualTo(5 * 7 * 2));
  });
}
