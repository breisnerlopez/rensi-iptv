// El retroceso con el libmpv de verdad y un colchón de 60 s: después de que
// el recortador libere el principio del archivo, saltar al punto más antiguo
// que se ofrece tiene que dar imagen, no un tramo ya liberado.
//
// Dura unos 3 min (hay que dejar pasar la ventana). El canal se genera con el
// `mpv` de la máquina; sin él, la prueba se salta.
//
// El canal es solo SONIDO, a propósito. Este reproductor de prueba no tiene
// salida de vídeo y `media_kit` no elige pista de vídeo sin ella: del canal
// con imagen y sonido de antes solo se leía el sonido. Y aquel canal salía
// distinto según la carga de la máquina: el `mpv` que lo codifica ajusta los
// tiempos del vídeo a lo que tarda (saltos de 30 s, 210 a 410 s de reloj para
// 270 s), el proveedor de abajo repartía por bytes, el motor se quedaba sin
// adelanto y la prueba fallaba sin que el retroceso tuviera culpa. Solo
// sonido sale idéntico siempre; aun así se comprueba su reloj antes de
// usarlo, y el proveedor reparte por ese reloj (no por bytes).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/playback/live_buffer.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift_session.dart';
import 'package:rensi_iptv/services/mpv_properties.dart';

