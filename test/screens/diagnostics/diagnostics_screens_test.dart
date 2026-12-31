import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/diagnostico_sections.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rensi_iptv/diagnostics/diagnostic_log.dart';
import 'package:rensi_iptv/diagnostics/diagnostics_boot.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/diagnostics/diagnostics_screen.dart';
import 'package:rensi_iptv/screens/diagnostics/safe_mode_screen.dart';
import 'package:rensi_iptv/screens/help/help_screen.dart';
import 'package:rensi_iptv/update/app_version.dart';
import 'package:rensi_iptv/update/update_controller.dart';
import 'package:rensi_iptv/update/update_screen.dart';

import '../../diagnostics/diagnostic_report_test.dart' show deviceFixture;
import '../../integration/harness.dart';
import '../../update/fake_releases.dart';
import '../onboarding/support.dart';

void main() {
  late FakeSystem system;
  setUpAll(loadFonts);
  setUp(() async {
    await setUpHarness();
    system = FakeSystem()..device = deviceFixture;
    DiagnosticLog.instance.clear();
  });
  tearDown(() {
    system.dispose();
    return tearDownHarness();
  });

  group('Diagnóstico en TV', () {
    testWidgets('el índice cambia el contenido; dentro se baja; ATRÁS vuelve', (
      tester,
    ) async {
      await pumpOn(tester, const DiagnosticsScreen(), tv: true);
      await real(tester);
      expect(focusKey(), 'seccion:summary');
      expect(find.text('Hisense · Smart TV'), findsOneWidget);
      await down(tester);
      expect(focusKey(), 'seccion:device');
      expect(find.text('merak · mt5896'), findsOneWidget);

      await right(tester);
      expect(focusKey(), isNull, reason: 'dentro del contenido');
      for (var i = 0; i < 12; i++) {
        await down(tester);
        expectFocusVisible(tester);
      }
      // Bajar del todo no salta al índice.
      expect(focusKey(), isNull);
      // OK enseña el dato entero y ATRÁS lo cierra.
      await ok(tester);
      expect(find.text('Cerrar'), findsOneWidget);
      await systemBack(tester);
      await systemBack(tester);
      expect(focusKey(), 'seccion:device');
      expect(tester.takeException(), isNull);
    });

    testWidgets('IZQUIERDA vuelve a la sección de la que se vino', (
      tester,
    ) async {
      await pumpOn(tester, const DiagnosticsScreen(initial: 'video'), tv: true);
      await real(tester);
      expect(focusKey(), 'seccion:video');
      await ok(tester);
      await down(tester, times: 9);
      expect(focusKey(), isNull);
      await left(tester);
      expect(focusKey(), 'seccion:video');
    });

    testWidgets('red: sin listas lo dice en vez de fallar', (tester) async {
      await pumpOn(
        tester,
        const DiagnosticsScreen(initial: 'network'),
        tv: true,
      );
      await real(tester);
      await right(tester);
      expect(focusKey(), 'dia:velocidad');
      await ok(tester);
      await real(tester);
      expect(find.text('Añade una lista para poder probar'), findsOneWidget);
      expect(focusKey(), 'dia:velocidad');
    });

    testWidgets('registro: errores, todo y borrar', (tester) async {
      DiagnosticLog.instance
        ..error('player', 'no se pudo abrir')
        ..info('app', 'arranque');
      await pumpOn(tester, const DiagnosticsScreen(initial: 'log'), tv: true);
      await real(tester);
      expect(find.text('no se pudo abrir'), findsOneWidget);
      expect(find.text('arranque'), findsNothing);
      await right(tester);
      expect(focusKey(), 'registro:errores');
      await right(tester);
      await ok(tester);
      expect(find.text('arranque'), findsOneWidget);
      await right(tester);
      expect(focusKey(), 'registro:borrar');
      await ok(tester);
      expect(focusedLabel(), 'Cancelar', reason: 'lo seguro, primero');
      await right(tester);
      await ok(tester);
      expect(DiagnosticLog.instance.entries, isEmpty);
      // Un error apuntado con el visor abierto aparece solo.
      DiagnosticLog.instance.error('x', 'otro fallo');
      await tester.pump();
      expect(find.text('otro fallo'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('exportar: archivo, y QR de GitHub', (tester) async {
      Map<Object?, Object?>? saved;
      FakeSystem.messenger.setMockMethodCallHandler(FakeSystem.channel, (
        call,
      ) async {
        if (call.method == 'saveReport') {
          saved = call.arguments as Map<Object?, Object?>;
          return 'Download/informe.txt';
        }
        return switch (call.method) {
          'exportTargets' => system.targets,
          'deviceReport' => deviceFixture,
          _ => null,
        };
      });
      DiagnosticLog.instance.error(
        'player',
        'http://h.example/live/usuario/clave/1.ts',
      );
      await pumpOn(
        tester,
        const DiagnosticsScreen(initial: 'export'),
        tv: true,
      );
      await real(tester);
      await right(tester);
      expect(focusKey(), 'exportar:telefono');
      await down(tester);
      expect(focusKey(), 'exportar:archivo');
      await ok(tester);
      expect(find.text('Download/informe.txt'), findsOneWidget);
      final text = utf8.decode(saved!['bytes']! as Uint8List);
      expect(text, contains('mt5896'));
      expect(text, isNot(contains('h.example')));
      expect(text, isNot(contains('clave/')));
      await systemBack(tester);
      await down(tester);
      expect(focusKey(), 'exportar:github');
      await ok(tester);
      final qr = tester.getSize(find.byType(RensiQr));
      expect(qr.width * 2, greaterThanOrEqualTo(320), reason: 'px en pantalla');
      expect(tester.takeException(), isNull);
      await systemBack(tester);
      expect(focusKey(), 'exportar:github');
    });
  });

  testWidgets('Diagnóstico en móvil: lista de secciones que se abren', (
    tester,
  ) async {
    await setUpHarness(tv: false);
    system = FakeSystem()..device = deviceFixture;
    await pumpOn(tester, const DiagnosticsScreen(), tv: false);
    await real(tester);
    await tester.tap(find.text('Vídeo y sonido'));
    await settle(tester);
    expect(find.text('HDR10 · HLG'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await systemBack(tester);
    await tester.tap(find.text('Sacar el informe'));
    await settle(tester);
    expect(find.text('Compartir'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('Actualizaciones', () {
    late FakeReleases releases;
    late Directory dir;
    setUp(() {
      releases = FakeReleases()
        ..add('v2.24.0', notes: '### Nuevo\n- Todo **mejor**');
      dir = Directory.systemTemp.createTempSync('rensi_us');
    });
    UpdateController make() => UpdateController(
      client: releases.client,
      directory: () async => dir,
      installed: () async => InstalledApp(
        packageName: 'info.breisner.rensi.iptv',
        version: AppVersion.tryParse('2.23.0')!,
        versionCode: 2071,
      ),
      supported: true,
    );

    testWidgets(
      'buscar, descargar e instalar sin soltar el foco',
      (tester) async {
        final u = make();
        await pumpOn(tester, UpdateScreen(controller: u), tv: true);
        await real(tester);
        expect(find.textContaining('2.24.0'), findsOneWidget);
        expect(find.text('• Todo mejor'), findsNothing);
        expect(find.textContaining('Todo mejor'), findsOneWidget);
        expect(focusKey(), 'actualizar:principal');
        expect(focusedLabel(), 'Descargar');
        await tester.runAsync(() async {
          await tester.sendKeyEvent(LogicalKeyboardKey.select);
          while (u.stage != UpdateStage.ready) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
        });
        await settle(tester);
        expect(focusKey(), 'actualizar:principal');
        expect(focusedLabel(), 'Instalar');
        system.canInstall = false;
        await ok(tester);
        expect(focusedLabel(), 'Permitir instalar');
        await ok(tester);
        expect(system.calls, contains('openInstallPermission'));
        expect(tester.takeException(), isNull);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    testWidgets('al volver con el permiso dado, sigue sola (también en modo '
        'seguro, sin avisos de arranque)', (tester) async {
      system.canInstall = false;
      final u = make();
      await tester.runAsync(() async {
        await u.check();
        await u.download();
        await u.install();
      });
      await pumpOn(tester, UpdateScreen(controller: u), tv: true);
      expect(focusedLabel(), 'Permitir instalar');
      system.canInstall = true;
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await real(tester, times: 20);
      expect(system.calls, contains('installApk'));
      expect(u.stage, UpdateStage.installing);
    });

    testWidgets('sin conexión: lo dice y reintenta', (tester) async {
      releases.offline = true;
      final u = make();
      await pumpOn(tester, UpdateScreen(controller: u), tv: true);
      await real(tester);
      expect(find.textContaining('No se llega a GitHub'), findsOneWidget);
      expect(focusedLabel(), 'Reintentar');
      releases.offline = false;
      await ok(tester);
      await real(tester);
      expect(focusedLabel(), 'Descargar');
      await right(tester);
      expect(focusKey(), 'actualizar:omitir');
      await ok(tester);
      expect(focusKey(), 'actualizar:principal', reason: 'no se pierde');
    });

    testWidgets('cada cuánto buscar', (tester) async {
      await pumpOn(tester, UpdateScreen(controller: make()), tv: true);
      await real(tester);
      for (var i = 0; i < 6 && focusKey() != 'actualizar:cada'; i++) {
        await down(tester);
      }
      expect(focusKey(), 'actualizar:cada');
      await ok(tester);
      await down(tester, times: 2);
      await ok(tester);
      expect(await UserPreferences.getUpdateCheck(), 'never');
      expect(focusKey(), 'actualizar:cada');
      expect(tester.takeException(), isNull);
    });

    testWidgets('móvil', (tester) async {
      await setUpHarness(tv: false);
      await pumpOn(tester, UpdateScreen(controller: make()), tv: false);
      await real(tester);
      expect(find.text('Descargar'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Modo seguro', () {
    testWidgets('arreglos con el mando y abrir', (tester) async {
      await UserPreferences.setLastPlaylist('p1');
      await UserPreferences.setVideoDecoder('hw_direct');
      var opened = 0;
      await pumpOn(
        tester,
        SafeModeScreen(onContinue: () => opened++),
        tv: true,
      );
      expect(focusKey(), 'seguro:abrir');
      await down(tester, times: 2);
      expect(focusKey(), 'seguro:lista');
      await ok(tester);
      expect(await UserPreferences.getLastPlaylist(), isNull);
      await down(tester);
      await ok(tester);
      expect(await UserPreferences.getVideoDecoder(), 'auto');
      await down(tester, times: 2);
      expect(focusKey(), 'seguro:informe');
      expectFocusVisible(tester);
      await up(tester, times: 5);
      expect(focusKey(), 'seguro:abrir');
      await ok(tester);
      expect(opened, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('un arranque que no llega a pintarse nunca se da por bueno', (
      tester,
    ) async {
      final flutterError = FlutterError.onError;
      final platformError = tester.binding.platformDispatcher.onError;
      final print = debugPrint;
      DiagnosticsBoot.healthyAfter = const Duration(milliseconds: 100);
      late Map<String, dynamic> hung, shown;
      await tester.runAsync(() async {
        Future<Map<String, dynamic>> state() async {
          final dir = await getApplicationSupportDirectory();
          return jsonDecode(
            File('${dir.path}/diagnostics/arranque.json').readAsStringSync(),
          );
        }

        await DiagnosticsBoot.start(onContinue: () {});
        await Future<void>.delayed(const Duration(milliseconds: 400));
        hung = await state();
        DiagnosticsBoot.firstScreen();
        await Future<void>.delayed(const Duration(milliseconds: 400));
        shown = await state();
      });
      FlutterError.onError = flutterError;
      tester.binding.platformDispatcher.onError = platformError;
      debugPrint = print;
      DiagnosticsBoot.debugReset();
      expect(hung['open'], isTrue);
      expect(shown['open'], isFalse);
    });

    testWidgets('tres arranques cortados lo abren; al seguir, la app arranca', (
      tester,
    ) async {
      final flutterError = FlutterError.onError;
      final platformError = tester.binding.platformDispatcher.onError;
      final print = debugPrint;
      var started = 0;
      late bool safe;
      Future<bool> boot() async => (await tester.runAsync(
        () => DiagnosticsBoot.start(onContinue: () => started++),
      ))!;
      for (var i = 0; i < 3; i++) {
        expect(await boot(), isFalse, reason: 'arranque ${i + 1}');
      }
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(1920, 1080);
      addTearDown(tester.view.reset);
      safe = await boot();
      FlutterError.onError = flutterError;
      tester.binding.platformDispatcher.onError = platformError;
      debugPrint = print;
      expect(safe, isTrue);
      await settle(tester);
      expect(find.byType(SafeModeScreen), findsOneWidget);
      expect(focusKey(), 'seguro:abrir');
      await ok(tester);
      expect(started, 1);
      DiagnosticsBoot.debugReset();
    });

    testWidgets('móvil', (tester) async {
      await setUpHarness(tv: false);
      await pumpOn(tester, SafeModeScreen(onContinue: () {}), tv: false);
      expect(tester.takeException(), isNull);
    });
  });

  group('Ayuda', () {
    testWidgets('se abre en su tema y se recorre entera', (tester) async {
      await pumpOn(tester, const HelpScreen(topic: HelpTopic.video), tv: true);
      expect(focusKey(), 'seccion:video');
      await right(tester);
      for (var i = 0; i < 6 && focusKey() != 'ayuda:diagnostico'; i++) {
        await down(tester);
        expectFocusVisible(tester);
      }
      expect(focusKey(), 'ayuda:diagnostico');
      await systemBack(tester);
      expect(focusKey(), 'seccion:video');
      await up(tester, times: 3);
      expect(focusKey(), 'seccion:remote');
      await right(tester);
      for (var i = 0; i < 16 && focusKey() != 'ayuda:pistas'; i++) {
        await down(tester);
      }
      expect(focusKey(), 'ayuda:pistas');
      expectFocusVisible(tester);
      await ok(tester);
      expect(await UserPreferences.getShowRemoteHints(), isFalse);
      expect(tester.takeException(), isNull);
    });

    for (final locale in AppLocalizations.supportedLocales) {
      testWidgets('sin desbordes en ${locale.languageCode}', (tester) async {
        for (final tv in [true, false]) {
          await setUpHarness(tv: tv);
          for (final topic in HelpTopic.values) {
            await pumpOn(
              tester,
              HelpScreen(key: UniqueKey(), topic: topic),
              tv: tv,
              locale: locale,
            );
            expect(tester.takeException(), isNull, reason: '$topic tv=$tv');
            if (!tv) break;
          }
        }
        await setUpHarness();
        await pumpOn(
          tester,
          SafeModeScreen(onContinue: () {}),
          tv: true,
          locale: locale,
        );
        expect(tester.takeException(), isNull);
      });
    }
  });
}
