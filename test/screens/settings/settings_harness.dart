import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/screens/settings/settings_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/widgets/tv/tv_pin_pad.dart';

import '../../integration/harness.dart';
import '../../integration/seed.dart';

export '../../integration/harness.dart';

Future<Playlist> seedSource(WidgetTester tester) async {
  late Playlist p;
  await tester.runAsync(() async => p = await seedXtreamHome(harnessDb));
  return AppState.currentPlaylist = p;
}

Future<void> pumpTv(WidgetTester tester, Widget screen,
    {Locale locale = const Locale('es')}) async {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = const Size(1920, 1080);
  addTearDown(tester.view.reset);
  await pumpScreen(tester, screen, size: null, locale: locale);
  await letDataIn(tester);
}

/// La base de datos y el almacén seguro contestan en tiempo real.
Future<void> letDataIn(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 20));
  }
  await settle(tester);
}

/// El raíl de verdad es de otro; aquí basta un ámbito por sección que recibe
/// el foco entero, como hace el armazón.
Widget inShell(
        {required FocusScopeNode scope, required FocusNode rail, Widget? child}) =>
    Scaffold(
      body: Row(children: [
        SizedBox(
          width: 64,
          child: TextButton(
            focusNode: rail,
            autofocus: true,
            onPressed: scope.requestFocus,
            child: const Text('raíl'),
          ),
        ),
        Expanded(
            child: FocusScope(
                node: scope, child: child ?? const SettingsScreen())),
      ]),
    );

FocusNode get primary => FocusManager.instance.primaryFocus!;

void expectFocused() {
  expect(primary, isNot(isA<FocusScopeNode>()), reason: 'el foco se perdió');
}

bool get keyboardOpen =>
    TestWidgetsFlutterBinding.instance.testTextInput.isVisible &&
    TestWidgetsFlutterBinding.instance.testTextInput.hasAnyClients;

Future<void> systemBack(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await settle(tester);
}

Future<void> downTo(WidgetTester tester, String label, {int max = 40}) async {
  for (var i = 0; i < max && focusedLabel() != label; i++) {
    await down(tester);
  }
  expect(focusedLabel(), label);
}

/// Desde el índice, abre [section] y entra en ella.
Future<void> enterSection(WidgetTester tester, String section) async {
  await up(tester, times: 14);
  await downTo(tester, section);
  await right(tester);
}

Future<void> setPin(WidgetTester tester, String pin,
    {bool unlocked = false}) async {
  await tester.runAsync(() => ParentalService.instance.setPin(pin));
  if (!unlocked) ParentalService.instance.relock();
}

Future<void> typePin(WidgetTester tester, String digits) async {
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
