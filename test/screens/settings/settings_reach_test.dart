import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/about/about_screen.dart';
import 'package:rensi_iptv/screens/diagnostics/diagnostics_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_backup_screen.dart';
import 'package:rensi_iptv/screens/help/help_screen.dart';
import 'package:rensi_iptv/screens/settings/settings_screen.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';
import 'package:rensi_iptv/update/update_screen.dart';
import 'package:rensi_iptv/widgets/cast/cast_receiver_runtime.dart';

import '../../services/drive/drive_test_support.dart';
import 'settings_harness.dart';

/// Lo que ponen otros flujos se alcanza desde Ajustes solo con el mando, y al
/// salir el foco vuelve a su fila.
void main() {
  setUpAll(loadFonts);
  setUp(() => setUpHarness());
  tearDown(() async {
    DriveService.debugInstance = null;
    RensiDisplay.instance.debugSet();
    await tearDownHarness();
  });

  Future<void> open(WidgetTester tester, String section, String row) async {
    await pumpTv(tester, const SettingsScreen());
    await enterSection(tester, section);
    await downTo(tester, row);
  }

  for (final (row, screen) in [
    ('Actualizaciones', UpdateScreen),
    ('Diagnóstico', DiagnosticsScreen),
    ('Ayuda', HelpScreen),
    ('Acerca de Rensi y licencias', AboutScreen),
  ]) {
    testWidgets('Avanzado → $row', (tester) async {
      await open(tester, 'Ayuda y acerca de', row);
      await ok(tester);
      await letDataIn(tester);
      expect(find.byType(screen), findsOneWidget);
      expectFocused();
      await systemBack(tester);
      await letDataIn(tester);
      expect(find.byType(screen), findsNothing);
      expect(focusedLabel(), row);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Cuentas → Google Drive, con identificadores', (tester) async {
    final drive = DriveService(auth: fakeAuth(FakeGoogleDrive()));
    DriveService.debugInstance = drive;
    await open(tester, 'Cuentas', 'Copia en Google Drive');
    await ok(tester);
    await letDataIn(tester);
    expect(find.byType(DriveBackupScreen), findsOneWidget);
    expectFocused();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    drive.dispose();
  });

  testWidgets('actualizaciones: cada cuánto se busca y versiones de prueba',
      (tester) async {
    await open(tester, 'Ayuda y acerca de', 'Buscar versiones nuevas');
    await ok(tester);
    await downTo(tester, 'Cada semana');
    await ok(tester);
    await letDataIn(tester);
    expect(await UserPreferences.getUpdateCheck(), 'weekly');

    await downTo(tester, 'Recibir versiones de prueba');
    await ok(tester);
    await letDataIn(tester);
    expect(await UserPreferences.getUpdateChannel(isQa: false), 'beta');
    await ok(tester);
    await letDataIn(tester);
    expect(await UserPreferences.getUpdateChannel(isQa: false), 'stable');
  });

  testWidgets('lo cambiado en Actualizaciones se ve al volver', (tester) async {
    await open(tester, 'Ayuda y acerca de', 'Actualizaciones');
    await ok(tester);
    await letDataIn(tester);
    await tester.runAsync(() => UserPreferences.setUpdateCheck('never'));
    await systemBack(tester);
    await letDataIn(tester);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('f:ajustes:update_check')),
            matching: find.text('Nunca')),
        findsOneWidget);
  });

  testWidgets('Apariencia: tamaño del texto y menos animaciones, al momento',
      (tester) async {
    await open(tester, 'Apariencia', 'Tamaño del texto');
    await ok(tester);
    await down(tester);
    await ok(tester);
    await letDataIn(tester);
    expect(await UserPreferences.getTvTextScale() ?? 1, greaterThan(1));
    expect(RensiDisplay.instance.tvTextScale, greaterThan(1));
    await downTo(tester, 'Reducir animaciones');
    await ok(tester);
    await letDataIn(tester);
    expect(await UserPreferences.getTvReduceMotion(), isTrue);
    expect(RensiDisplay.instance.reduceMotion, isTrue);
  });

  testWidgets('Enviar a la TV: el nombre de la TV se cambia', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/connectivity_status'),
        (_) async => null);
    await open(tester, 'Enviar a la TV', 'Nombre de esta TV');
    await ok(tester);
    await ok(tester); // el campo espera a OK para abrir el teclado
    await tester.enterText(find.byType(TextField), 'Salón');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await letDataIn(tester);
    expect(await UserPreferences.getCastTvName(), 'Salón');
    // El nombre nuevo reabre el receptor y tarda (genera su certificado):
    // apagarlo a medias deja vivo su temporizador.
    // `starting` a secas no basta: aún puede no haber empezado.
    final receiver = CastReceiverRuntime.instance;
    bool reopened() => receiver.deviceName == 'Salón' && !receiver.starting;
    for (var i = 0; i < 400 && !reopened(); i++) {
      await letDataIn(tester);
    }
    expect(reopened(), isTrue);
    await tester.runAsync(CastReceiverRuntime.instance.stop);
  });

  testWidgets('teléfono: teclas de volumen al enviar', (tester) async {
    await setUpHarness(tv: false);
    await pumpScreen(tester, const SettingsScreen(), size: phoneSize);
    await letDataIn(tester);
    await tester.ensureVisible(find.text('Enviar a la TV').first);
    await settle(tester);
    await tester.tap(find.text('Enviar a la TV').first);
    await letDataIn(tester);
    await tester.tap(find.byType(RensiSwitchMark).first);
    await letDataIn(tester);
    expect(await UserPreferences.getCastVolumeKeys(), isFalse);
    expect(tester.takeException(), isNull);
  });
}
