import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_registry.dart';
import 'package:rensi_iptv/screens/settings/settings_app_frame.dart';
import 'package:rensi_iptv/screens/settings/settings_screen.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/widgets/tv/tv_pin_pad.dart';

import 'settings_harness.dart';

Future<void> _type(WidgetTester tester, String digits) async {
  for (final d in digits.split('')) {
    await dpad(tester, LogicalKeyboardKey(0x30 + int.parse(d)));
  }
  final done = find.descendant(
      of: find.byType(TvPinPad), matching: find.bySemanticsLabel('Confirmar'));
  await tester.tap(done);
  // La derivación corre en un isolate: tiempo real.
  for (var i = 0; i < 60; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 20));
    if (find.byType(TvPinPad).evaluate().isEmpty ||
        find.textContaining('incorrecto').evaluate().isNotEmpty ||
        find.textContaining('Espera').evaluate().isNotEmpty) {
      break;
    }
  }
  await settle(tester);
  await letDataIn(tester);
}

void main() {
  final service = ParentalService.instance;
  setUpAll(loadFonts);
  setUp(() => setUpHarness());
  tearDown(() async {
    service
      ..relock()
      ..clock = DateTime.now;
    SettingsRegistry.debugReset();
    await tearDownHarness();
  });

  group('servicio', () {
    late DateTime now;
    setUp(() {
      now = DateTime(2026, 12, 31, 20);
      service.clock = () => now;
    });

    test('el desbloqueo caduca según la ventana elegida', () async {
      await service.setPin('1234');
      expect(service.isUnlocked, isTrue);
      now = now.add(const Duration(minutes: 29));
      expect(service.isUnlocked, isTrue);
      now = now.add(const Duration(minutes: 2));
      expect(service.isUnlocked, isFalse);

      await parentalGraceMinutes.write(0);
      expect(await service.verifyPin('1234'), isTrue);
      expect(service.isUnlocked, isFalse, reason: 'cada vez');

      await parentalGraceMinutes.write(-1);
      expect(await service.verifyPin('1234'), isTrue);
      now = now.add(const Duration(days: 3));
      expect(service.isUnlocked, isTrue, reason: 'hasta cerrar la app');
    });

    test('cinco fallos bloquean 30 s aunque el PIN sea el bueno', () async {
      await service.setPin('1234');
      service.relock();
      for (var i = 0; i < 4; i++) {
        expect(await service.verifyPin('0000'), isFalse);
        expect(await service.blockedFor(), Duration.zero);
      }
      await service.verifyPin('0000');
      expect(await service.blockedFor(), const Duration(seconds: 30));
      expect(await service.verifyPin('1234'), isFalse);
      now = now.add(const Duration(seconds: 31));
      expect(await service.verifyPin('1234'), isTrue);
      expect(await parentalFailures.read(), 0);
    });

    test('un reloj que retrocede no alarga la espera', () async {
      await parentalBlockedUntil
          .write(now.add(const Duration(days: 2)).millisecondsSinceEpoch);
      expect(await service.blockedFor(), const Duration(seconds: 30));
    });

    test('solo pide el PIN para lo elegido, y nunca sin PIN', () async {
      await parentalScopePref.write(['settings']);
      expect(await service.asksFor(ParentalScope.settings), isFalse);
      await service.setPin('1234');
      service.relock();
      expect(await service.asksFor(ParentalScope.settings), isTrue);
      expect(await service.asksFor(ParentalScope.sources), isFalse);
    });
  });

  testWidgets('sin PIN, lo que depende de él se salta', (tester) async {
    await pumpTv(tester, const SettingsScreen());
    await enterSection(tester, 'Control parental');
    expect(focusedLabel(), 'PIN');
    await down(tester);
    expect(focusedLabel(), 'PIN', reason: 'el resto está apagado');
  });

  testWidgets('proteger Ajustes: se activa, bloquea y se abre con el PIN',
      (tester) async {
    await setPin(tester, '1234', unlocked: true);
    final scope = FocusScopeNode(), rail = FocusNode();
    addTearDown(scope.dispose);
    addTearDown(rail.dispose);
    await pumpTv(tester, inShell(scope: scope, rail: rail));
    await ok(tester);
    await enterSection(tester, 'Control parental');
    await downTo(tester, 'Entrar en Ajustes');
    await ok(tester);
    await letDataIn(tester);
    expect(await parentalScopePref.read(), ['settings']);
    expect(focusedLabel(), 'Entrar en Ajustes');

    service.relock();
    await down(tester);
    expect(find.text('Ajustes está protegido'), findsNothing,
        reason: 'no se cierra a mitad de lo que se hace');
    rail.requestFocus();
    await letDataIn(tester);
    expect(find.text('Ajustes está protegido'), findsOneWidget);
    expect(focusedLabel(), 'raíl');

    await ok(tester);
    expect(focusedLabel(), 'Poner el PIN');
    await ok(tester);
    await _type(tester, '9999');
    expect(find.text('PIN incorrecto'), findsOneWidget);
    await _type(tester, '1234');
    expect(find.text('Ajustes está protegido'), findsNothing);
    expectFocused();
    expect(focusedLabel(), 'Control parental');
    expect(tester.takeException(), isNull);
  });

  testWidgets('cambiar el control parental pide el PIN; ATRÁS lo deja igual',
      (tester) async {
    await setPin(tester, '1234');
    await pumpTv(tester, const SettingsScreen());
    await enterSection(tester, 'Control parental');
    await downTo(tester, 'Cambiar listas o copias');
    await ok(tester);
    expect(find.byType(TvPinPad), findsOneWidget);
    await systemBack(tester);
    expect(await parentalScopePref.read(), isEmpty);
    expect(focusedLabel(), 'Cambiar listas o copias');
  });

  testWidgets('demasiados intentos: cuenta atrás visible', (tester) async {
    await setPin(tester, '1234');
    await tester.runAsync(() => parentalFailures.write(4));
    await pumpTv(tester, const SettingsScreen());
    await enterSection(tester, 'Control parental');
    await downTo(tester, 'Cambiar listas o copias');
    await ok(tester);
    await _type(tester, '0000');
    expect(find.textContaining('Espera'), findsOneWidget);
    await systemBack(tester);
    // Cerrar y abrir no se salta la espera.
    await ok(tester);
    await letDataIn(tester);
    expect(find.textContaining('Espera'), findsOneWidget);
    await systemBack(tester);
  });

  group('PIN al abrir Rensi', () {
    testWidgets('sin proteger, la app sale con su foco', (tester) async {
      await pumpTv(
          tester,
          SettingsAppFrame(
              child: Scaffold(
                  body: TextButton(
                      autofocus: true,
                      onPressed: () {},
                      child: const Text('app')))));
      expect(focusedLabel(), 'app');
    });

    testWidgets('protegida, no enseña nada hasta el PIN', (tester) async {
      await setPin(tester, '1234');
      await tester.runAsync(() => parentalScopePref.write(['app']));
      await pumpTv(
          tester,
          SettingsAppFrame(
              child: Scaffold(
                  body: TextButton(
                      autofocus: true,
                      onPressed: () {},
                      child: const Text('app')))));
      expect(find.text('app', skipOffstage: false), findsNothing);
      expect(find.text('Rensi está bloqueado'), findsOneWidget);
      expect(focusedLabel(), '1');
      await _type(tester, '1234');
      expect(find.text('Rensi está bloqueado'), findsNothing);
      expect(focusedLabel(), 'app');

      // Al volver de segundo plano con el plazo vencido, otra vez.
      service.relock();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await letDataIn(tester);
      expect(find.text('Rensi está bloqueado'), findsOneWidget);
      await _type(tester, '1234');
      expect(focusedLabel(), 'app');
      expect(tester.takeException(), isNull);
    });
  });
}
