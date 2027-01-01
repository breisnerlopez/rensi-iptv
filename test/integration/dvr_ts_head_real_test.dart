// El principio de una grabación hecha al vuelo: tras ordenarlo, el archivo
// empieza en una imagen completa y el libmpv de verdad lo abre sin errores de
// decodificación (los que hacen que el reproductor cambie de decodificador).
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/services/dvr/ts_head.dart';

const packet = 188;

int pidOf(Uint8List d, int i) => ((d[i + 1] & 0x1f) << 8) | d[i + 2];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  final clip = File('test/fixtures/directo_dos_pistas.ts').readAsBytesSync();

  setUpAll(MediaKit.ensureInitialized);
  setUp(() => dir = Directory.systemTemp.createTempSync('ts_head'));
  tearDown(() => dir.deleteSync(recursive: true));

  /// Como graba el relevo: las tablas y, detrás, el canal desde el paquete
  /// [from] (cualquiera: a mitad de un grupo de imágenes).
  Uint8List recording(int from, {bool flags = true}) {
    final out = BytesBuilder();
    for (final want in [0, null]) {
      for (var i = 0; i < clip.length; i += packet) {
        final pid = pidOf(clip, i);
        if (want == 0 ? pid == 0 : pid != 0 && pid < 0x1fff && _isPmt(clip, i)) {
          out.add(Uint8List.sublistView(clip, i, i + packet));
          break;
        }
      }
    }
    final body = Uint8List.fromList(
        Uint8List.sublistView(clip, from * packet, clip.length));
    if (!flags) {
      // Un proveedor que no marca los puntos de entrada en el TS.
      for (var i = 0; i < body.length; i += packet) {
        if ((body[i + 3] >> 4) & 2 != 0 && body[i + 4] > 0) {
          body[i + 5] &= ~0x40;
        }
      }
    }
    out.add(body);
    return out.toBytes();
  }

  /// Los avisos de decodificación del vídeo al reproducir [path] entero.
  Future<(List<String>, Duration)> play(String path) async {
    final player = Player(
        configuration: const PlayerConfiguration(logLevel: MPVLogLevel.warn));
    final problems = <String>[];
    player.stream.log.listen((l) {
      // Quejas de los decodificadores: de vídeo y de sonido.
      if (l.prefix.contains('ffmpeg/video') ||
          l.prefix.contains('ffmpeg/audio') ||
          l.text.contains('Error decoding')) {
        problems.add('${l.prefix}: ${l.text.trim()}');
      }
    });
    final mpv = player.platform as NativePlayer;
    await mpv.setProperty('ao', 'null');
    await mpv.setProperty('vo', 'null');
    await mpv.setProperty('cache-on-disk', 'no');
    await player.open(Media(path), play: true);
    final wait = Stopwatch()..start();
    while (player.state.duration == Duration.zero &&
        wait.elapsed.inSeconds < 10) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    final duration = player.state.duration;
    await player.setRate(16);
    while (!player.state.completed && wait.elapsed.inSeconds < 25) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await player.dispose();
    return (problems, duration);
  }

  for (final flags in [true, false]) {
    test(
        'empezando a mitad de un grupo de imágenes '
        '(${flags ? 'con' : 'sin'} marca de entrada en el TS): se anula el '
        'vídeo suelto y mpv lo abre limpio', () async {
      // Se busca un arranque que de verdad sea «a mitad»: que mpv se queje.
      final total = clip.length ~/ packet;
      var from = total ~/ 5;
      File file;
      List<String> before;
      while (true) {
        file = File('${dir.path}/g$from.ts')
          ..writeAsBytesSync(recording(from, flags: flags));
        before = (await play(file.path)).$1;
        // El final cortado también da un aviso; el del principio son más.
        if (before.any((l) => l.contains('no frame')) || from > total ~/ 2) {
          break;
        }
        from += 37;
      }
      expect(before.where((l) => l.contains('no frame')), isNotEmpty,
          reason: 'sin ordenar, el principio da errores de decodificación');
      final original = file.readAsBytesSync();

      expect(await tidyTsHead(file.path), TsHeadResult.trimmed);
      final tidy = file.readAsBytesSync();
      expect(tidy.length, original.length, reason: 'no cambia de tamaño');
      final (:pmt, :video, :offset) = firstCleanVideoPacket(original)!;
      expect(offset, greaterThan(2 * packet));
      // Lo último de cada pista (a medias): también relleno.
      final lastStart = <int, int>{};
      for (var i = 0; i < original.length; i += packet) {
        final pid = pidOf(original, i);
        if (pid >= 0x20 && pid != pmt && pid != 0x1fff &&
            original[i + 1] & 0x40 != 0) {
          lastStart[pid] = i;
        }
      }
      expect(lastStart.length, 3, reason: 'vídeo y dos pistas de sonido');
      final lastFrame = lastStart[video]!;
      expect(lastFrame, greaterThan(offset));
      var nulled = 0, tail = 0;
      for (var i = 0; i < tidy.length; i += packet) {
        expect(tidy[i], 0x47);
        final was = pidOf(original, i);
        final loose = was == video && i < offset;
        final cut = lastStart[was] != null && i >= lastStart[was]!;
        if (loose || cut) {
          expect(pidOf(tidy, i), 0x1fff, reason: 'suelto: relleno');
          loose ? nulled++ : tail++;
        } else {
          // Tablas, sonido y todo lo de en medio, intactos.
          expect(Uint8List.sublistView(tidy, i, i + packet),
              Uint8List.sublistView(original, i, i + packet));
        }
      }
      expect(nulled, greaterThan(0));
      expect(tail, greaterThanOrEqualTo(3));

      final (after, duration) = await play(file.path);
      expect(after, isEmpty,
          reason: 'ni al principio ni al final: ningún error de decodificación');
      expect(duration.inSeconds, greaterThan(20), reason: 'sigue entero');
      // Ordenarlo otra vez no hace nada.
      // Ordenarlo otra vez no toca el principio (y del final solo se lleva
      // otro fotograma).
      expect(await tidyTsHead(file.path), TsHeadResult.clean);
      final again = file.readAsBytesSync();
      expect(Uint8List.sublistView(again, 0, lastFrame ~/ 2),
          Uint8List.sublistView(tidy, 0, lastFrame ~/ 2));
    }, timeout: const Timeout(Duration(seconds: 120)));
  }

  test('lo que no se reconoce no se toca', () async {
    final noise = File('${dir.path}/ruido.ts')
      ..writeAsBytesSync(List.generate(4000, (i) => i % 251));
    expect(await tidyTsHead(noise.path), TsHeadResult.unknown);
    expect(noise.readAsBytesSync(), List.generate(4000, (i) => i % 251));
    // TS sin tablas: tampoco.
    final bare = Uint8List.sublistView(clip, 400 * packet, 900 * packet);
    final untabled = Uint8List.fromList(bare);
    for (var i = 0; i < untabled.length; i += packet) {
      if (pidOf(untabled, i) == 0) untabled[i + 2] = 0x11; // sin PAT
    }
    final f = File('${dir.path}/sin_tablas.ts')..writeAsBytesSync(untabled);
    expect(await tidyTsHead(f.path), TsHeadResult.unknown);
    expect(f.readAsBytesSync(), untabled);
    expect(await tidyTsHead('${dir.path}/no_existe.ts'), TsHeadResult.unknown);
  });
}

/// El paquete en [i] lleva una tabla PMT (empieza sección con table_id 2).
bool _isPmt(Uint8List d, int i) {
  if (d[i + 1] & 0x40 == 0) return false;
  final control = (d[i + 3] >> 4) & 3;
  if (control & 1 == 0) return false;
  var at = i + 4;
  if (control & 2 != 0) at += 1 + d[i + 4];
  if (at + 2 >= i + packet) return false;
  return d[at + 1 + d[at]] == 2;
}