const gb = 1024 * 1024 * 1024;
const seconds = 270;
const burst = 60;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('colchón de 60 s: el punto más antiguo tras recortar se ve', () async {
    HttpOverrides.global = null;
    final tmp = Directory.systemTemp.createTempSync('retroceso_antiguo');
    addTearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });
    final clipFile = File('${tmp.path}/canal.ts');
    try {
      await Process.run('mpv', [
        '--no-config',
        '--really-quiet',
        'av://lavfi:sine=frequency=440:sample_rate=48000',
        '--no-video',
        '--length=$seconds',
        '--o=${clipFile.path}',
        '--of=mpegts',
        '--oac=aac',
        // ~240 kb/s con el envoltorio: algo más que el canal de antes (150).
        '--oacopts=b=160k',
      ]).timeout(const Duration(seconds: 90));
    } catch (_) {}
    if (!clipFile.existsSync() || clipFile.lengthSync() < 500 * 1024) {
      markTestSkipped('sin mpv para generar el canal');
      return;
    }
    final clip = clipFile.readAsBytesSync();
    // El reloj del canal (PCR): dónde empieza cada instante, en bytes.
    final marks = pcrMarks(clip);
    expect(marks.length, greaterThan(seconds),
        reason: 'preparación: el canal generado no trae reloj');
    final length = marks.last.$2 - marks.first.$2;
    var jump = 0.0;
    for (var i = 1; i < marks.length; i++) {
      final step = marks[i].$2 - marks[i - 1].$2;
      if (step < 0) jump = double.infinity;
      if (step > jump) jump = step;
    }
    // Si esto falla, lo roto es el canal de la prueba, no el retroceso.
    expect(length, closeTo(seconds, 2),
        reason: 'preparación: el canal generado no dura lo pedido');
    expect(jump, lessThan(1),
        reason: 'preparación: el canal generado tiene saltos de reloj');
    var mark = 0;
    // Hasta qué byte llega lo emitido a los [ms] del canal (no retrocede).
    int byte(int ms) {
      final at = marks.first.$2 + ms / 1000;
      while (mark + 1 < marks.length && marks[mark + 1].$2 <= at) {
        mark++;
      }
      return mark + 1 < marks.length ? marks[mark].$1 : clip.length;
    }

    // Un proveedor: ráfaga de [burst] s al conectar y luego a tiempo real.
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((r) async {
      r.response.headers.contentType = ContentType('video', 'mp2t');
      r.response.bufferOutput = false;
      final clock = Stopwatch()..start();
      var sent = 0;
      try {
        while (sent < clip.length) {
          final until = byte(clock.elapsedMilliseconds + burst * 1000);
          if (until > sent) {
            r.response.add(clip.sublist(sent, until));
            await r.response.flush();
            sent = until;
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        await Future<void>.delayed(const Duration(seconds: 30));
      } catch (_) {}
    });

    final root = Directory('${tmp.path}/cache')..createSync();
    LiveShiftSession.directoryOverride = () async => root;
    addTearDown(() => LiveShiftSession.directoryOverride = null);

    MediaKit.ensureInitialized();
    final player = Player(
        configuration:
            const PlayerConfiguration(logLevel: MPVLogLevel.warn));
    final problems = <String>[];
    player.stream.log.listen((l) => problems.add('${l.prefix}: ${l.text}'));
    final mpv = player.platform as NativePlayer;
    await mpv.setProperty('ao', 'null');
    await mpv.setProperty('vo', 'null');
    // El directo con colchón de 60 s, como lo deja el reproductor.
    for (final e in LiveBuffer.cacheOptions(seconds: 60).entries) {
      await mpv.setProperty(e.key, e.value);
    }
    addTearDown(() => LiveBuffer.cacheOptions(seconds: 15));
    final session = (await LiveShiftSession.open(
      engine: MpvLiveShiftEngine(player, onReopen: () {}),
      minutes: 1,
      freeSpace: (_) async => 20 * gb,
    ))!;
    await session.applyOptions();
    await player.open(Media('http://127.0.0.1:${server.port}/c.ts'),
        play: true);
    Future<void> wait(double s) =>
        Future<void>.delayed(Duration(milliseconds: (s * 1000).round()));
    Future<double> read(String p) async =>
        double.tryParse(await MpvProperties.read(player, p)) ?? -1;

    // Hasta que se haya liberado el principio y la ventana esté entera.
    final clock = Stopwatch()..start();
    while (clock.elapsed.inSeconds < 190 &&
        (session.trimmer.freedBytes < 64 * 1024 ||
            (session.state.value?.available.inSeconds ?? 0) < 60)) {
      await wait(1);
    }
    expect(session.trimmer.freedBytes, greaterThan(64 * 1024),
        reason: 'se liberó el principio del archivo');
    final shift = session.state.value!;
    expect(shift.available, const Duration(seconds: 60));
    // El motor va por delante lo que dejó la ráfaga.
    final lead = await read('demuxer-cache-duration');
    expect(lead, greaterThan(40));

    problems.clear();
    final live = await read('time-pos');
    await session.seekBehind(shift.available);
    await wait(4);
    final at = await read('time-pos');
    expect(at, inInclusiveRange(live - 60 - 3, live - 60 + 8),
        reason: 'está en el punto más antiguo');
    await wait(4);
    final later = await read('time-pos');
    expect(later - at, inInclusiveRange(3, 5.5), reason: 'y se ve seguido');
    expect(session.state.value!.behind.inSeconds, inInclusiveRange(52, 62));
    expect(problems, isEmpty, reason: 'sin errores de lectura ni de imagen');

    await session.dispose();
    await player.dispose();
  }, timeout: const Timeout(Duration(seconds: 330)));
}

/// Las marcas de reloj (PCR) de un MPEG-TS: (byte donde está, segundos).
List<(int, double)> pcrMarks(List<int> ts) {
  final marks = <(int, double)>[];
  for (var i = 0; i + 188 <= ts.length; i += 188) {
    if (ts[i] != 0x47) continue;
    final adaptation = (ts[i + 3] >> 4) & 2 != 0;
    if (!adaptation || ts[i + 4] < 7 || ts[i + 5] & 0x10 == 0) continue;
    final base = (ts[i + 6] << 25) |
        (ts[i + 7] << 17) |
        (ts[i + 8] << 9) |
        (ts[i + 9] << 1) |
        (ts[i + 10] >> 7);
    marks.add((i, base / 90000));
  }
  return marks;
}
