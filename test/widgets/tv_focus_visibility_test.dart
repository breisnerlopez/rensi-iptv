import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/widgets/tv/focus_highlight.dart';

import '../integration/harness.dart';

// El elemento enfocado —ya crecido un 6% y con su anillo— tiene que verse
// ENTERO: ni recortado por su carrusel ni pegado al borde de la tele.

/// The focused FocusHighlight as painted (scale included).
Rect _focusedTile() {
  final ctx = FocusManager.instance.primaryFocus!.context!;
  RenderBox? box;
  ctx.visitAncestorElements((e) {
    if (e.widget is AnimatedContainer) {
      box = e.renderObject as RenderBox;
      return false;
    }
    return true;
  });
  return MatrixUtils.transformRect(
      box!.getTransformTo(null), Offset.zero & box!.size);
}

void main() {
  setUpAll(loadFonts);
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  testWidgets('en vertical, un elemento cortado por la página se desplaza',
      (tester) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(1920, 1080);
    addTearDown(tester.view.reset);
    final node = FocusNode();
    addTearDown(node.dispose);
    // El carrusel lo muestra entero; es la página la que lo corta.
    await pumpScreen(
      tester,
      Scaffold(
        body: ListView(children: [
          const SizedBox(height: 440),
          SizedBox(
            height: 220,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              FocusHighlight(
                child: InkWell(
                  focusNode: node,
                  onTap: () {},
                  child: const SizedBox(width: 150, height: 200),
                ),
              ),
            ]),
          ),
          const SizedBox(height: 600),
        ]),
      ),
      size: null,
    );
    node.requestFocus();
    await settle(tester);
    expect(_focusedTile().bottom, lessThanOrEqualTo(540));
  });
}
