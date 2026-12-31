import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/rensi_display.dart';
import 'package:rensi_iptv/diagnostics/glyph_guard.dart';
import 'package:rensi_iptv/diagnostics/glyph_probe.dart';

import '../integration/harness.dart';

void main() {
  setUpAll(loadFonts);

  Future<List<String>> broken(WidgetTester t, GlyphSheet sheet) async =>
      (await t.runAsync(() async => (await sheet.look())!.broken))!;

  for (final scale in [1.5, 2.0, 3.0, 4.0]) {
    for (final text in [1.0, 1.15, 1.3]) {
      testWidgets('texto sano a densidad $scale y tamaño $text: no señala nada',
          (t) async {
        final sheet =
            GlyphSheet(scale: scale, textScaler: TextScaler.linear(text));
        expect(await broken(t, sheet), isEmpty);
      });
    }
  }

  for (final code in ['ru', 'ar', 'hi', 'tr', 'de', 'fr', 'pt', 'zh']) {
    testWidgets('texto sano en «$code»: no señala nada', (t) async {
      expect(await broken(t, GlyphSheet(scale: 2, languageCode: code)), isEmpty);
    });
  }

  test('en ruso y en árabe mira también sus letras', () {
    expect(GlyphSheet(scale: 2, languageCode: 'ru').letters, contains('ж'));
    expect(GlyphSheet(scale: 2, languageCode: 'ar').letters,
        containsAll(['ب', '\u200dب\u200d']));
    expect(GlyphSheet(scale: 2, languageCode: 'es').letters, GlyphSheet.latin);
  });

  testWidgets('la rotura a propósito de QA se detecta', (t) async {
    GlyphSheet.sabotaged = true;
    addTearDown(() => GlyphSheet.sabotaged = false);
    expect(await broken(t, GlyphSheet(scale: 2)),
        [for (final s in GlyphSheet.styles.keys) '$s:e']);
  });

  testWidgets('mide las letras al tamaño que eligió el usuario', (t) async {
    addTearDown(() => RensiDisplay.instance.debugSet());
    RensiDisplay.instance.debugSet(tvTextScale: 1.3);
    expect(GlyphGuard.sheet().textScaler.scale(14), closeTo(18.2, 0.01));
    RensiDisplay.instance.debugSet();
    expect(GlyphGuard.sheet().textScaler.scale(14), 14);
  });

  testWidgets('se deja a medias si empieza un vídeo', (t) async {
    var asked = 0;
    final look = await t.runAsync(
        () => GlyphSheet(scale: 2).look(stop: () => ++asked == 3));
    expect((look, asked), (null, 3));
  });

  test('señala la letra que falta, entera o en una sola posición', () {
    final sheet = GlyphSheet(scale: 2);
    final ink = List.filled(sheet.glyphs * 4, 9000);
    expect(sheet.blanks(ink), isEmpty);
    ink.fillRange(8, 12, 0); // «c», las cuatro
    ink[4 * sheet.letters.length + 2] = 100; // «a» del segundo estilo, una
    expect(sheet.blanks(ink), ['bodyStrong:c', 'label700:a']);
  });
}
