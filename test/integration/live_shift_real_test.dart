// El retroceso en directo con el libmpv de verdad: caché en disco en su
// carpeta, salto dentro de lo guardado, liberar espacio y grabar lo ya visto.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/playback/timeshift/hole_punch.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift_session.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/services/mpv_properties.dart';
import 'package:shared_preferences/shared_preferences.dart';

const gb = 1024 * 1024 * 1024;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// Un canal de 16 s servido a ritmo de emisión; cada conexión, desde el principio.
  Future<HttpServer> canal() async {
    final clip = File('test/fixtures/directo_16s.ts').readAsBytesSync();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((r) async {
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
    return server;
  }

  test('se acaba el sitio con el canal abierto: mpv deja de escribir en disco',
      () async {
    HttpOverrides.global = null;
    final server = await canal();
    final root = Directory.systemTemp.createTempSync('retroceso_lleno');
    addTearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    LiveShiftSession.directoryOverride = () async => root;
    addTearDown(() => LiveShiftSession.directoryOverride = null);

    MediaKit.ensureInitialized();
    final player = Player();
    final mpv = player.platform as NativePlayer;
    await mpv.setProperty('ao', 'null');
    await mpv.setProperty('vo', 'null');
    await mpv.setProperty('cache', 'yes');
    await mpv.setProperty('cache-on-disk', 'no');
    await mpv.setProperty('cache-pause', 'no');
    final media = Media('http://127.0.0.1:${server.port}/c.ts');
    var free = 20 * gb;
    var reopened = 0;
    final notices = <LiveShiftNotice>[];
    // Lo mismo que hace el reproductor: reabrir el canal, y nada más.
    final session = (await LiveShiftSession.open(
      engine: MpvLiveShiftEngine(player, onReopen: () {
        reopened++;
        unawaited(player.open(media, play: true));
      }),
      minutes: 15,
      freeSpace: (_) async => free,
      onNotice: notices.add,
    ))!;
    await session.applyOptions();
    await player.open(media, play: true);
    Future<void> wait(double s) =>
        Future<void>.delayed(Duration(milliseconds: (s * 1000).round()));
    List<File> files() =>
        session.directory!.listSync().whereType<File>().toList();

    await wait(6);
    expect(files(), hasLength(1), reason: 'la caché empezó en disco');
    expect(session.state.value, isNotNull);

    // Otra cosa llena la memoria del aparato.
    free = 300 * 1024 * 1024;
    for (var i = 0; i < 40 && !session.exhausted; i++) {
      await wait(0.5);
    }
    expect(session.exhausted, isTrue);
    expect(notices, [LiveShiftNotice.noSpace]);
    expect(reopened, 1);
    expect(session.state.value, isNull);

    // El canal se reabrió ya con la caché en memoria: no hay archivo, ni
    // vuelve a aparecer mientras sigue la imagen.
    await wait(6);
    expect(await MpvProperties.read(player, 'cache-on-disk'), 'no');
    expect(files(), isEmpty);
    final pos0 = double.parse(await MpvProperties.read(player, 'time-pos'));
    await wait(4);
    final pos1 = double.parse(await MpvProperties.read(player, 'time-pos'));
    expect(pos1, greaterThan(pos0 + 2), reason: 'el canal sigue viéndose');
    expect(files(), isEmpty);
    expect(reopened, 1);

    await session.dispose();
    await player.dispose();
    await wait(1);
    expect(root.listSync(), isEmpty);
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('un canal de 16 s: guarda en disco, retrocede, libera y graba',
      () async {
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    final clip = File('test/fixtures/directo_16s.ts').readAsBytesSync();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((r) async {
      r.response.headers.contentType = ContentType('video', 'mp2t');
      r.response.bufferOutput = false;
      // A ritmo de emisión: 16 s de vídeo en 16 s de reloj.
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

    final dir = Directory.systemTemp.createTempSync('retroceso_real');
    final recs = Directory.systemTemp.createTempSync('grabaciones_real');
    addTearDown(() {
      for (final d in [dir, recs]) {
        if (d.existsSync()) d.deleteSync(recursive: true);
      }
    });
    LiveShiftSession.directoryOverride = () async => dir;
    addTearDown(() => LiveShiftSession.directoryOverride = null);
    final dvr = DvrService.instance
      ..internalDirectory = (() async => recs)
      ..freeSpace = (_) async => 20 * gb;
    addTearDown(() => dvr.internalDirectory = null);

    MediaKit.ensureInitialized();
    final player = Player();
    final mpv = player.platform as NativePlayer;
    await mpv.setProperty('ao', 'null');
    await mpv.setProperty('vo', 'null');
    await mpv.setProperty('cache', 'yes');
    await mpv.setProperty('cache-on-disk', 'no');
    await mpv.setProperty('cache-pause', 'no');

    final session = (await LiveShiftSession.open(
      engine: MpvLiveShiftEngine(player, onReopen: () {}),
      minutes: 15,
      freeSpace: (_) async => 20 * gb,
    ))!;
    await session.applyOptions();
    expect(await MpvProperties.read(player, 'cache-on-disk'), 'yes');

    await player.open(
        Media('http://127.0.0.1:${server.port}/c.ts'),
        play: true);
    Future<void> wait(double s) =>
        Future<void>.delayed(Duration(milliseconds: (s * 1000).round()));
    await wait(12);

    // 1. La caché está en NUESTRA carpeta, en disco.
    final files = session.directory!.listSync().whereType<File>().toList();
    expect(files, hasLength(1), reason: 'archivo de caché de mpv');
    final cache = files.single;
    expect(cache.lengthSync(), greaterThan(20000));

    // 2. Hay retroceso disponible y la imagen va en el borde.
    final before = session.state.value!;
    expect(before.available.inSeconds, greaterThanOrEqualTo(5));

    // 3. Retroceder 5 s mueve la imagen dentro de lo guardado, sin reabrir.
    final pos0 = double.parse(await MpvProperties.read(player, 'time-pos'));
    await session.seekBehind(const Duration(seconds: 5));
    await wait(1.5);
    final pos1 = double.parse(await MpvProperties.read(player, 'time-pos'));
    expect(pos1, lessThan(pos0 - 2.5));
    await wait(2);
    expect(session.state.value!.atLive, isFalse);
    expect(session.state.value!.behind.inSeconds, inInclusiveRange(3, 6));

    // 4. Grabar conserva lo ya guardado: el archivo trae más de lo que dura
    //    la grabación.
    final problem = await dvr.record(player,
        channelName: 'Canal 1',
        fromPts: session.oldestPts,
        kept: session.state.value!.available);
    expect(problem, isNull);
    expect(dvr.since.value, isNotNull);
    await wait(2);
    final saved = await dvr.stop(player);
    expect(saved, isNotNull);
    final size = File(saved!).lengthSync();
    // 2 s de este canal son ~13 KB; con lo guardado, varias veces más.
    expect(size, greaterThan(40000), reason: 'incluye lo anterior a pulsar');
    final list = await dvr.list();
    expect(list.single.title, 'Canal 1');
    expect(await dvr.delete(list.single), isTrue);
    expect(await dvr.list(), isEmpty);

    // 4b. Sin sitio no empieza; y si se acaba grabando, para sola y lo guarda.
    dvr.freeSpace = (_) async => 900 * 1024 * 1024;
    expect(await dvr.record(player, channelName: 'Canal 1'),
        DvrProblem.noSpace);
    expect(dvr.isRecording, isFalse);
    var left = 20 * gb;
    dvr
      ..freeSpace = ((_) async => left)
      ..watchEvery = const Duration(milliseconds: 300);
    final stopped = <DvrProblem>[];
    dvr.onStopped = (problem, _) => stopped.add(problem);
    addTearDown(() => dvr.onStopped = null);
    expect(await dvr.record(player, channelName: 'Canal 2'), isNull);
    await wait(0.8);
    expect(dvr.isRecording, isTrue);
    left = 500 * 1024 * 1024;
    await wait(1);
    expect(dvr.isRecording, isFalse);
    expect(stopped, [DvrProblem.noSpace]);
    expect(dvr.since.value, isNull);

    // 5. Volver al directo: un salto, no una reapertura.
    await session.goLive();
    await wait(3);
    expect(session.state.value!.atLive, isTrue);

    // 6. El sistema de archivos deja liberar el principio del archivo.
    final length = cache.lengthSync();
    final puncher = HolePuncher();
    expect(await puncher.punch(cache.path, 0, 8192), isTrue);
    expect(await puncher.punch(cache.path, 8192, 4096), isTrue);
    puncher.close();
    expect(cache.lengthSync(), length);

    // 7. Al cerrar, mpv borra su archivo.
    await session.dispose();
    await player.dispose();
    await wait(6.5);
    expect(dir.listSync(), isEmpty);
  }, timeout: const Timeout(Duration(seconds: 90)));
}
