// Sin sitio en el almacenamiento, con el libmpv de verdad: el canal se ve
// igual, nada va a disco y se puede volver a ver lo último desde la memoria.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/playback/live_buffer.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift_session.dart';
import 'package:rensi_iptv/services/mpv_properties.dart';

const gb = 1024 * 1024 * 1024;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('sin sitio: en memoria, retrocede dentro de lo último y sigue', () async {
    HttpOverrides.global = null;
    final clip = File('test/fixtures/directo_16s.ts').readAsBytesSync();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var connections = 0;
    server.listen((r) async {
      connections++;
      r.response.headers.contentType = ContentType('video', 'mp2t');
      r.response.bufferOutput = false;
      const parts = 160;
      final step = (clip.length / parts).ceil() ~/ 188 * 188 + 188;
      try {
        for (var at = 0; at < clip.length; at += step) {
          final end = at + step > clip.length ? clip.length : at + step;
          r.response.add(clip.sublist(at, end));
          await r.response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        await Future<void>.delayed(const Duration(seconds: 30));
      } catch (_) {}
    });
    final root = Directory.systemTemp.createTempSync('retroceso_memoria');
    addTearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    LiveShiftSession.directoryOverride = () async => root;
    addTearDown(() => LiveShiftSession.directoryOverride = null);
    addTearDown(() => liveShiftLimit.value = null);

    MediaKit.ensureInitialized();
    final player = Player();
    addTearDown(player.dispose);
    final mpv = player.platform as NativePlayer;
    await mpv.setProperty('ao', 'null');
    await mpv.setProperty('vo', 'null');
    // La caché del directo de fábrica, como la pone el reproductor.
    for (final e in LiveBuffer.cacheOptions(seconds: 15).entries) {
      await mpv.setProperty(e.key, e.value);
    }

    final notices = <LiveShiftNotice>[];
    final session = (await LiveShiftSession.open(
      engine: MpvLiveShiftEngine(player, onReopen: () => fail('no se reabre')),
      minutes: 15,
      freeSpace: (_) async => gb, // ni un byte por encima de la reserva
      onNotice: notices.add,
    ))!;
    addTearDown(session.dispose);
    expect(session.inMemory, isTrue);
    expect(notices, [LiveShiftNotice.noSpace]);
    expect(liveShiftLimit.value, LiveShiftLimit.noSpace);
    await session.applyOptions();
    expect(await MpvProperties.read(player, 'cache-on-disk'), 'no');

    await player.open(Media('http://127.0.0.1:${server.port}/c.ts'),
        play: true);
    // Sin pantalla, media_kit deja el vídeo sin elegir: que se decodifique.
    await mpv.setProperty('vid', 'auto');
    Future<void> wait(double s) =>
        Future<void>.delayed(Duration(milliseconds: (s * 1000).round()));
    await wait(12);

    // Nada en disco.
    expect(root.listSync(recursive: true).whereType<File>(), isEmpty);
    final before = session.state.value!;
    expect(before.inMemory, isTrue);
    expect(before.canPause, isFalse);
    expect(before.atLive, isTrue);
    expect(before.available.inSeconds, greaterThanOrEqualTo(5));
    expect(before.available, lessThanOrEqualTo(liveShiftMemoryWindow));

    // Retroceder 5 s: dentro de lo que el motor tiene, sin reabrir.
    final pos0 = double.parse(await MpvProperties.read(player, 'time-pos'));
    await session.seekBehind(const Duration(seconds: 5));
    await wait(1.5);
    final pos1 = double.parse(await MpvProperties.read(player, 'time-pos'));
    expect(pos1, lessThan(pos0 - 2.5));
    await wait(2);
    final pos2 = double.parse(await MpvProperties.read(player, 'time-pos'));
    expect(pos2, greaterThan(pos1 + 1), reason: 'la imagen sigue');
    expect(session.state.value!.behind.inSeconds, inInclusiveRange(3, 6));

    // Y de vuelta al directo, con la misma conexión.
    await session.goLive();
    await wait(2.5);
    expect(session.state.value!.atLive, isTrue);
    expect(connections, 1);
    expect(root.listSync(recursive: true).whereType<File>(), isEmpty);
  }, timeout: const Timeout(Duration(seconds: 90)));
}
