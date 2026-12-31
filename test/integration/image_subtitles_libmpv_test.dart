// Subtítulos de imagen de punta a punta: la libmpv de Rensi compilada para Linux
// decodifica, exporta, y aquí se comprueba qué, dónde y cuándo. No necesita TV.
//
//   tool/motor/compilar.sh host && tool/motor/muestras.py <muestras>
//   RENSI_LIBMPV=<…>/salida/host/libmpv.so RENSI_MUESTRAS=<muestras> \
//     flutter test --dart-define=RENSI_MOTOR_PROPIO=true <este archivo>
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/playback/image_subtitles.dart';

final _libmpv = Platform.environment['RENSI_LIBMPV'] ?? '';
final _samples = Platform.environment['RENSI_MUESTRAS'] ?? '';

typedef _Seen = ({double at, List<Rect> rects, Size canvas});

void main() {
  final skip = !kOwnEngine || _libmpv.isEmpty || _samples.isEmpty
      ? 'faltan RENSI_MOTOR_PROPIO, RENSI_LIBMPV o RENSI_MUESTRAS'
      : null;

  setUpAll(() {
    if (skip != null) return;
    TestWidgetsFlutterBinding.ensureInitialized();
    MediaKit.ensureInitialized(libmpv: _libmpv);
  });

  late Player player;
  late ImageSubtitles images;
  final seen = <_Seen>[];

  /// Con cuánta antelación a su fotograma estaba listo cada uno, en ms.
  final ahead = <double>[];

  Future<void> command(List<String> args) =>
      (player.platform! as NativePlayer).command(args);

  Future<void> open(String file, {bool pgs = false}) async {
    player = Player();
    images = ImageSubtitles();
    seen.clear();
    ahead.clear();
    images.picture.addListener(() {
      final p = images.picture.value;
      if (p != null) ahead.add((p.showAt - ImageSubtitles.clock) / 1e6);
      seen.add((
        // El fotograma exacto con el que sale; al quitarse, la posición.
        at: p?.pts ?? player.state.position.inMilliseconds / 1000,
        rects: [for (final (_, r) in p?.parts ?? const <(ui.Image, Rect)>[]) r],
        canvas: p?.canvas ?? Size.zero,
      ));
    });
    for (final (k, v) in [
      ('vo', 'null'),
      ('ao', 'null'),
      ('vid', 'auto'), // media_kit lo deja en «no» sin controlador de vídeo
      ('sub-visibility', 'yes'),
      ('stretch-image-subs-to-screen', pgs ? 'yes' : 'no'),
    ]) {
      await command(['set', k, v]);
    }
    images.start(await player.handle);
    await player.open(Media('$_samples/$file'));
    final tracks = await player.stream.tracks
        .firstWhere((t) => t.subtitle.any((s) => s.id != 'no' && s.id != 'auto'))
        .timeout(const Duration(seconds: 10));
    await player.setSubtitleTrack(tracks.subtitle
        .firstWhere((s) => s.id != 'no' && s.id != 'auto'));
  }

  Future<void> close() async {
    images.dispose();
    await player.dispose();
  }

  Future<void> until(bool Function() done) async {
    final limit = Stopwatch()..start();
    while (!done() && limit.elapsed < const Duration(seconds: 15)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(done(), isTrue, reason: 'visto: $seen');
  }

  void near(Rect got, Rect want, [double by = 3]) {
    for (final (a, b) in [
      (got.left, want.left),
      (got.top, want.top),
      (got.right, want.right),
      (got.bottom, want.bottom),
    ]) {
      expect(a, closeTo(b, by), reason: '$got ≠ $want');
    }
  }

  test('PGS en una película 2.39:1: sitio, momento y color', () async {
    expect(ImageSubtitles.available, isTrue);
    await open('cine-pgs.mkv', pgs: true);
    await until(() => seen.length == 1);
    // En el lienzo completo, sobre la franja negra de abajo.
    expect(seen[0].canvas, const Size(1920, 1080));
    near(seen[0].rects.single, const Rect.fromLTWH(660, 960, 600, 80));
    final bytes = (await images.picture.value!.parts.single.$1
        .toByteData(format: ui.ImageByteFormat.rawRgba))!;
    int px(int x, int y, int c) => bytes.getUint8((y * 600 + x) * 4 + c);
    // Blanco opaco dentro; borde negro a media opacidad.
    expect([for (var c = 0; c < 4; c++) px(300, 40, c)],
        everyElement(greaterThan(250)));
    expect(px(1, 1, 3), closeTo(128, 2));
    expect(px(1, 1, 0), lessThan(5));

    await until(() => seen.length == 6);
    // Listos antes de que salga su fotograma, y no más de uno antes.
    debugPrint('antelación en ms: $ahead');
    expect(ahead, everyElement(inExclusiveRange(0, 42)));
    expect(seen.map((s) => s.rects.length), [1, 0, 2, 0, 1, 0]);
    near(seen[2].rects[1], const Rect.fromLTWH(100, 40, 300, 60));
    for (final (n, t) in [1.0, 2.0, 3.0, 4.0, 5.0, 7.5].indexed) {
      expect(seen[n].at, closeTo(t, n.isEven ? 0.05 : 0.25));
    }
    await close();
  }, skip: skip, timeout: const Timeout(Duration(seconds: 60)));

  test('saltos, desfase, apagar y otro título', () async {
    await open('cine-pgs.mkv', pgs: true);
    await until(() => seen.length == 1);
    // A mitad de un subtítulo que empezó antes.
    await player.seek(const Duration(milliseconds: 6000));
    await until(() => seen.last.rects.length == 1 && seen.last.at > 5.5);
    near(seen.last.rects.single, const Rect.fromLTWH(400, 900, 1120, 120));
    // Atrás, a un hueco: se quita.
    await player.seek(const Duration(milliseconds: 100));
    await until(() => seen.last.rects.isEmpty);
    // Con medio segundo de retraso, el primero sale en 1,5.
    seen.clear();
    await command(['set', 'sub-delay', '0.5']);
    await until(() => seen.isNotEmpty);
    expect(seen.first.at, closeTo(1.5, 0.05));
    // Apagarlos y volver a encenderlos con el subtítulo en pantalla.
    images.stop();
    expect(images.picture.value, isNull);
    images.start(await player.handle);
    await until(() => images.picture.value != null);
    // Otro título con el mismo reproductor: no arrastra nada.
    await player.open(Media('$_samples/vobsub.mkv'));
    await until(() => images.picture.value == null);
    await close();
  }, skip: skip, timeout: const Timeout(Duration(seconds: 60)));

  test('se puede cerrar con un subtítulo en pantalla, muchas veces', () async {
    for (var n = 0; n < 8; n++) {
      await open('cine-pgs.mkv', pgs: true);
      await until(() => seen.isNotEmpty);
      await close();
    }
  }, skip: skip, timeout: const Timeout(Duration(minutes: 2)));

  for (final (file, canvas, box) in [
    ('dvb-16x9.ts', const Size(1280, 720), const Rect.fromLTWH(440, 640, 400, 53)),
    // 4:3: el vídeo va centrado en un lienzo 16:9, y el subtítulo con él.
    ('dvb-4x3.ts', const Size(1024, 576), const Rect.fromLTWH(392, 512, 240, 43)),
    ('vobsub.mkv', const Size(1920, 1080), const Rect.fromLTWH(660, 960, 600, 80)),
  ]) {
    test(file, () async {
      await open(file);
      await until(() => seen.any((s) => s.rects.isNotEmpty));
      final first = seen.firstWhere((s) => s.rects.isNotEmpty);
      expect(first.canvas, canvas);
      // Relleno entero, no solo colocado: blanco opaco en todo el centro.
      final image = images.picture.value!.parts.first.$1;
      final bytes =
          (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      for (var y = 8; y < image.height - 8; y++) {
        final at = (y * image.width + image.width ~/ 2) * 4;
        expect([bytes.getUint8(at), bytes.getUint8(at + 3)],
            everyElement(greaterThan(225)),
            reason: 'fila $y');
      }
      near(first.rects.reduce((a, b) => a.expandToInclude(b)), box, 6);
      await close();
    }, skip: skip, timeout: const Timeout(Duration(seconds: 40)));
  }
}
