import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/image_subtitles.dart';

/// Bloque como el de `sub/rensi_export.c`: cada parte, de un solo color BGRA.
Uint8List _block(int w, int h, List<(Rect, int, int, List<int>)> parts) {
  final pixels = parts.fold(0, (n, p) => n + p.$2 * p.$3 * 4);
  final size = 40 + parts.length * 32 + pixels;
  final d = ByteData(size);
  void i32(int at, num v) => d.setInt32(at, v.toInt(), Endian.host);
  i32(0, 0x32425352);
  i32(4, size);
  i32(8, w);
  i32(12, h);
  i32(16, parts.length);
  d.setFloat64(24, 1.5, Endian.host);
  var offset = 40 + parts.length * 32;
  for (final (n, (r, pw, ph, color)) in parts.indexed) {
    final at = 40 + n * 32;
    for (final (k, v)
        in [r.left, r.top, r.width, r.height, pw, ph, offset].indexed) {
      i32(at + k * 4, v);
    }
    for (var i = 0; i < pw * ph * 4; i++) {
      d.setUint8(offset + i, color[i % 4]);
    }
    offset += pw * ph * 4;
  }
  return d.buffer.asUint8List();
}

void main() {
  test('lee el bloque de mpv', () {
    final f = ImageSubtitleFrame.parse(_block(1920, 1080, [
      (const Rect.fromLTWH(660, 960, 600, 80), 4, 2, [1, 2, 3, 4]),
      (const Rect.fromLTWH(-5, 40, 300, 60), 1, 1, [9, 8, 7, 6]),
    ]))!;
    expect(f.canvas, const Size(1920, 1080));
    expect(f.pts, 1.5);
    expect(f.parts.first.rect, const Rect.fromLTWH(660, 960, 600, 80));
    expect(f.parts.first.pixels, hasLength(32));
    expect(f.parts.last.rect.left, -5);
    expect(f.parts.last.pixels, [9, 8, 7, 6]);
    expect(ImageSubtitleFrame.parse(_block(1920, 1080, []))!.parts, isEmpty);
  });

  test('un bloque roto no se lee', () {
    Uint8List broken(void Function(ByteData d) change) {
      final b = _block(1920, 1080, [
        (const Rect.fromLTWH(0, 0, 10, 10), 4, 2, [1, 2, 3, 4]),
      ]);
      change(ByteData.sublistView(b));
      return b;
    }

    for (final b in [
      Uint8List(10),
      broken((d) => d.setInt32(0, 0)),
      broken((d) => d.setInt32(4, 99999, Endian.host)),
      broken((d) => d.setInt32(8, 0)),
      broken((d) => d.setInt32(16, 5000, Endian.host)),
      broken((d) => d.setInt32(56, 5000, Endian.host)),
      broken((d) => d.setInt32(64, 90, Endian.host)),
    ]) {
      expect(ImageSubtitleFrame.parse(b), isNull);
    }
  });

  test('de fábrica está apagado', () {
    expect(kOwnEngine, isFalse);
    expect(ImageSubtitles.available, isFalse);
    final images = ImageSubtitles()..start(1);
    expect(images.running, isFalse);
    images.dispose();
  }, skip: kOwnEngine);

  testWidgets('pinta cada trozo en su sitio, sube los de abajo y se borra',
      (tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(960, 540);
    addTearDown(tester.view.reset);
    final images = ImageSubtitles();
    final lift = ValueNotifier<double>(0);
    final key = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(
      key: key,
      child: ColoredBox(
        color: const Color(0xFF000000),
        child: ImageSubtitleView(picture: images.picture, lift: lift),
      ),
    ));

    Future<Color Function(int, int)> look() async {
      await tester.pump();
      final data = await tester.runAsync(() async {
        final image = await (key.currentContext!.findRenderObject()!
                as RenderRepaintBoundary)
            .toImage();
        return image.toByteData(format: ui.ImageByteFormat.rawRgba);
      });
      return (x, y) {
        final at = (y * 960 + x) * 4;
        return Color.fromARGB(255, data!.getUint8(at), data.getUint8(at + 1),
            data.getUint8(at + 2));
      };
    }

    Future<void> show(List<(Rect, int, int, List<int>)> parts) =>
        tester.runAsync(() =>
            images.show(ImageSubtitleFrame.parse(_block(1920, 1080, parts))!));

    const black = Color(0xFF000000);
    // Rojo opaco abajo, y arriba verde a media opacidad (ya multiplicado).
    await show([
      (const Rect.fromLTWH(660, 960, 600, 80), 8, 8, [0, 0, 255, 255]),
      (const Rect.fromLTWH(100, 40, 300, 60), 8, 8, [0, 128, 0, 128]),
    ]);
    var at = await look();
    expect(at(480, 500), const Color(0xFFFF0000));
    expect(at(480, 470), black);
    expect(at(125, 35), const Color(0xFF008000));
    expect(at(480, 530), black);

    // Con los controles puestos, solo sube el de abajo.
    lift.value = 100;
    at = await look();
    expect(at(480, 400), const Color(0xFFFF0000));
    expect(at(480, 500), black);
    expect(at(125, 35), const Color(0xFF008000));

    await show([]);
    at = await look();
    expect(images.picture.value, isNull);
    expect(at(480, 400), black);
    images.dispose();
  });

  testWidgets('gana siempre el último, aunque otro tarde más en prepararse',
      (tester) async {
    final images = ImageSubtitles();
    ImageSubtitleFrame frame(double x) => ImageSubtitleFrame.parse(_block(
        1920, 1080, [(Rect.fromLTWH(x, 0, 10, 10), 4, 4, [0, 0, 255, 255])]))!;
    await tester.runAsync(() => Future.wait([
          images.show(frame(1)),
          images.show(frame(2)),
          images.show(frame(3)),
        ]));
    expect(images.picture.value!.parts.single.$2.left, 3);
    // Una ráfaga más rápida que el aparato: se ven algunos, en orden, y el último.
    final seen = <double>[];
    void note() => seen.add(images.picture.value!.parts.single.$2.left);
    images.picture.addListener(note);
    await tester.runAsync(() async {
      for (var x = 10; x < 58; x++) {
        unawaited(images.show(frame(x.toDouble())));
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      await images.show(frame(58));
    });
    images.picture.removeListener(note);
    expect(seen.length, greaterThan(3));
    expect(seen, orderedEquals([...seen]..sort()));
    expect(seen.last, 58);
    // Apagar mientras se prepara no deja nada en pantalla.
    await tester.runAsync(() async {
      final pending = images.show(frame(4));
      images.stop();
      await pending;
    });
    expect(images.picture.value, isNull);
    images.dispose();
  });
}
