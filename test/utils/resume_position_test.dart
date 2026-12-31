import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/utils/resume_position.dart';

int _s(int s) => s * 1000;

void main() {
  test('visto (≥95 %) empieza de cero', () {
    expect(resumeStartMs(_s(5700), _s(6000)), 0);
    expect(resumeStartMs(_s(6000), _s(6000)), 0);
    expect(resumeStartMs(_s(5699), _s(6000)), _s(5699));
  });

  test('en lo corto manda el último minuto', () {
    // 10 min: el 95 % llegaría a los 9:30.
    expect(resumeStartMs(_s(540), _s(600)), _s(540));
    expect(resumeStartMs(_s(541), _s(600)), 0);
    expect(resumeStartMs(179833, 180021), 0);
  });

  test('un clip de un minuto no nace visto', () {
    expect(resumeStartMs(_s(10), _s(50)), _s(10));
    expect(resumeStartMs(_s(30), _s(50)), 0);
  });

  test('a medias o recién empezado conserva la posición', () {
    expect(resumeStartMs(_s(1800), _s(6000)), _s(1800));
    expect(resumeStartMs(0, _s(6000)), 0);
  });

  test('sin duración conocida no se toca la posición', () {
    expect(resumeStartMs(50000, 0), 50000);
  });
}
