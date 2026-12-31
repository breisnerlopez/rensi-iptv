import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';

import '../../integration/harness.dart';

/// Monta [screen] en la TV real (960×540, dpr 2) o en un teléfono (390×844).
Future<void> pumpOn(
  WidgetTester tester,
  Widget screen, {
  required bool tv,
  Locale locale = const Locale('es'),
}) async {
  tester.view.devicePixelRatio = tv ? 2 : 3;
  tester.view.physicalSize = tv
      ? const Size(1920, 1080)
      : const Size(1170, 2532);
  addTearDown(tester.view.reset);
  addTearDown(RensiToast.hide);
  await pumpScreen(tester, screen, size: null, locale: locale);
}

/// Deja avanzar la entrada y salida de verdad (disco, base de datos).
Future<void> real(WidgetTester tester, {int times = 8}) async {
  for (var i = 0; i < times; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  await settle(tester);
}

Future<void> systemBack(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await settle(tester);
}

/// Clave `f:…` del elemento enfocado.
String? focusKey() {
  String? found;
  FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
    final k = e.widget.key;
    if (k is ValueKey<String> && k.value.startsWith('f:')) {
      found = k.value.substring(2);
      return false;
    }
    return true;
  });
  return found;
}

/// Lo enfocado, entero dentro de la pantalla.
void expectFocusVisible(WidgetTester tester) {
  final rect = FocusManager.instance.primaryFocus!.rect;
  final size = tester.view.physicalSize / tester.view.devicePixelRatio;
  expect(rect.top, greaterThanOrEqualTo(-1), reason: focusKey());
  expect(rect.top, lessThan(size.height), reason: focusKey());
  expect(rect.bottom, lessThanOrEqualTo(size.height + 1), reason: focusKey());
}
