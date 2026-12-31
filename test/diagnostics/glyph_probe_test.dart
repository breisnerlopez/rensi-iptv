import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/diagnostics/glyph_probe.dart';

import '../integration/harness.dart';

void main() {
  setUpAll(loadFonts);

  testWidgets('con el texto sano no señala nada', (t) async {
    late List<String> broken;
    await t.runAsync(() async => broken = await GlyphSheet(scale: 2).broken());
    expect(broken, isEmpty);
  });

  testWidgets('la rotura a propósito de QA se detecta y se va', (t) async {
    GlyphSheet.sabotaged = true;
    addTearDown(() => GlyphSheet.sabotaged = false);
    late List<String> broken;
    await t.runAsync(() async => broken = await GlyphSheet(scale: 2).broken());
    expect(broken, [for (final s in GlyphSheet.styles.keys) '$s:e']);
  });

  test('señala la letra que falta, entera o en una sola posición', () {
    final ink = List.filled(GlyphSheet.cells, 9000);
    expect(GlyphSheet.blanks(ink), isEmpty);
    ink.fillRange(8, 12, 0); // «c», las cuatro
    ink[4 * GlyphSheet.letters.length + 2] = 100; // «a» del segundo estilo, una
    expect(GlyphSheet.blanks(ink), ['bodyStrong:c', 'label700:a']);
  });

  test('cabe en una pantalla de TV', () {
    expect(GlyphSheet.width, lessThanOrEqualTo(1920));
    expect(GlyphSheet.height, lessThanOrEqualTo(1080));
  });
}
