import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/screens/m3u/new_m3u_playlist_screen.dart';
import 'package:rensi_iptv/screens/playlist_form_support.dart';
import 'package:rensi_iptv/screens/xtream-codes/new_xtream_code_playlist_screen.dart';

import 'harness.dart';

void main() {
  setUpAll(loadFonts);
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  testWidgets('Form M3U — navegable con mando', (tester) async {
    await pumpScreen(tester, const NewM3uPlaylistScreen());
    await shot(tester, 'form_m3u_1.png');
    debugPrint('M3U entry focus=${focusedInfo()}');
    await tab(tester);
    debugPrint('M3U after tab focus=${focusedInfo()}');
    final labels = <String?>[];
    for (var i = 0; i < 8; i++) {
      await down(tester);
      labels.add(focusedInfo());
    }
    debugPrint('M3U ↓ traversal: $labels');
    await shot(tester, 'form_m3u_2.png');
  });

  testWidgets('Form Xtream — navegable con mando', (tester) async {
    await pumpScreen(tester, const NewXtreamCodePlaylistScreen());
    await shot(tester, 'form_xtream_1.png');
    debugPrint('Xtream entry focus=${focusedInfo()}');
    await tab(tester);
    debugPrint('Xtream after tab focus=${focusedInfo()}');
    final labels = <String?>[];
    for (var i = 0; i < 10; i++) {
      await down(tester);
      labels.add(focusedInfo());
    }
    debugPrint('Xtream ↓ traversal: $labels');
    await shot(tester, 'form_xtream_2.png');
  });

  testWidgets('Form Xtream: en 960×540 los cuatro campos y Guardar caben, en '
      'cualquier idioma', (tester) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(1920, 1080);
    addTearDown(tester.view.reset);
    for (final code in ['es', 'de', 'ru', 'ar']) {
      await tester.pumpWidget(const SizedBox());
      await pumpScreen(tester, const NewXtreamCodePlaylistScreen(),
          size: null, locale: Locale(code));
      final fields = find.byType(TextFormField);
      expect(fields, findsNWidgets(4));
      expect(tester.getRect(find.byType(FilledButton).first).bottom,
          lessThanOrEqualTo(540 - 24),
          reason: code);
      for (var i = 1; i < 4; i++) {
        expect(tester.getRect(fields.at(i)).top,
            greaterThan(tester.getRect(fields.at(i - 1)).bottom));
      }
      expect(tester.takeException(), isNull);
    }
    await shot(tester, 'form_xtream_960.png');
  });

  testWidgets('Form Xtream: en el móvil el rótulo sigue encima del campo',
      (tester) async {
    await tearDownHarness();
    await setUpHarness(tv: false);
    await pumpScreen(tester, const NewXtreamCodePlaylistScreen(),
        size: phoneSize);
    final rows = find.byType(PlaylistFormField);
    expect(rows, findsNWidgets(4));
    for (var i = 0; i < 4; i++) {
      final label = find.descendant(of: rows.at(i), matching: find.byType(Text));
      final field =
          find.descendant(of: rows.at(i), matching: find.byType(TextFormField));
      expect(tester.getRect(label.first).bottom,
          lessThanOrEqualTo(tester.getRect(field).top));
    }
    expect(tester.takeException(), isNull);
  });
}
