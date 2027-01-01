import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/diagnostics/diagnostics_boot.dart';
import 'package:rensi_iptv/diagnostics/system_bridge.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/diagnostics/diagnostics_screen.dart';
import 'package:rensi_iptv/screens/help/remote_hints.dart';
import 'package:rensi_iptv/screens/onboarding/home_notices.dart';
import 'package:rensi_iptv/screens/tmdb_onboarding_screen.dart';
import 'package:rensi_iptv/services/trakt/trakt_endpoints.dart';
import 'package:rensi_iptv/services/trakt/trakt_models.dart';
import 'package:rensi_iptv/services/trakt/trakt_store.dart';
import 'package:rensi_iptv/update/app_version.dart';
import 'package:rensi_iptv/update/update_controller.dart';

import '../../fakes/trakt_harness.dart';
import '../../integration/harness.dart';
import '../../update/fake_releases.dart';
import 'support.dart';

void main() {
  late FakeSystem system;
  late FakeReleases releases;
  setUpAll(loadFonts);
  setUp(() async {
    await setUpHarness();
    system = FakeSystem();
    releases = FakeReleases()..add('v2.24.0');
    RemoteHints.instance.reset();
  });
  tearDown(() {
    DiagnosticsBoot.crash.value = null;
    system.dispose();
    return tearDownHarness();
  });

  UpdateController updater() => UpdateController(
    client: releases.client,
    directory: () async => Directory.systemTemp.createTempSync('rensi_n'),
    installed: () async => InstalledApp(
      packageName: 'info.breisner.rensi.iptv',
      version: AppVersion.tryParse('2.23.0')!,
      versionCode: 1071,
    ),
    supported: true,
  );

  Widget home(UpdateController u) => RensiScreen(
    child: ListView(
      children: [
        HomeNotices(updater: u),
        RensiButton(label: 'Película', autofocus: true, onPressed: () {}),
      ],
    ),
  );

  testWidgets('vistos de Trakt pendientes: Descartar primero y sin enviar', (
    tester,
  ) async {
    TraktConfig.debugClientId = 'app';
    addTearDown(() => TraktConfig.debugClientId = null);
    late final TraktHarness h;
    addTearDown(() => h.service.dispose());
    await tester.runAsync(() async {
      // Dentro: sus futuros no deben depender del reloj del test.
      h = TraktHarness(db: GetIt.instance<AppDatabase>());
      await h.connect();
      h.service.store.held.addAll([
        for (final id in [603, 13])
          TraktOp(
            type: TraktOpType.history,
            target: 'm:$id',
            at: h.clock.value,
          ),
      ]);
    });
    final u = updater();
    await pumpOn(
      tester,
      tv: true,
      RensiScreen(
        child: ListView(
          children: [
            HomeNotices(updater: u, trakt: h.service),
            RensiButton(label: 'Película', autofocus: true, onPressed: () {}),
          ],
        ),
      ),
    );
    await settle(tester);
    expect(find.text('Hay 2 elementos vistos sin enviar'), findsOneWidget);
    expect(focusedLabel(), 'Película', reason: 'no roba el foco');
    await up(tester);
    expect(focusedLabel(), 'Descartar');
    await ok(tester);
    await real(tester);
    expect(find.text('Hay 2 elementos vistos sin enviar'), findsNothing);
    expect(focusedLabel(), 'Película');
    expect(h.service.heldCount, 0);
    expect(h.server.plays, isEmpty);
  });

  testWidgets('envío a Trakt apagado al actualizar: pregunta una vez', (
    tester,
  ) async {
    TraktConfig.debugClientId = 'app';
    addTearDown(() => TraktConfig.debugClientId = null);
    late final TraktHarness h;
    addTearDown(() => h.service.dispose());
    await tester.runAsync(() async {
      h = TraktHarness(db: GetIt.instance<AppDatabase>());
      await h.connect();
      await h.service
          .updateSettings(() => UserPreferences.setTraktSend(false));
      h.service.store.askSendOff = true;
    });
    await pumpOn(
      tester,
      tv: true,
      RensiScreen(
        child: ListView(
          children: [
            HomeNotices(updater: updater(), trakt: h.service),
            RensiButton(label: 'Película', autofocus: true, onPressed: () {}),
          ],
        ),
      ),
    );
    await settle(tester);
    expect(find.text('El envío a Trakt está apagado'), findsOneWidget);
    expect(focusedLabel(), 'Película', reason: 'no roba el foco');
    await up(tester);
    expect(focusedLabel(), 'Dejarlo apagado');
    await right(tester);
    await ok(tester);
    await real(tester);
    expect(find.text('El envío a Trakt está apagado'), findsNothing);
    expect(h.service.settings.send, isTrue);
  });

  testWidgets('Trakt cerró la sesión: lo dice y ofrece volver a conectar', (
    tester,
  ) async {
    TraktConfig.debugClientId = 'app';
    addTearDown(() => TraktConfig.debugClientId = null);
    late final TraktHarness h;
    addTearDown(() => h.service.dispose());
    await tester.runAsync(() async {
      h = TraktHarness(db: GetIt.instance<AppDatabase>());
      await h.connect();
      h.server.accessExpires = h.clock.value;
      h.http.refreshAnswer = (401, '');
      await h.service.syncNow();
    });
    await pumpOn(
      tester,
      tv: true,
      RensiScreen(
        child: ListView(
          children: [
            HomeNotices(updater: updater(), trakt: h.service),
            RensiButton(label: 'Película', autofocus: true, onPressed: () {}),
          ],
        ),
      ),
    );
    await settle(tester);
    expect(find.textContaining('Trakt cerró la sesión'), findsOneWidget);
    expect(focusedLabel(), 'Película', reason: 'no roba el foco');
    await up(tester);
    expect(focusedLabel(), 'Volver a conectar');
    await right(tester);
    await ok(tester);
    expect(find.textContaining('Trakt cerró la sesión'), findsNothing);
    expect(focusedLabel(), 'Película');
  });

  testWidgets('tras un cierre: avisa sin robar el foco, y se descarta', (
    tester,
  ) async {
    DiagnosticsBoot.crash.value = ExitRecord(
      reason: 4,
      time: DateTime(2026, 12, 31),
    );
    await pumpOn(tester, home(updater()), tv: true);
    expect(find.text('Rensi se cerró sin querer'), findsOneWidget);
    expect(find.text('Completa tu configuración'), findsNothing);
    expect(focusedLabel(), 'Película');
    await up(tester);
    expect(focusKey(), 'aviso:cierre:0');
    await right(tester);
    expect(focusKey(), 'aviso:cierre:1');
    await ok(tester);
    expect(find.text('Rensi se cerró sin querer'), findsNothing);
    expect(
      await UserPreferences.getCrashNoticeSeen(),
      DateTime(2026, 12, 31).millisecondsSinceEpoch,
    );
    expect(focusedLabel(), isNotNull, reason: 'el foco no se pierde');
    expect(tester.takeException(), isNull);
  });

  testWidgets('«Enviar informe» abre la exportación', (tester) async {
    DiagnosticsBoot.crash.value = ExitRecord(
      reason: 6,
      time: DateTime(2026, 12, 31),
    );
    await pumpOn(tester, home(updater()), tv: true);
    await up(tester);
    await ok(tester);
    await real(tester);
    expect(find.byType(DiagnosticsScreen), findsOneWidget);
    expect(find.text('Pasar a mi teléfono'), findsOneWidget);
  });

  test('solo avisa de cierres por fallo, y una vez', () async {
    Map<String, Object?> exit(int reason) => {'reason': reason, 'time': 1000};
    system.exits = [exit(10), exit(4)];
    expect(await DiagnosticsBoot.findNewCrash(), isNull);
    system.exits = [exit(5)];
    expect((await DiagnosticsBoot.findNewCrash())!.name, 'CRASH_NATIVE');
    await UserPreferences.setCrashNoticeSeen(1000);
    expect(await DiagnosticsBoot.findNewCrash(), isNull);
  });

  testWidgets('versión nueva: ver u omitir', (tester) async {
    final u = updater();
    await tester.runAsync(u.check);
    await pumpOn(tester, home(u), tv: true);
    expect(find.text('Versión nueva: 2.24.0'), findsOneWidget);
    await up(tester);
    await right(tester);
    expect(focusedLabel(), 'Omitir esta versión');
    await ok(tester);
    expect(find.text('Versión nueva: 2.24.0'), findsNothing);
    expect(await UserPreferences.getUpdateSkippedTag(), 'v2.24.0');
  });

  testWidgets('«Completa tu configuración» abre la tarea y se descarta', (
    tester,
  ) async {
    await pumpOn(tester, home(updater()), tv: true);
    expect(find.text('Completa tu configuración'), findsOneWidget);
    await up(tester);
    await ok(tester);
    expect(find.byType(TmdbOnboardingScreen), findsOneWidget);
    await systemBack(tester);
    await right(tester);
    await ok(tester);
    expect(find.text('Completa tu configuración'), findsNothing);
    expect(await UserPreferences.getSetupCardDismissed(), isTrue);
  });

  testWidgets('móvil: sin desbordes', (tester) async {
    await setUpHarness(tv: false);
    DiagnosticsBoot.crash.value = ExitRecord(
      reason: 4,
      time: DateTime(2026, 12, 31),
    );
    await pumpOn(tester, home(updater()), tv: false);
    expect(find.text('Rensi se cerró sin querer'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('las ayudas breves salen tres veces y no más', (tester) async {
    Widget hint(int i) => RensiScreen(
      child: RemoteHintLine(key: ValueKey(i), id: 'ok', text: 'Mantén OK'),
    );
    for (var i = 0; i < 3; i++) {
      await pumpOn(tester, hint(i), tv: true);
      expect(find.text('Mantén OK'), findsOneWidget, reason: '$i');
    }
    await pumpOn(tester, hint(3), tv: true);
    expect(find.text('Mantén OK'), findsNothing);

    await RemoteHints.instance.setEnabled(true); // «Mostrar» las reinicia.
    await pumpOn(tester, hint(4), tv: true);
    expect(find.text('Mantén OK'), findsOneWidget);
    await RemoteHints.instance.setEnabled(false);
    await pumpOn(tester, hint(5), tv: true);
    expect(find.text('Mantén OK'), findsNothing);

    final copy = await UserPreferences.exportSettings();
    expect(copy, contains('show_remote_hints'));
    expect(copy, contains('remote_hint_counts'));
  });
}
