// Controlador del plano contra una libmpv real y el lado nativo simulado.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/playback/mpv_plane_controller.dart';
import 'package:rensi_iptv/playback/plane_fallback.dart';

const _channel = MpvPlaneController.channel;
const _codec = StandardMethodCodec();

void main() {
  final log = <MethodCall>[];
  late TestDefaultBinaryMessenger messenger;
  late Map<String, String> props;
  var answersAttach = true;
  Completer<void>? closeGate;

  List<String> names() => [for (final c in log) c.method];
  int count(String method) => names().where((m) => m == method).length;

  void native(String method, Map<String, Object?> args) =>
      messenger.handlePlatformMessage(
          _channel.name, _codec.encodeMethodCall(MethodCall(method, args)), (_) {});

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    MediaKit.ensureInitialized();
    log.clear();
    answersAttach = true;
    closeGate = null;
    props = {
      'vo-configured': 'yes',
      'video-params/w': '1280',
      'vid': '1',
      'hwdec-current': 'mediacodec',
      'container-fps': '24',
    };
    messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (c) async {
      log.add(c);
      switch (c.method) {
        case 'abrir':
          final handle = (c.arguments as Map)['handle'];
          if (answersAttach) {
            Timer(const Duration(milliseconds: 10),
                () => native('enganchado', {'handle': handle, 'ok': true}));
          }
          return {'ancho': 1920, 'alto': 1080};
        case 'leer':
          return {
            for (final n in (c.arguments as Map)['nombres'] as List)
              n as String: props[n] ?? '',
          };
        case 'cerrar':
          await closeGate?.future;
      }
      return null;
    });
  });

  Future<void> wait([int ms = 700]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  final closed =
      isA<PlaneUnavailable>().having((e) => e.closed, 'closed', isTrue);

  test('un reproductor ya cerrado no se engancha', () async {
    final player = Player();
    await player.handle;
    await player.dispose();
    await expectLater(MpvPlaneController.create(player), throwsA(closed));
    expect(names(), isNot(contains('abrir')));
  });

  test('cerrar durante la apertura la aborta enseguida y suelta el handle',
      () async {
    answersAttach = false;
    final player = Player();
    final clock = Stopwatch()..start();
    final opening = MpvPlaneController.create(player);
    final failed = expectLater(opening, throwsA(closed));
    await wait(200);
    expect(names(), contains('abrir'));
    await player.dispose();
    await failed;
    expect(clock.elapsed, lessThan(const Duration(seconds: 3)));
    expect(count('cerrar'), 1);
  });

  test('cerrar en cuanto se pide el plano nunca deja un handle enganchado',
      () async {
    for (final ms in [0, 1, 5, 20]) {
      log.clear();
      final player = Player();
      final opening = MpvPlaneController.create(player)
          .then<Object?>((c) => null, onError: (Object e) => e);
      await wait(ms);
      await player.dispose();
      await opening;
      expect(count('cerrar'), greaterThanOrEqualTo(count('abrir')),
          reason: 'a los $ms ms: ${names()}');
    }
  });

  test('sin superficie: vence el límite y no se da por cerrado', () async {
    answersAttach = false;
    final player = Player();
    await expectLater(
        MpvPlaneController.create(player,
            timeout: const Duration(milliseconds: 200)),
        throwsA(isA<PlaneUnavailable>()
            .having((e) => e.closed, 'closed', isFalse)));
    expect(count('cerrar'), 1);
    await player.dispose();
  });

  test('el reproductor no se destruye hasta que el nativo suelta', () async {
    final player = Player();
    final c = await MpvPlaneController.create(player);
    closeGate = Completer<void>();
    var done = false;
    final closing = player.dispose().then((_) => done = true);
    var again = false;
    final second = c.dispose().then((_) => again = true);
    var free = false;
    final waiting =
        MpvPlaneController.previousReleased().then((_) => free = true);
    await wait(300);
    expect(done, isFalse);
    expect(free, isFalse);
    expect(again, isFalse, reason: 'dispose repetido espera al mismo cierre');
    closeGate!.complete();
    await Future.wait([closing, second, waiting]);
    expect(count('cerrar'), 1);
  });

  test('el reproductor nuevo espera a que se suelte el anterior', () async {
    final a = Player();
    final b = Player();
    await MpvPlaneController.create(a);
    closeGate = Completer<void>();
    final opening = MpvPlaneController.create(b);
    await wait(200);
    expect(count('abrir'), 1);
    closeGate!.complete();
    await opening;
    expect(names().where((m) => m == 'abrir' || m == 'cerrar'),
        ['abrir', 'cerrar', 'abrir']);
    await a.dispose();
    await b.dispose();
  });

  test('ignora los avisos de otro reproductor', () async {
    final player = Player();
    final c = await MpvPlaneController.create(player);
    await wait();
    expect(c.hasFrame.value, isTrue);
    native('soltado', {'handle': 1, 'motivo': 'cierre'});
    await wait(50);
    expect(c.hasFrame.value, isTrue);
    native('soltado', {'handle': await player.handle, 'motivo': 'x'});
    await wait(50);
    expect(c.hasFrame.value, isFalse);
    await player.dispose();
  });

  test('superficie destruida que no vuelve en 3 s: avisa; al volver, lo quita',
      () async {
    final player = Player();
    final c = await MpvPlaneController.create(player);
    await wait();
    final handle = await player.handle;
    native('soltado', {'handle': handle, 'motivo': 'cierre'});
    await wait(3500);
    expect(c.surfaceLost.value, isFalse, reason: 'solo si la quita Android');
    native('soltado', {'handle': handle, 'motivo': 'superficie_destruida'});
    await wait(1000);
    native('enganchado', {'handle': handle, 'ok': true});
    await wait(3000);
    expect(c.surfaceLost.value, isFalse, reason: 'volvió a tiempo');
    native('soltado', {'handle': handle, 'motivo': 'superficie_destruida'});
    await wait(2500);
    expect(c.surfaceLost.value, isFalse);
    await wait(1000);
    expect(c.surfaceLost.value, isTrue);
    native('enganchado', {'handle': handle, 'ok': true});
    await wait(50);
    expect(c.surfaceLost.value, isFalse);
    // Se cierra con el aviso dado: lo retira, o quien lo escucha se quedaría
    // esperando una vuelta que ya nadie le va a contar.
    native('soltado', {'handle': handle, 'motivo': 'superficie_destruida'});
    await wait(3500);
    expect(c.surfaceLost.value, isTrue);
    var told = 0;
    c.surfaceLost.addListener(() => told++);
    await c.dispose();
    expect(c.surfaceLost.value, isFalse);
    expect(told, 1);
    await player.dispose();
  });

  test('la cadencia se repone en cada enganche', () async {
    final player = Player();
    final c = await MpvPlaneController.create(player);
    await wait();
    final before = count('cadencia');
    expect(before, greaterThan(0));
    final handle = await player.handle;
    native('soltado', {'handle': handle, 'motivo': 'x'});
    props['container-fps'] = '25';
    native('enganchado', {'handle': handle, 'ok': true});
    await wait();
    expect(count('cadencia'), greaterThan(before));
    expect(log.lastWhere((e) => e.method == 'cadencia').arguments, 25.0);
    await c.dispose();
    await player.dispose();
  });

  test('si el primer fotograma tarda más de 10 s, se sigue vigilando',
      () async {
    props['vo-configured'] = 'no';
    final player = Player();
    final c = await MpvPlaneController.create(player);
    await wait(11000);
    expect(c.hasFrame.value, isFalse);
    props['vo-configured'] = 'yes';
    await wait();
    expect(c.hasFrame.value, isTrue);
    await c.firstFrame;
    await player.dispose();
  });

  test('decodificar por software en el plano pide respaldo por software',
      () async {
    props['hwdec-current'] = 'no';
    final player = Player();
    final c = await MpvPlaneController.create(player);
    // Un vídeo mínimo: con `videoTracks == 0` no hay nada que juzgar.
    final platform = player.platform as NativePlayer;
    platform.state = player.state
        .copyWith(tracks: const Tracks(video: [VideoTrack('1', null, null)]));
    await wait(2000);
    expect(c.fallback.value, PlaneFallbackReason.codecUnsupported);
    expect(c.fallback.value!.needsSoftware, isTrue);
    await player.dispose();
  });

  test('reconoce el perfil de Dolby Vision y luego calla el registro', () async {
    final player = Player();
    final c = await MpvPlaneController.create(player);
    final platform = player.platform as NativePlayer;
    await player.open(Media('/no/existe.mp4'), play: false);
    await wait(100);
    List<Object?> levels() => [
          for (final e in log)
            if (e.method == 'registro') (e.arguments as Map)['nivel']
        ];
    expect(levels(), contains('v'));
    // ignore: invalid_use_of_protected_member
    platform.logController.add(const PlayerLog(
        prefix: 'lavf',
        level: 'v',
        text: 'Found Dolby Vision config record: profile 5 level 6'));
    await wait();
    expect(c.dolbyVisionProfile.value, 5);
    expect(levels().last, 'error');
    await player.dispose();
  });

  test('un título sin vídeo (radio) deja de vigilarse', () async {
    props['vo-configured'] = 'no';
    final player = Player();
    await MpvPlaneController.create(player);
    final platform = player.platform as NativePlayer;
    platform.state = player.state
        .copyWith(tracks: const Tracks(audio: [AudioTrack('1', null, null)]));
    await wait();
    final before = count('leer');
    await wait(1000);
    expect(count('leer'), before);
    await player.dispose();
  });

  test('solo los límites de MediaCodec obligan a software', () {
    expect([
      for (final r in PlaneFallbackReason.values)
        if (r.needsSoftware) r
    ], [
      PlaneFallbackReason.codecUnsupported,
      PlaneFallbackReason.imageSubtitles,
    ]);
  });
}
