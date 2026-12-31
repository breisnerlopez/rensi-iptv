import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/qa/qa_player_probe.dart';

void main() {
  test('con cadencia declarada, el fotograma de mpv', () {
    expect(
        qaPictureProgress(const {
          'container-fps': '24.000000',
          'estimated-frame-number': '48',
          'video-params/w': '1920',
          'time-pos': '2.0',
        }),
        48);
  });

  // Lo que se leyó en la TV (066): ni `container-fps` ni `estimated-vf-fps`, y el
  // contador en 0 con la imagen a la vista.
  test('sin ninguna cadencia, avanza con la posición', () {
    int? at(String pos) => qaPictureProgress({
          'estimated-frame-number': '0',
          'video-params/w': '640',
          'time-pos': pos,
        });
    expect(at('0.000000'), 0);
    expect(at('1.160000'), 1160);
  });

  test('suena pero no se ha decodificado imagen: nada', () {
    expect(
        qaPictureProgress(const {
          'estimated-frame-number': '0',
          'time-pos': '7.0',
        }),
        isNull);
  });
}
