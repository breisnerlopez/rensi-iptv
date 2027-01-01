import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart' show RensiSwitchMark;
import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';
import 'package:rensi_iptv/screens/settings/settings_entry_list.dart';
import 'package:rensi_iptv/screens/playlist_screen.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_registry.dart';
import 'package:rensi_iptv/screens/settings/settings_app_frame.dart';
import 'package:rensi_iptv/screens/settings/settings_screen.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/widgets/tv/tv_pin_pad.dart';

import 'settings_harness.dart';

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

  int lit(WidgetTester tester) => tester
      .widgetList<RensiSwitchMark>(find.byType(RensiSwitchMark))
      .where((m) => m.on)
      .length;

  testWidgets('mientras se guarda el PIN la fila lo dice', (tester) async {
    await tester.runAsync(() => parentalScopePref.write(['settings']));
    await pumpTv(tester, const SettingsScreen());
    await enterSection(tester, 'Control parental');
    expect(find.text('Sin configurar'), findsOneWidget);
    // De una copia puede llegar lo elegido, pero no el PIN: no protege nada.
    expect(lit(tester), 0);
    await ok(tester);
    for (var i = 0; i < 2; i++) {
      for (var d = 1; d <= 4; d++) {
        await dpad(tester, LogicalKeyboardKey(0x30 + d));
      }
      await tester.tap(find.descendant(
          of: find.byType(TvPinPad),
          matching: find.bySemanticsLabel('Confirmar')));
      await settle(tester);
    }
    // El cálculo corre en otro isolate: con el reloj simulado sigue en marcha.
    expect(find.byType(TvPinPad), findsNothing);
    expect(find.text('Guardando…'), findsOneWidget);
    expect(find.text('Sin configurar'), findsNothing);
    await ok(tester);
    expect(find.byType(TvPinPad), findsNothing, reason: 'no se pide otro');
    for (var i = 0; i < 80 && find.text('Activado').evaluate().isEmpty; i++) {
      await letDataIn(tester);
    }
    expect(find.text('Activado'), findsOneWidget);
    expect(await service.hasPin(), isTrue);
    await tester.pump(const Duration(seconds: 10)); // el aviso de guardado
  });

  testWidgets('entrar a medio montar y crear el PIN: salen todas las filas',
      (tester) async {
    await pumpTv(tester, const SettingsScreen());
    Set<String> rows() => {
          for (final e in find
              .descendant(
                  of: find.byType(SettingsEntryList),
                  matching: find.byType(KeyedSubtree))
              .evaluate())
            if ('${e.widget.key}'.contains('f:ajustes:')) '${e.widget.key}',
        };
    for (var i = 0; i < 20 && focusedLabel() != 'Apariencia'; i++) {
      await down(tester);
    }
    while (focusedLabel() != 'Control parental') {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settle(tester);
    expect(focusedLabel(), 'PIN');
    final before = rows();
    await ok(tester);
    for (var i = 0; i < 2; i++) {
      await typePin(tester, '1234');
    }
    for (var i = 0; i < 80 && find.text('Activado').evaluate().isEmpty; i++) {
      await letDataIn(tester);
    }
    final after = rows();
    expect(after.length, greaterThanOrEqualTo(before.length));
    await downTo(tester, 'Cambiar listas o copias');
    await tester.pump(const Duration(seconds: 10)); // el aviso de guardado

    // Las mismas que al volver a entrar con todo ya quieto.
    await left(tester);
    await up(tester);
    await down(tester);
    expect(after, rows());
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
    await typePin(tester, '1234');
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
    await typePin(tester, '9999');
    expect(find.text('PIN incorrecto'), findsOneWidget);
    await typePin(tester, '1234');
    expect(find.text('Ajustes está protegido'), findsNothing);
    expectFocused();
    expect(focusedLabel(), 'Control parental');
    expect(tester.takeException(), isNull);
  });

  group('PIN dado en esta visita a «Control parental»', () {
    Future<void> toggle(WidgetTester tester, String row) async {
      await up(tester, times: 12);
      await downTo(tester, row);
      await ok(tester);
      await letDataIn(tester);
    }

    void asks(bool yes, String reason) => expect(
        find.byType(TvPinPad), yes ? findsOneWidget : findsNothing,
        reason: reason);

    /// Con el PIN ya puesto y dado una vez en la sección.
    Future<void> given(WidgetTester tester) async {
      await setPin(tester, '1234');
      await pumpTv(tester, const SettingsScreen());
      await enterSection(tester, 'Control parental');
      await toggle(tester, 'Entrar en Ajustes');
      asks(true, 'la primera vez se pide');
      await typePin(tester, '1234');
      expect(await parentalScopePref.read(), ['settings']);
    }

    testWidgets('recién creado, los interruptores no lo repiten',
        (tester) async {
      await pumpTv(tester, const SettingsScreen());
      await enterSection(tester, 'Control parental');
      await ok(tester);
      await typePin(tester, '1234');
      await typePin(tester, '1234');
      for (var i = 0; i < 80 && find.text('Activado').evaluate().isEmpty; i++) {
        await letDataIn(tester);
      }
      await toggle(tester, 'Entrar en Ajustes');
      asks(false, 'se acaba de crear');
      await toggle(tester, 'Cambiar listas o copias');
      asks(false, 'segundo interruptor');
      expect(await parentalScopePref.read(), ['settings', 'sources']);
      await toggle(tester, 'Quitar PIN');
      asks(true, 'quitarlo lo pide siempre');
      await systemBack(tester);
      await toggle(tester, 'PIN');
      asks(true, 'cambiarlo lo pide siempre');
      await systemBack(tester);
      await tester.pump(const Duration(seconds: 10)); // el aviso de guardado
      expect(tester.takeException(), isNull);
    });

    testWidgets('acaba al cambiar de sección', (tester) async {
      await given(tester);
      await toggle(tester, 'Cambiar listas o copias');
      asks(false, 'misma visita');
      await systemBack(tester);
      expect(focusedLabel(), 'Control parental');
      await up(tester);
      await settle(tester);
      await enterSection(tester, 'Control parental');
      await toggle(tester, 'Cambiar listas o copias');
      asks(true, 'otra visita');
      await systemBack(tester);
    });

    testWidgets('acaba al dejar la app, al bloquear y a los dos minutos',
        (tester) async {
      var now = DateTime(2026, 12, 31, 20);
      service.clock = () => now;
      await given(tester);

      now = now.add(const Duration(minutes: 1, seconds: 59));
      await toggle(tester, 'Cambiar listas o copias');
      asks(false, 'aún vale');
      now = now.add(const Duration(minutes: 2));
      await toggle(tester, 'Cambiar listas o copias');
      asks(true, 'sin tocar nada dos minutos');
      await typePin(tester, '1234');

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await letDataIn(tester);
      await toggle(tester, 'Cambiar listas o copias');
      asks(true, 'se dejó la app');
      await typePin(tester, '1234');

      service.relock();
      await toggle(tester, 'Cambiar listas o copias');
      asks(true, 'se bloqueó');
      await systemBack(tester);
    });

    testWidgets('salir con Inicio mientras se guarda el PIN no la abre',
        (tester) async {
      await pumpTv(tester, const SettingsScreen());
      await enterSection(tester, 'Control parental');
      await ok(tester);
      for (var i = 0; i < 2; i++) {
        for (var d = 1; d <= 4; d++) {
          await dpad(tester, LogicalKeyboardKey(0x30 + d));
        }
        await tester.tap(find.descendant(
            of: find.byType(TvPinPad),
            matching: find.bySemanticsLabel('Confirmar')));
        await settle(tester);
      }
      expect(find.text('Guardando…'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      for (var i = 0; i < 80 && find.text('Activado').evaluate().isEmpty; i++) {
        await letDataIn(tester);
      }
      expect(find.text('Activado'), findsOneWidget);
      await toggle(tester, 'Entrar en Ajustes');
      asks(true, 'quien vuelve puede ser otro');
      await systemBack(tester);
      expect(await parentalScopePref.read(), isEmpty);
      await tester.pump(const Duration(seconds: 10)); // el aviso de guardado
    });

    test('terminada o bloqueada mientras se pedía el PIN, no se abre',
        () async {
      final visit = ParentalVisit();
      var since = visit.stamp;
      visit.end();
      await visit.open(since);
      expect(visit.use(), isFalse);

      since = visit.stamp;
      service.relock();
      await visit.open(since);
      expect(visit.use(), isFalse);

      since = visit.stamp;
      final opening = visit.open(since);
      visit.end(); // mientras se lee el plazo
      await opening;
      expect(visit.use(), isFalse);

      await visit.open(visit.stamp);
      expect(visit.use(), isTrue);
    });

    testWidgets('acaba al ocultarse Ajustes detrás de otra sección',
        (tester) async {
      final shown = ValueNotifier(true);
      addTearDown(shown.dispose);
      await setPin(tester, '1234');
      await pumpTv(
          tester,
          ValueListenableBuilder(
            valueListenable: shown,
            child: const SettingsScreen(),
            builder: (_, on, child) => TickerMode(enabled: on, child: child!),
          ));
      await enterSection(tester, 'Control parental');
      await toggle(tester, 'Entrar en Ajustes');
      await typePin(tester, '1234');
      await toggle(tester, 'Cambiar listas o copias');
      asks(false, 'misma visita');

      shown.value = false;
      await tester.pump();
      shown.value = true;
      await letDataIn(tester);
      await toggle(tester, 'Cambiar listas o copias');
      asks(true, 'se fue a otra sección');
      await systemBack(tester);
    });

    testWidgets('con «pedirlo siempre» no hay visita que valga',
        (tester) async {
      await tester.runAsync(() => parentalGraceMinutes.write(0));
      await given(tester);
      await toggle(tester, 'Cambiar listas o copias');
      asks(true, 'cada vez');
      await systemBack(tester);
    });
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

  testWidgets('dentro del plazo, quitar o cambiar el PIN lo pide igualmente',
      (tester) async {
    await setPin(tester, '1234', unlocked: true);
    await tester.runAsync(() => parentalScopePref.write(['sources']));
    await seedSource(tester);
    await pumpTv(tester, const SettingsScreen());
    await enterSection(tester, 'Control parental');
    expect(service.isUnlocked, isTrue);
    for (final row in [
      'PIN',
      'Quitar PIN',
      'Categorías bloqueadas',
      'Entrar en Ajustes',
    ]) {
      await up(tester, times: 12);
      await downTo(tester, row);
      await ok(tester);
      expect(find.byType(TvPinPad), findsOneWidget, reason: row);
      await systemBack(tester);
      expect(focusedLabel(), row);
    }
    await up(tester, times: 12);
    await downTo(tester, 'Volver a pedirlo');
    await ok(tester);
    await up(tester);
    await ok(tester);
    expect(find.byType(TvPinPad), findsOneWidget);
    await systemBack(tester);
    expect(await parentalGraceMinutes.read(), 30);
    expect(await service.hasPin(), isTrue);

    // Con el PIN, y diciendo que sí.
    await up(tester, times: 12);
    await downTo(tester, 'Quitar PIN');
    await ok(tester);
    await typePin(tester, '1234');
    expect(focusedLabel(), 'Cancelar');
    expect(await service.hasPin(), isTrue);
    await right(tester);
    await ok(tester);
    await letDataIn(tester);
    expect(await service.hasPin(), isFalse);
    expect(await parentalScopePref.read(), isEmpty,
        reason: 'otro PIN no la vuelve a encender');
    expect(lit(tester), 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('la pantalla de listas pide el PIN para cambiar algo',
      (tester) async {
    await seedSource(tester);
    await setPin(tester, '1234');
    await tester.runAsync(() => parentalScopePref.write(['sources']));
    await pumpTv(tester, const PlaylistScreen());
    for (final key in ['f:listas:nueva', 'f:listas:pl-1']) {
      final target = find.byKey(ValueKey(key));
      if (target.evaluate().isEmpty) continue;
      await tester.tap(target);
      await letDataIn(tester);
      expect(find.byType(TvPinPad), findsOneWidget, reason: key);
      await systemBack(tester);
      expect(find.byType(PlaylistScreen), findsOneWidget, reason: key);
    }
    expect(find.byKey(const ValueKey('f:listas:nueva')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('demasiados intentos: cuenta atrás visible', (tester) async {
    await setPin(tester, '1234');
    await tester.runAsync(() => parentalFailures.write(4));
    await pumpTv(tester, const SettingsScreen());
    await enterSection(tester, 'Control parental');
    await downTo(tester, 'Cambiar listas o copias');
    await ok(tester);
    await typePin(tester, '0000');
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
      await typePin(tester, '1234');
      expect(find.text('Rensi está bloqueado'), findsNothing);
      expect(focusedLabel(), 'app');

      // Al volver de segundo plano con el plazo vencido, otra vez.
      service.relock();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await letDataIn(tester);
      expect(find.text('Rensi está bloqueado'), findsOneWidget);
      await typePin(tester, '1234');
      expect(focusedLabel(), 'app');
      expect(tester.takeException(), isNull);
    });
  });
}
