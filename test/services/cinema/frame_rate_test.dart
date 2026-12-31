import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/cinema/cinema_device.dart';
import 'package:rensi_iptv/services/cinema/frame_rate.dart';

import '../../helpers/television.dart';

ScreenModes _screen(List<double> rates,
        {double active = 60, List<double> seamless = const []}) =>
    ScreenModes(active: rates.indexOf(active) + 1, modes: [
      for (final (i, hz) in rates.indexed)
        ScreenMode(
            id: i + 1, width: 3840, height: 2160, hz: hz, seamless: seamless),
    ]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => pretendTelevision(true));
  tearDown(() => pretendTelevision(false));

  double? pick(ScreenModes s, double fps, {bool seamlessOnly = false}) =>
      chooseScreenMode(s, fps, seamlessOnly: seamlessOnly)?.hz;

  test('fps → modo de pantalla', () {
    final box = _screen([60, 59.94, 50, 24, 23.976, 25, 30]);
    expect(pick(box, 24), 24);
    expect(pick(box, 23.976), 23.976);
    expect(pick(box, 25), 50);
    expect(pick(box, 50), 50);
    expect(pick(box, 29.97), 59.94);
    expect(pick(box, 30), isNull); // 60 ya vale
    expect(pick(box, 60), isNull);
  });

  test('23,976 en un panel de 24 exactos: mejor que en 60', () {
    expect(pick(_screen([60, 24]), 23.976), 24);
  });

  test('un panel de 120 Hz sirve para 24', () {
    expect(pick(_screen([60, 120]), 24), 120);
  });

  test('la TV del dueño: un solo modo a 60 Hz, nada que hacer', () {
    final tv = _screen([60]);
    expect(tv.canChangeRate, isFalse);
    for (final fps in [23.976, 24.0, 25.0, 50.0]) {
      expect(pick(tv, fps), isNull);
    }
  });

  test('sin parpadeo solo se va a donde el sistema dice', () {
    expect(pick(_screen([60, 50, 24]), 24, seamlessOnly: true), isNull);
    expect(pick(_screen([60, 50, 24], seamless: [24]), 24, seamlessOnly: true),
        24);
  });

  test('otra resolución no vale, y una cadencia rara no se sigue', () {
    const s = ScreenModes(active: 1, modes: [
      ScreenMode(id: 1, width: 3840, height: 2160, hz: 60),
      ScreenMode(id: 2, width: 1920, height: 1080, hz: 24),
    ]);
    expect(s.canChangeRate, isFalse);
    expect(pick(s, 24), isNull);
    expect(pick(_screen([60, 50]), 0), isNull);
    expect(pick(_screen([60, 50]), 90000), isNull);
    expect(pick(const ScreenModes(), 24), isNull);
  });

  test('un móvil de 60/120 Hz se queda como está', () async {
    await pretendTelevision(false);
    expect(pick(_screen([60, 120]), 24), isNull);
  });
}
