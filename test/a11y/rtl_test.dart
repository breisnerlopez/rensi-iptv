import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_home_screen.dart';

import 'screen_walk.dart';

/// Humo de derecha a izquierda: en árabe cada pantalla se pinta, se recorre con
/// la cruceta y no se desborda, tampoco con la letra al 130 %.
void main() {
  for (final name in walkedScreens.keys) {
    testWidgets('$name en árabe', (tester) async {
      TextDirection? direction;
      final walk = await walkScreen(
        tester,
        name,
        locale: const Locale('ar'),
        textScale: 1.3,
        screen: (p) => Builder(builder: (context) {
          direction = Directionality.of(context);
          return walkedScreens[name]!(p);
        }),
      );
      expect(direction, TextDirection.rtl);
      expect(walk.errors, isEmpty);
      expect(walk.overflows, isEmpty);
      expect(walk.visited, isNotEmpty, reason: 'nada recibió el foco');
      expect(walk.unlabelled, isEmpty);
    });
  }

  testWidgets('el raíl queda a la derecha y el contenido a la izquierda',
      (tester) async {
    double? first;
    await walkScreen(
      tester,
      'inicio',
      locale: const Locale('ar'),
      steps: 0,
      screen: (p) => XtreamCodeHomeScreen(playlist: p),
      onReady: () =>
          first = FocusManager.instance.primaryFocus!.rect.center.dx,
    );
    // El primer póster nace pegado al borde de inicio, que aquí es el derecho.
    expect(first, greaterThan(tvDp.width / 2));
  });
}
