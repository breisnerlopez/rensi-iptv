import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screen_walk.dart';

/// Con la letra del sistema al 130 % ninguna pantalla de la TV (960×540 dp) se
/// desborda, ni en español ni en alemán (el idioma de textos más largos), y todo
/// lo que recibe el foco tiene algo que leer en voz alta.
void main() {
  for (final name in walkedScreens.keys) {
    for (final lang in ['es', 'de']) {
      testWidgets('$name · $lang · ×1,3', (tester) async {
        final walk = await walkScreen(tester, name,
            locale: Locale(lang), textScale: 1.3);
        expect(walk.errors, isEmpty);
        expect(walk.overflows, isEmpty);
        expect(walk.visited, isNotEmpty, reason: 'nada recibió el foco');
        expect(walk.unlabelled, isEmpty,
            reason: 'un lector de pantalla no diría nada');
      });
    }
  }

  testWidgets('el recorrido ve un desborde, un botón mudo y la letra grande',
      (tester) async {
    double? scaled;
    final walk = await walkScreen(
      tester,
      'prueba',
      locale: const Locale('es'),
      textScale: 1.3,
      screen: (_) => Scaffold(
        body: Builder(builder: (context) {
          scaled = MediaQuery.textScalerOf(context).scale(10);
          return Row(children: [
            const SizedBox(width: 950),
            IconButton(
                autofocus: true,
                onPressed: () {},
                icon: const Icon(Icons.close)),
          ]);
        }),
      ),
    );
    // La app añade lo suyo en la TV: 13 es el suelo.
    expect(scaled, greaterThanOrEqualTo(13));
    expect(walk.overflows, hasLength(1));
    expect(walk.unlabelled, hasLength(1));
  });
}
