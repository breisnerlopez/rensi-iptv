import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/diagnostics/live_events.dart';
import 'package:rensi_iptv/services/cinema/cinema_device.dart';
import 'package:rensi_iptv/services/mpv_properties.dart';

import '../helpers/player/fake_player.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final log = LiveEvents.instance;
  late FakePlayer engine;
  late LiveMonitor monitor;
  var mode = '1 1920x1080 hz=60.00';

  List<String> events() => [
        // Sin la hora.
        for (final l in log.lines) l.substring(l.indexOf(' ') + 1),
      ];

  setUp(() {
    CinemaDevice.debugReset();
    CinemaDevice.debugNative = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            CinemaDevice.channel,
            (call) async => switch (call.method) {
                  'modo_activo' => mode,
                  'anota' => true,
                  _ => null,
                });
    engine = FakePlayer();
    engine.propiedades.addAll({
      'frame-drop-count': '0',
      'decoder-frame-drop-count': '0',
      'vo-delayed-frame-count': '0',
      'video-params/w': '1920',
      'video-params/h': '1080',
      'container-fps': '25.000000',
      'video-format': 'h264',
      'hwdec-current': 'mediacodec',
      'paused-for-cache': 'no',
      'demuxer-cache-duration': '12.3',
      'current-ao': 'audiotrack',
      'aid': '1',
      'mute': 'no',
    });
    MpvProperties.readOverride =
        (_, name) async => engine.propiedades[name] ?? '';
    log.clear();
    monitor = LiveMonitor(Player(platformPlayer: engine),
        every: const Duration(days: 1));
  });
  tearDown(() {
    monitor.dispose();
    MpvProperties.readOverride = null;
    CinemaDevice.debugReset();
  });

  test('solo apunta lo que cambia, con la hora delante', () async {
    await monitor.sample();
    expect(events(), [
      'canal abierto',
      'formato video=1920x1080 fps=25.00 codec=h264 dec=mediacodec',
      'audio_salida ao=audiotrack',
      'pantalla modo=1 1920x1080 hz=60.00',
    ]);
    expect(log.lines.last, matches(RegExp(r'^\d\d:\d\d:\d\d\.\d{3} pantalla')));
    await monitor.sample();
    await monitor.sample();
    expect(log.lines, hasLength(4));
  });

  test('descartes, búfer vacío, formato, salida de audio, pista y pantalla',
      () async {
    await monitor.sample();
    log.clear();
    engine.propiedades.addAll({
      'frame-drop-count': '3',
      'vo-delayed-frame-count': '1',
      'demuxer-cache-duration': '0.0',
      'video-params/w': '1280',
      'video-params/h': '720',
      'current-ao': 'opensles',
      'mute': 'yes',
    });
    mode = '2 1920x1080 hz=50.00';
    await monitor.sample();
    expect(events(), [
      'descartes vo=+3 dec=+0 tarde=+1',
      'cambio_formato video=1280x720 fps=25.00 codec=h264 dec=mediacodec',
      'bufer_vacio cache=0.0 espera=no',
      'audio_salida ao=opensles',
      'audio pista=1 mudo=yes',
      'cambio_pantalla modo=2 1920x1080 hz=50.00',
    ]);
    log.clear();
    // Al reabrir mpv pone los contadores a cero: no es un descarte.
    engine.propiedades.addAll(
        {'frame-drop-count': '0', 'demuxer-cache-duration': '4.0'});
    await monitor.sample();
    expect(events(), ['bufer_repuesto cache=4.0 espera=no']);
  });

  test('el anillo guarda las 500 últimas y calla sin canal abierto', () {
    for (var i = 0; i < 600; i++) {
      log.note('x', {'i': i});
    }
    expect(log.lines, hasLength(LiveEvents.limit));
    expect(log.lines.last, endsWith('x i=599'));
    monitor.dispose();
    log.clear();
    log.note('fuera');
    expect(log.lines, isEmpty);
  });
}
