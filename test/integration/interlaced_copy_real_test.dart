// El detector de entrelazado con el relevo y el libmpv de verdad: lo que el
// relevo dice al pasar los bytes coincide con lo que el decodificador ve
// después, y lo dice antes de que haya imagen.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';
import 'package:rensi_iptv/services/mpv_properties.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    HttpOverrides.global = null;
    LiveRelay.allowLoopback = true;
    LiveRelay.forced = true;
    await LiveRelay.ready();
  });
  tearDown(() async {
    LiveRelay.onFields = null;
    await LiveRelay.stop();
    LiveRelay.allowLoopback = false;
    LiveRelay.forced = null;
  });

  /// Un canal que entrega [clip] en bucle, a trozos, como un proveedor.
  Future<HttpServer> canal(String clip) async {
    final bytes = File('test/fixtures/$clip').readAsBytesSync();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((r) async {
      r.response.headers.contentType = ContentType('video', 'mp2t');
      r.response.bufferOutput = false;
      const step = 188 * 40;
      try {
        for (var turn = 0; turn < 40; turn++) {
          for (var at = 0; at < bytes.length; at += step) {
            final end = at + step > bytes.length ? bytes.length : at + step;
            r.response.add(bytes.sublist(at, end));
            await r.response.flush();
            await Future<void>.delayed(const Duration(milliseconds: 40));
          }
        }
      } catch (_) {}
    });
    return server;
  }

  for (final (clip, interlaced) in const [
    ('directo_entrelazado.ts', true),
    ('directo_16s.ts', false),
  ]) {
    test(
        '$clip: el relevo dice ${interlaced ? 'entrelazado' : 'progresivo'} '
        'antes de la primera imagen, y el decodificador lo confirma', () async {
      final server = await canal(clip);
      final url = 'http://127.0.0.1:${server.port}/u/p/1';
      final owner = LiveRelay.newOwner();
      final clock = Stopwatch()..start();
      final verdicts = <(int, String, bool, Map<String, Object>)>[];
      int? toldAt;
      LiveRelay.onFields = (o, u, i, d) {
        toldAt ??= clock.elapsedMilliseconds;
        verdicts.add((o, u, i, d));
      };

      MediaKit.ensureInitialized();
      final player = Player();
      addTearDown(player.dispose);
      final mpv = player.platform as NativePlayer;
      await mpv.setProperty('ao', 'null');
      await mpv.setProperty('vo', 'null');
      await mpv.setProperty('hwdec', 'no');
      final local = LiveRelay.urlFor(url, owner: owner);
      expect(local, isNot(url), reason: 'va por el relevo');
      await player.open(Media(local), play: true);
      // media_kit deja el vídeo apagado hasta que alguien lo pinta.
      await mpv.setProperty('vid', 'auto');

      // Lo que ve el decodificador en el primer cuadro.
      var seen = '';
      int? frameAt;
      for (var i = 0; i < 200 && seen.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        seen = await MpvProperties.read(player, 'video-frame-info/interlaced');
        if (seen.isNotEmpty) frameAt = clock.elapsedMilliseconds;
      }
      expect(seen, interlaced ? 'yes' : 'no', reason: 'lo que dice mpv');
      expect(verdicts, hasLength(1));
      final (o, u, i, data) = verdicts.single;
      expect((o, u, i), (owner, url, interlaced));
      expect(data['primero'], 1);
      expect(toldAt, lessThan(frameAt!),
          reason: 'se sabe antes de que haya imagen');

      // El flujo sigue (el clip da vueltas): ni repite ni cambia de idea.
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(verdicts, hasLength(1));
      LiveRelay.closeOwner(owner);
    }, timeout: const Timeout(Duration(seconds: 60)));
  }

  test('cambiar quién pinta no reabre el flujo: el vídeo vuelve solo, con una '
      'sola conexión al proveedor', () async {
    final server = await canal('directo_entrelazado.ts');
    var connections = 0;
    final counting = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => counting.close(force: true));
    // Delante del canal, solo para contar las veces que se le pide.
    counting.listen((r) async {
      connections++;
      final c = HttpClient();
      final up = await (await c.getUrl(
              Uri.parse('http://127.0.0.1:${server.port}/u/p/1')))
          .close();
      r.response.headers.contentType = ContentType('video', 'mp2t');
      r.response.bufferOutput = false;
      try {
        await r.response.addStream(up);
      } catch (_) {
      } finally {
        c.close(force: true);
      }
    });
    final url = 'http://127.0.0.1:${counting.port}/u/p/1';
    final owner = LiveRelay.newOwner();
    MediaKit.ensureInitialized();
    final player = Player();
    addTearDown(player.dispose);
    final mpv = player.platform as NativePlayer;
    await mpv.setProperty('ao', 'null');
    await mpv.setProperty('vo', 'null');
    await mpv.setProperty('hwdec', 'no');
    await player.open(Media(LiveRelay.urlFor(url, owner: owner)), play: true);
    await mpv.setProperty('vid', 'auto');
    Future<double> frames() async =>
        double.tryParse(await MpvProperties.read(
            player, 'estimated-frame-number')) ??
        -1;
    Future<bool> painting() async {
      for (var i = 0; i < 100; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        if (await MpvProperties.read(player, 'video-frame-info/interlaced') ==
            'yes') {
          return true;
        }
      }
      return false;
    }

    expect(await painting(), isTrue);
    // Lo que hace el plano al soltarse y volver a engancharse.
    await mpv.setProperty('vid', 'no');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(await MpvProperties.read(player, 'video-frame-info/interlaced'), '');
    await mpv.setProperty('vid', 'auto');
    expect(await painting(), isTrue, reason: 'el vídeo vuelve sin reabrir');
    final before = await frames();
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(await frames(), greaterThan(before), reason: 'y sigue avanzando');
    expect(connections, 1);
    LiveRelay.closeOwner(owner);
  }, timeout: const Timeout(Duration(seconds: 60)));

  // El remedio de la cadencia (`live_cadence.dart`) con el libmpv de verdad:
  // ponerlo y anclar con el canal abierto no corta ni reabre nada.
  test('re-temporizar con el canal abierto: sigue la imagen a su cadencia, con '
      'una sola conexión, y se puede quitar', () async {
    final server = await canal('directo_16s.ts');
    var connections = 0;
    final counting = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => counting.close(force: true));
    counting.listen((r) async {
      connections++;
      final c = HttpClient();
      final up = await (await c.getUrl(
              Uri.parse('http://127.0.0.1:${server.port}/u/p/1')))
          .close();
      r.response.headers.contentType = ContentType('video', 'mp2t');
      r.response.bufferOutput = false;
      try {
        await r.response.addStream(up);
      } catch (_) {
      } finally {
        c.close(force: true);
      }
    });
    final url = 'http://127.0.0.1:${counting.port}/u/p/1';
    final owner = LiveRelay.newOwner();
    MediaKit.ensureInitialized();
    final player = Player();
    addTearDown(player.dispose);
    final mpv = player.platform as NativePlayer;
    await mpv.setProperty('ao', 'null');
    await mpv.setProperty('vo', 'null');
    await mpv.setProperty('hwdec', 'no');
    await player.open(Media(LiveRelay.urlFor(url, owner: owner)), play: true);
    await mpv.setProperty('vid', 'auto');
    Future<double> lee(String name) async =>
        double.tryParse(await MpvProperties.read(player, name)) ?? -1;
    Future<void> hasta(Future<bool> Function() ok, String que) async {
      for (var i = 0; i < 200; i++) {
        if (await ok()) return;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      fail('no llegó: $que');
    }

    await hasta(() async => await lee('time-pos') > 0.5, 'imagen');
    final fps = await lee('container-fps');
    expect(fps, 5, reason: 'la cadencia con la que mpv creó el decodificador');

    // Lo que hace el reproductor al saber la cabecera.
    await mpv.command(['set', 'correct-pts', 'no']);
    expect(await MpvProperties.read(player, 'correct-pts'), 'no');
    final before = await lee('time-pos');
    await hasta(() async => await lee('time-pos') > before + 1,
        'la imagen sigue en caliente');
    // Volver a anclar: conmutar, sin saltos.
    await mpv.command(['set', 'correct-pts', 'yes']);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await mpv.command(['set', 'correct-pts', 'no']);
    final anchored = await lee('time-pos');
    await hasta(() async => await lee('time-pos') > anchored + 1,
        'la imagen sigue tras anclar');
    expect(await MpvProperties.read(player, 'seeking'), 'no');
    final clock = Stopwatch()..start();
    final from = await lee('time-pos');
    await Future<void>.delayed(const Duration(seconds: 3));
    final advanced = await lee('time-pos') - from;
    expect(advanced, closeTo(clock.elapsedMilliseconds / 1000, 0.6),
        reason: 're-temporizado va a tiempo real');
    expect(await lee('estimated-vf-fps'), closeTo(fps, 0.05));

    // Y al quitarlo (otro canal): sigue.
    await mpv.command(['set', 'correct-pts', 'yes']);
    final after = await lee('time-pos');
    await hasta(() async => await lee('time-pos') > after + 1, 'sigue al quitarlo');
    expect(connections, 1, reason: 'nada de esto vuelve a pedir al proveedor');
    LiveRelay.closeOwner(owner);
  }, timeout: const Timeout(Duration(seconds: 90)));
}
