import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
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
        every: const Duration(days: 1), fast: false);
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

  test('el motor avisa de que la marca de entrelazado cambia', () async {
    await monitor.sample();
    log.clear();
    engine.emiteLog(
        'h264_rensi_campos: campos cambio ent=1 img=183 prog_sei=6 '
        'prog_cod=0 cambios_sei=4 cambios_cod=0 tocados=0 errores=0 modo=0');
    engine.emiteLog('otra cosa del motor');
    // El resumen del minuto, sin nada nuevo, no se apunta; otro cambio, sí.
    engine.emiteLog('campos resumen ent=1 img=1983 prog_sei=6 prog_cod=0 '
        'cambios_sei=4 cambios_cod=0 tocados=0 errores=0 modo=0');
    engine.emiteLog('campos cambio ent=1 img=2500 prog_sei=9 prog_cod=0 '
        'cambios_sei=6 cambios_cod=0 tocados=0 errores=0 modo=0');
    await pumpEventQueue();
    expect(events(), [
      'entrelazado si marca_cambia n=4 prog=6 cod_cambia=0 est_cambia=0 '
          'campos=0 mbaff=0 cuadros=0 sin_sei=0 entran=0 salen=0 sin_pts=0 '
          'unidos=0 sueltos=0 pts_puestos=0 img=183 arreglados=0 errores=0 '
          'modo=mira en=cambio',
      'entrelazado si marca_cambia n=6 prog=9 cod_cambia=0 est_cambia=0 '
          'campos=0 mbaff=0 cuadros=0 sin_sei=0 entran=0 salen=0 sin_pts=0 '
          'unidos=0 sueltos=0 pts_puestos=0 img=2500 arreglados=0 errores=0 '
          'modo=mira en=cambio',
    ]);
    // Un cuadro entre campos: la marca anunciada no cambia, la estructura sí.
    log.clear();
    engine.emiteLog('campos cambio ent=1 img=2600 prog_sei=9 prog_cod=0 '
        'cambios_sei=6 cambios_cod=0 tocados=0 errores=0 modo=0 campos=5000 '
        'mbaff=3 cuadros=0 cambios_est=1 sin_sei=0');
    await pumpEventQueue();
    expect(events(), [
      'entrelazado si marca_cambia n=6 prog=9 cod_cambia=0 est_cambia=1 '
          'campos=5000 mbaff=3 cuadros=0 sin_sei=0 entran=0 salen=0 sin_pts=0 '
          'unidos=0 sueltos=0 pts_puestos=0 img=2600 arreglados=0 errores=0 '
          'modo=mira en=cambio',
    ]);
    // Un canal que no para: 40 avisos y, después, uno cada 10 s.
    log.clear();
    for (var i = 2; i < 60; i++) {
      engine.emiteLog('campos cambio ent=1 img=${2600 + i} prog_sei=9 '
          'prog_cod=0 cambios_sei=6 cambios_cod=0 tocados=0 errores=0 modo=0 '
          'campos=5000 mbaff=3 cuadros=0 cambios_est=$i sin_sei=0');
    }
    await pumpEventQueue();
    expect(events(), hasLength(37));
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

  test('se guarda al cerrar el canal, rota, y sale en la exportación', () {
    final dir = Directory.systemTemp.createTempSync('directo');
    addTearDown(() => dir.deleteSync(recursive: true));
    log.attach(dir);
    log.note('descartes', {'vo': '+2'});
    log.note('dec respaldo error=fallo en http://usuario:clave@servidor/c.ts');
    monitor.dispose();
    final saved = File('${dir.path}/directo.0.log').readAsStringSync();
    expect(saved, contains(' descartes vo=+2\n'));
    expect(saved, contains('canal cerrado'));
    expect(saved, matches(RegExp(r'^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d{3} ')));
    expect(saved, isNot(contains('servidor')));
    expect(saved, contains('<url>'));
    expect(log.export(), saved.trim());

    // Lleno: pasa a ser el anterior, y nunca hay más de dos.
    log.active = true;
    File('${dir.path}/directo.0.log')
        .writeAsStringSync('x' * (LiveEvents.fileLimit + 1));
    log
      ..note('uno')
      ..save();
    expect(File('${dir.path}/directo.1.log').lengthSync(),
        LiveEvents.fileLimit + 1);
    expect(File('${dir.path}/directo.0.log').readAsStringSync(),
        endsWith(' uno\n'));
    log.active = false;
  });

  test('las líneas RENSI_DEC entran con su hora; lo demás no', () {
    log.clear();
    log
      ..mirror('RENSI_DEC parado salida=plano accion=reabrir')
      ..mirror('RENSI_CINE sonido');
    expect(events(), ['dec parado salida=plano accion=reabrir']);
  });

  test('mientras pasa algo mira cada 100 ms, y 3 s después lo deja', () {
    monitor.dispose();
    fakeAsync((async) {
      var reads = 0;
      MpvProperties.readOverride = (_, name) async {
        if (name == 'aid') reads++;
        return engine.propiedades[name] ?? '';
      };
      final m = LiveMonitor(Player(platformPlayer: engine),
          every: const Duration(days: 1));
      async.elapse(const Duration(seconds: 5));
      expect(reads, 0);
      unawaited(m.sample()); // apunta el formato, la salida…
      async.elapse(const Duration(seconds: 1));
      expect(reads, inInclusiveRange(9, 11));
      async.elapse(const Duration(seconds: 9));
      final quiet = reads;
      expect(quiet, lessThan(45));
      async.elapse(const Duration(seconds: 10));
      expect(reads, quiet);
      engine.propiedades['frame-drop-count'] = '7';
      unawaited(m.sample());
      async.elapse(const Duration(seconds: 1));
      expect(reads, greaterThan(quiet + 8));
      m.dispose();
      async.flushMicrotasks();
    });
  });

  test('al zapear, el cierre tardío del canal anterior no apaga el nuevo', () {
    final next = LiveMonitor(Player(platformPlayer: FakePlayer()),
        every: const Duration(days: 1), fast: false);
    addTearDown(next.dispose);
    log.clear();
    monitor.dispose(); // el de antes, después de abrirse el nuevo
    expect(log.active, isTrue);
    log.note('descartes', {'vo': '+1'});
    expect(events(), ['canal anterior cerrado', 'descartes vo=+1']);
    next.dispose();
    expect(log.active, isFalse);
    expect(events().last, 'canal cerrado');
  });
}
