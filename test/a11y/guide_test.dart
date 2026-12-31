import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/screens/epg/epg_guide_screen.dart';

import '../design/design_harness.dart';
import '../screens/epg/guide_support.dart';

/// La guía de TV con la letra del sistema al 130 %. Va aparte porque necesita
/// su propia base de programas.
void main() {
  setUpAll(loadDesignFonts);

  for (final lang in ['es', 'de', 'ar']) {
    testWidgets('guía · $lang · ×1,3', (tester) async {
      await tester.runAsync(() => setUpGuide(channels: 40));
      addTearDown(() => tester.runAsync(tearDownGuide));
      addTearDown(() => tester.pumpWidget(const SizedBox()));
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      Future<void> settle() async {
        for (var i = 0; i < 6; i++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)));
          await tester.pump(const Duration(milliseconds: 120));
          expect(tester.takeException(), isNull);
        }
      }

      await pumpDesign(
        tester,
        EpgGuideScreen(
          store: FakeEpgStore(),
          clock: () => guideNow,
          tune: (_, _) {},
        ),
        raw: true,
        locale: Locale(lang),
      );
      await settle();
      final forward = lang == 'ar'
          ? LogicalKeyboardKey.arrowLeft
          : LogicalKeyboardKey.arrowRight;
      for (final key in [
        LogicalKeyboardKey.arrowDown,
        forward,
        LogicalKeyboardKey.select, // ficha del programa siguiente
      ]) {
        await tester.sendKeyEvent(key);
        await settle();
      }
      expect(find.textContaining('P2-21'), findsWidgets,
          reason: 'la ficha del programa enfocado');
    });
  }
}
