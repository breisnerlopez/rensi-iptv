import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';

import 'design_harness.dart';

const _top = Color(0xFFFF0000), _bottom = Color(0xFF0000FF);

/// Una carátula con el borde de arriba rojo y el de abajo azul: si se recorta,
/// uno de los dos no sale.
Future<ImageProvider> _striped(WidgetTester tester, Size size) async {
  final bytes = await tester.runAsync(() async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF00FF00));
    final band = size.height * .1;
    canvas.drawRect(
        Rect.fromLTWH(0, 0, size.width, band), Paint()..color = _top);
    canvas.drawRect(
        Rect.fromLTWH(0, size.height - band, size.width, band),
        Paint()..color = _bottom);
    final image = await recorder
        .endRecording()
        .toImage(size.width.round(), size.height.round());
    return (await image.toByteData(format: ui.ImageByteFormat.png))!;
  });
  return MemoryImage(bytes!.buffer.asUint8List());
}

final _boundary = GlobalKey();

Future<void> _pump(WidgetTester tester, Widget child, ImageProvider image,
    Size surface) async {
  await pumpDesign(
      tester, Center(child: RepaintBoundary(key: _boundary, child: child)),
      surface: surface);
  await tester.runAsync(
      () => precacheImage(image, tester.element(find.byKey(_boundary))));
  await tester.pump();
}

/// Colores que se ven en la columna central de la imagen.
Future<Set<Color>> _column(WidgetTester tester) async {
  final box = _boundary.currentContext!.findRenderObject()!
      as RenderRepaintBoundary;
  final art = tester.getRect(find.byType(RensiArtwork));
  final origin = tester.getTopLeft(find.byKey(_boundary));
  final seen = <Color>{};
  await tester.runAsync(() async {
    final image = await box.toImage();
    final data = (await image.toByteData())!;
    final x = (art.center.dx - origin.dx).round();
    for (var y = (art.top - origin.dy).ceil();
        y < (art.bottom - origin.dy).floor();
        y++) {
      final i = (y * image.width + x) * 4;
      seen.add(Color.fromARGB(255, data.getUint8(i), data.getUint8(i + 1),
          data.getUint8(i + 2)));
    }
  });
  return seen;
}

void main() {
  setUpAll(loadDesignFonts);

  for (final (name, surface) in [
    ('TV', tvSurface),
    ('móvil', phoneSurface),
  ]) {
    testWidgets('$name: carátula vertical en tarjeta apaisada, entera',
        (tester) async {
      final image = await _striped(tester, const Size(200, 300));
      await _pump(
          tester,
          RensiLandscapeCard(
              title: 'Vertical', imageProvider: image, onPressed: () {}),
          image,
          surface);
      expect(await _column(tester), containsAll([_top, _bottom]));
      expect(tester.takeException(), isNull);
    });

    testWidgets('$name: una imagen 16:9 sigue llenando la tarjeta',
        (tester) async {
      final image = await _striped(tester, const Size(320, 180));
      await _pump(
          tester,
          RensiLandscapeCard(
              title: 'Apaisada', imageProvider: image, onPressed: () {}),
          image,
          surface);
      final art = tester.getSize(find.byType(RensiArtwork));
      expect(art.width / art.height, closeTo(16 / 9, .01));
      expect(await _column(tester), containsAll([_top, _bottom]));
    });

    testWidgets('$name: el logo de un canal en un póster no se recorta',
        (tester) async {
      final image = await _striped(tester, const Size(300, 200));
      await _pump(
          tester,
          RensiPosterCard(
              title: 'Canal', logo: true, imageProvider: image, onPressed: () {}),
          image,
          surface);
      expect(await _column(tester), containsAll([_top, _bottom]));
      // Entero también a lo ancho, con aire.
      final art = tester.getRect(find.byType(RensiArtwork));
      final logo = tester.getRect(find.descendant(
          of: find.byType(RensiArtwork), matching: find.byType(Image)));
      expect(logo.left - art.left, greaterThanOrEqualTo(8));
      expect(art.right - logo.right, greaterThanOrEqualTo(8));
      expect(tester.widget<Image>(find.byType(Image)).fit, BoxFit.contain);
    });
  }
}
