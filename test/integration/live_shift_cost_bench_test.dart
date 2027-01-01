// Lo que cuesta el retroceso en directo encendido frente a apagado, con el
// libmpv de verdad: abrir, cambiar de canal y cuánto escribe en disco.
//
// No es una prueba: son medidas para docs/dev/retroceso-directo.md. Solo corre
// con RENSI_BENCH=1 y dos canales de 70 s (6 y 12 Mb/s, TS 1080p):
//   RENSI_BENCH=1 RENSI_BENCH_6=/ruta/canal6.ts RENSI_BENCH_12=/ruta/canal12.ts \
//     flutter test test/integration/live_shift_cost_bench_test.dart
import 'dart:async';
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
  final env = Platform.environment;
  final on = env['RENSI_BENCH'] == '1';

  /// Un proveedor: 2 s de ráfaga y después a ritmo de emisión.
  Future<HttpServer> provider(Map<String, File> channels, int seconds) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) async {
      final file = channels[r.uri.pathSegments.last]!;
      final length = file.lengthSync();
      final perTick = length ~/ (seconds * 10) ~/ 188 * 188;
      final raf = file.openSync();
      r.response.headers.contentType = ContentType('video', 'mp2t');
      r.response.bufferOutput = false;
      try {
        r.response.add(raf.readSync(perTick * 20));
        await r.response.flush();
        while (true) {
          final chunk = raf.readSync(perTick);
          if (chunk.isEmpty) break;
          r.response.add(chunk);
          await r.response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      } catch (_) {
      } finally {
        raf.closeSync();
      }
    });
    return server;
  }

  test('abrir, zapear y escribir: encendido frente a apagado', () async {
    HttpOverrides.global = null;
    final six = File(env['RENSI_BENCH_6']!), twelve = File(env['RENSI_BENCH_12']!);
    final server = await provider({'a.ts': six, 'b.ts': six, 'c.ts': twelve}, 70);
    addTearDown(() => server.close(force: true));
    final root = Directory.systemTemp.createTempSync('retroceso_banco');
    addTearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    LiveShiftSession.directoryOverride = () async => root;
    addTearDown(() => LiveShiftSession.directoryOverride = null);
    addTearDown(() => liveShiftLimit.value = null);
    MediaKit.ensureInitialized();
    String url(String name) => 'http://127.0.0.1:${server.port}/$name';

    Future<Player> make() async {
      final player = Player();
      final mpv = player.platform as NativePlayer;
      await mpv.setProperty('ao', 'null');
      await mpv.setProperty('vo', 'null');
      for (final e in LiveBuffer.cacheOptions(seconds: 15).entries) {
        await mpv.setProperty(e.key, e.value);
      }
      return player;
    }

    /// Milisegundos desde pedir el canal hasta que la imagen avanza.
    Future<int> open(Player player, String name) async {
      final watch = Stopwatch()..start();
      await player.open(Media(url(name)), play: true);
      // Sin pantalla, media_kit deja el vídeo sin elegir: aquí se decodifica
      // (a `vo=null`) para que el coste sea el de un canal de verdad.
      await (player.platform as NativePlayer).setProperty('vid', 'auto');
      double? first;
      while (watch.elapsed < const Duration(seconds: 20)) {
        final pos = double.tryParse(await MpvProperties.read(player, 'time-pos'));
        final idle = await MpvProperties.read(player, 'core-idle');
        if (pos != null && idle == 'no') {
          first ??= pos;
          if (pos > first) return watch.elapsedMilliseconds;
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      return -1;
    }

    final opens = {false: <int>[], true: <int>[]};
    final zaps = {false: <int>[], true: <int>[]};
    for (var round = 0; round < (env['RENSI_BENCH_ROUNDS'] == null ? 6 : int.parse(env['RENSI_BENCH_ROUNDS']!)); round++) {
      for (final shift in [false, true]) {
        final player = await make();
        LiveShiftSession? session;
        if (shift) {
          session = (await LiveShiftSession.open(
            engine: MpvLiveShiftEngine(player, onReopen: () {}),
            minutes: 15,
            freeSpace: (_) async => 20 * gb,
          ))!;
          await session.applyOptions();
        }
        opens[shift]!.add(await open(player, 'a.ts'));
        await Future<void>.delayed(const Duration(seconds: 3));
        zaps[shift]!.add(await open(player, 'b.ts'));
        await Future<void>.delayed(const Duration(seconds: 1));
        await session?.dispose();
        await player.dispose();
      }
    }
    int median(List<int> v) => v.isEmpty ? -1 : (v.toList()..sort())[v.length ~/ 2];
    for (final shift in [false, true]) {
      // ignore: avoid_print
      print('BANCO retroceso=${shift ? 'encendido' : 'apagado'} '
          'abrir_ms=${opens[shift]} mediana=${median(opens[shift]!)} '
          'zapeo_ms=${zaps[shift]} mediana=${median(zaps[shift]!)}');
    }

    // Escritura continua: lo que crece el archivo en 40 s de reloj.
    for (final (name, mbps) in [('a.ts', 6), ('c.ts', 12)]) {
      final player = await make();
      final session = (await LiveShiftSession.open(
        engine: MpvLiveShiftEngine(player, onReopen: () {}),
        minutes: 15,
        freeSpace: (_) async => 20 * gb,
      ))!;
      await session.applyOptions();
      await open(player, name);
      await Future<void>.delayed(const Duration(seconds: 10));
      int bytes() => session.directory!
          .listSync()
          .whereType<File>()
          .fold(0, (a, f) => a + f.lengthSync());
      final b0 = bytes();
      final watch = Stopwatch()..start();
      await Future<void>.delayed(const Duration(seconds: 40));
      final grown = bytes() - b0;
      // ignore: avoid_print
      print('BANCO detalle pos=${await MpvProperties.read(player, 'time-pos')} '
          'archivos=${session.directory!.listSync().map((f) => '${f.path.split('/').last}:${f.statSync().size}').toList()} '
          'estado=${await MpvProperties.read(player, 'demuxer-cache-state')}');
      final perHour = grown / watch.elapsedMilliseconds * 3600000;
      // ignore: avoid_print
      print('BANCO escritura canal=${mbps}Mb/s '
          '${(grown / 1048576).toStringAsFixed(1)} MB en '
          '${(watch.elapsedMilliseconds / 1000).toStringAsFixed(1)} s = '
          '${(perHour / gb).toStringAsFixed(2)} GB/h '
          '(${(perHour / 1048576 / 60).toStringAsFixed(0)} MB/min)');
      await session.dispose();
      await player.dispose();
    }
  },
      skip: on ? false : 'medidas: solo con RENSI_BENCH=1',
      timeout: const Timeout(Duration(minutes: 10)));
}
