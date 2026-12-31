import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_registry.dart';
import 'package:rensi_iptv/screens/settings/settings_screen.dart';
import 'package:rensi_iptv/services/parental_service.dart';

import 'settings_harness.dart';

const _phone = Size(390, 844);

Finder _index(SettingsCategory c) =>
    find.byKey(ValueKey('f:ajustes:indice:${c.name}'));
Finder _row(String id) => find.byKey(ValueKey('f:ajustes:$id'));

Future<void> _open(WidgetTester tester, Size size) async {
  await pumpScreen(tester, const SettingsScreen(), size: size);
  await letDataIn(tester);
}

void main() {
  setUpAll(loadFonts);
  setUp(() => setUpHarness(tv: false));
  tearDown(() async {
    ParentalService.instance.relock();
    SettingsRegistry.debugReset();
    await tearDownHarness();
  });

  testWidgets('teléfono: cada sección en su pantalla, sin desbordes',
      (tester) async {
    await seedSource(tester);
    await _open(tester, _phone);
    expect(_index(SettingsCategory.remote), findsNothing, reason: 'solo TV');
    var opened = 0;
    for (final c in SettingsCategory.values) {
      if (_index(c).evaluate().isEmpty) continue;
      opened++;
      await tester.ensureVisible(_index(c));
      await settle(tester);
      await tester.tap(_index(c));
      await settle(tester);
      expect(tester.takeException(), isNull, reason: c.name);
      expect(_index(c), findsNothing);
      await systemBack(tester);
      expect(_index(c), findsOneWidget);
    }
    expect(opened, greaterThanOrEqualTo(11));
  });

  testWidgets('teléfono: gestos, con su ayuda debajo; nada de la TV',
      (tester) async {
    await _open(tester, _phone);
    await tester.tap(_index(SettingsCategory.playback));
    await settle(tester);
    await tester.ensureVisible(_row('seek_on_double_tap'));
    await settle(tester);
    expect(find.text('Gestos táctiles'.toUpperCase()), findsOneWidget);
    await tester.tap(_row('seek_on_double_tap'));
    await settle(tester);
    expect(await UserPreferences.getSeekOnDoubleTap(), isFalse);
    await systemBack(tester);
    await tester.tap(_index(SettingsCategory.appearance));
    await settle(tester);
    expect(_row('tv_text_scale'), findsNothing);
    expect(_row('tv_overscan'), findsNothing);
  });

  testWidgets('teléfono: buscar encuentra sin tildes y se cambia ahí mismo',
      (tester) async {
    await _open(tester, _phone);
    final field = find.byKey(const ValueKey('f:ajustes:buscar'));
    await tester.enterText(field, 'subtitulos preferidos');
    await settle(tester);
    expect(_row('subtitle_track'), findsOneWidget);
    expect(_row('playback_speed'), findsNothing);
    await tester.tap(_row('subtitle_track'));
    await settle(tester);
    await tester.tap(find.text('Desactivados'));
    await settle(tester);
    expect(await UserPreferences.getSubtitleTrack(), 'off');
    await tester.enterText(field, 'zzzz');
    await settle(tester);
    expect(find.textContaining('Ningún ajuste'), findsOneWidget);
    await tester.enterText(field, '');
    await settle(tester);
    expect(_index(SettingsCategory.sources), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('número: se cambia tocando ‹ ›', (tester) async {
    await _open(tester, _phone);
    await tester.tap(_index(SettingsCategory.audioSubtitles));
    await settle(tester);
    final row = _row('subtitle_font_size');
    await tester.ensureVisible(row);
    await settle(tester);
    await tester.tap(
        find.descendant(of: row, matching: find.byType(IconButton)).last);
    await settle(tester);
    expect(await UserPreferences.getSubtitleFontSize(), 36);
  });

  testWidgets('tableta apaisada: dos paneles y se elige tocando',
      (tester) async {
    await _open(tester, const Size(880, 700));
    expect(_row('sources_manage'), findsOneWidget);
    await tester.tap(_index(SettingsCategory.playback));
    await settle(tester);
    expect(_row('playback_speed'), findsOneWidget);
    expect(_index(SettingsCategory.playback), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('texto del sistema al máximo: sin desbordes', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await seedSource(tester);
    await _open(tester, const Size(360, 640));
    for (final c in SettingsCategory.values) {
      if (_index(c).evaluate().isEmpty) continue;
      await tester.ensureVisible(_index(c));
      await settle(tester);
      await tester.tap(_index(c));
      await settle(tester);
      expect(tester.takeException(), isNull, reason: c.name);
      await systemBack(tester);
    }
  });
}
