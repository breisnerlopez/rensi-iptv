import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';

import '../navigation/nav_harness.dart';

/// En TV la carátula se pinta ya redondeada, sin recorte ni capa.
void main() {
  setUp(setUpHarness);
  tearDown(tearDownHarness);

  testWidgets('misma imagen: centrada, a sangre y con las esquinas redondas',
      (t) async {
    // 300×100, tercios rojo, verde y azul: en un hueco cuadrado, solo verde.
    late Uint8List png;
    await t.runAsync(() async {
      final r = ui.PictureRecorder();
      final c = Canvas(r);
      const colors = [Color(0xFFFF0000), Color(0xFF00FF00), Color(0xFF0000FF)];
      for (var i = 0; i < 3; i++) {
        c.drawRect(
            Rect.fromLTWH(i * 100, 0, 100, 100), Paint()..color = colors[i]);
      }
      final image = await r.endRecording().toImage(300, 100);
      png = (await image.toByteData(format: ui.ImageByteFormat.png))!
          .buffer
          .asUint8List();
    });
    final key = GlobalKey();
    final provider = MemoryImage(png);
    await pumpAt(
        t,
        Align(
          alignment: Alignment.topLeft,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: RepaintBoundary(
              key: key,
              child: SizedBox.square(
                dimension: 90,
                child: RensiArtwork(
                    url: null, title: 'X', imageProvider: provider),
              ),
            ),
          ),
        ),
        tv960);
    await t.runAsync(() => precacheImage(provider, key.currentContext!));
    await t.pump();
    expect(find.byType(ClipRRect), findsNothing);
    late ByteData data;
    await t.runAsync(() async {
      final image =
          await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary)
              .toImage();
      data = (await image.toByteData())!;
    });
    int at(int x, int y) => data.getUint32((y * 90 + x) * 4);
    expect(at(0, 0) & 0xff, 0, reason: 'esquina transparente');
    for (final p in [(45, 45), (3, 45), (86, 45), (45, 3), (45, 86)]) {
      expect(at(p.$1, p.$2), 0x00ff00ff, reason: '$p');
    }
    expect(t.takeException(), isNull);
  });

  // La versión recortada (la de siempre, fuera de la TV) es la referencia.
  for (final (name, radius, alpha) in [
    ('opaca', 6.0, 1.0),
    ('con transparencia', 6.0, 0.4),
    ('sin redondear', 0.0, 1.0),
  ]) {
    testWidgets('se ve igual que recortada: $name', (t) async {
      late Uint8List png;
      await t.runAsync(() async {
        final r = ui.PictureRecorder();
        Canvas(r).drawRect(
            const Rect.fromLTWH(0, 0, 110, 165),
            Paint()
              ..color = const Color(0xFF3070C0).withValues(alpha: alpha));
        final image = await r.endRecording().toImage(110, 165);
        png = (await image.toByteData(format: ui.ImageByteFormat.png))!
            .buffer
            .asUint8List();
      });
      Future<ByteData> draw(bool tv) async {
        await t.runAsync(() async {
          await tearDownHarness();
          await setUpHarness(tv: tv);
        });
        final key = GlobalKey();
        final provider = MemoryImage(png);
        await pumpAt(
            t,
            Center(
              child: RepaintBoundary(
                key: key,
                child: SizedBox(
                  width: 110,
                  height: 165,
                  child: RensiArtwork(
                      url: null,
                      title: 'X',
                      radius: radius,
                      imageProvider: provider),
                ),
              ),
            ),
            tv960);
        await t.runAsync(() => precacheImage(provider, key.currentContext!));
        await t.pump();
        expect(find.byType(ClipRRect), tv ? findsNothing : findsOneWidget);
        late ByteData data;
        await t.runAsync(() async {
          final image = await (key.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage(pixelRatio: 2);
          data = (await image.toByteData())!;
        });
        expect(t.takeException(), isNull);
        return data;
      }

      final flat = await draw(true);
      final clipped = await draw(false);
      var worst = 0, off = 0;
      for (var i = 0; i < flat.lengthInBytes; i++) {
        final d = (flat.getUint8(i) - clipped.getUint8(i)).abs();
        if (d > worst) worst = d;
        if (d > 8) off++;
      }
      // ignore: avoid_print
      print('[medida] $name: diferencia máx. $worst, $off componentes > 8');
      expect(off, lessThan(200), reason: 'solo el suavizado de las esquinas');
    });
  }
}
