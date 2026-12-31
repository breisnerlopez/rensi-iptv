import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/qa/qa_player_probe.dart';

void main() {
  test('con cadencia declarada, el fotograma de mpv', () {
    expect(
        qaFrameNumber(const {
          'container-fps': '24.000000',
          'estimated-frame-number': '48',
          'estimated-vf-fps': '23.9',
          'time-pos': '2.0',
        }),
        48);
  });

  // Medido con mpv: sin cadencia en el archivo, `estimated-frame-number` es
  // siempre 0 y la sonda anotaba `no_video` con la imagen a la vista (pedido 061).
  test('sin cadencia declarada, avanza con los fotogramas que salen', () {
    int? at(String pos) => qaFrameNumber({
          'container-fps': '',
          'estimated-frame-number': '0',
          'estimated-vf-fps': '25.000000',
          'time-pos': pos,
        });
    expect(at('0.000000'), 0);
    expect(at('1.160000'), 29);
  });

  test('sin imagen no hay fotograma', () {
    expect(
        qaFrameNumber(const {
          'estimated-frame-number': '0',
          'time-pos': '7.0',
        }),
        isNull);
  });
}
