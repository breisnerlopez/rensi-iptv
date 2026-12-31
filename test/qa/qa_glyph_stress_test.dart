import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/qa/qa_glyph_stress.dart';

void main() {
  test('nota una tanda perdida y una sola letra de menos', () {
    final ink = [for (var i = 0; i < 120; i++) 100000 + i * 60];
    expect(QaGlyphStress.short(ink), isEmpty);
    ink[0] = 0;
    ink[50] = 0;
    ink[51] = 0;
    ink[119] = (ink[119] * 0.92).round();
    expect(QaGlyphStress.short(ink), [0, 50, 51, 119]);
  });
}
