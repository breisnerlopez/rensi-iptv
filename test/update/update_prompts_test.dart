import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/update/app_version.dart';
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

  /// Arranca con [installed] instalada y [published] en GitHub; pasan los 12 s.
  Future<FakeReleases> startWith(
    WidgetTester tester, {
    required String installed,
    required String published,
  }) async {
    await UserPreferences.setUpdateCheck('daily');
    final fake = FakeReleases()..add(published);
    final updater = UpdateController(
      client: fake.client,
      directory: () async => Directory.systemTemp,
      installed: () async => InstalledApp(
        packageName: 'info.breisner.rensi.iptv',
        version: AppVersion.tryParse(installed)!,
        versionCode: 1071,
      ),
      supported: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: appNavigatorKey,
        locale: const Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Text('Inicio'),
      ),
    );
    await UpdatePrompts.start(controller: updater);
    await tester.pump(const Duration(seconds: 13));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    return fake;
  }

  Future<void> close(WidgetTester tester) async {
    UpdatePrompts.stop();
    RensiToast.hide();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('con una versión nueva, el aviso SE VE', (tester) async {
    final fake = await startWith(
      tester,
      installed: '2.23.0',
      published: 'v2.24.0',
    );
    expect(fake.requests, isNotEmpty);
    expect(find.text('Versión nueva: 2.24.0'), findsOneWidget);
    expect(find.byType(UpdateScreen), findsNothing, reason: 'solo avisa');
    await close(tester);
  });

  testWidgets('sin versión nueva, nada', (tester) async {
    final fake = await startWith(
      tester,
      installed: '2.24.0',
      published: 'v2.24.0',
    );
    expect(fake.requests, isNotEmpty, reason: 'ha llegado a mirar');
    expect(find.textContaining('Versión nueva'), findsNothing);
    await close(tester);
  });

  testWidgets('con un enlace de actualización, sí', (tester) async {
    expect(await opensUpdates(tester, 'rensi://update?tag=v9.9.9'), isTrue);
  });
}
