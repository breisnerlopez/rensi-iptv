import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/update/update_controller.dart';
import 'package:rensi_iptv/update/update_prompts.dart';
import 'package:rensi_iptv/update/update_screen.dart';

import '../integration/harness.dart';
import 'fake_releases.dart';

void main() {
  late FakeSystem system;
  setUp(() async {
    // Sin comprobación periódica: aquí solo se prueban los enlaces.
    await setUpHarness(prefs: {'update_check': 'never'});
    system = FakeSystem();
  });
  tearDown(() async {
    system.dispose();
    await tearDownHarness();
  });

  /// Arranque en frío con [link] como lo que entrega Android.
  Future<bool> opensUpdates(WidgetTester tester, String? link) async {
    system.link = link;
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: appNavigatorKey,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Text('Inicio'),
      ),
    );
    await UpdatePrompts.start();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final opened = find.byType(UpdateScreen).evaluate().isNotEmpty;
    UpdatePrompts.stop();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    return opened;
  }

  testWidgets('un arranque en frío normal no abre nada', (tester) async {
    for (final link in [null, '', 'rensi://open?type=movie&id=1', '%%%']) {
      expect(await opensUpdates(tester, link), isFalse, reason: '$link');
    }
    expect(UpdateController.instance.release, isNull);
  });

  testWidgets('con un enlace de actualización, sí', (tester) async {
    expect(await opensUpdates(tester, 'rensi://update?tag=v9.9.9'), isTrue);
  });
}
