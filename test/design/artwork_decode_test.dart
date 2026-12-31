import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';

import 'design_harness.dart';

/// Ninguna tarjeta decodifica más píxeles de los que pinta: los logos de los
/// proveedores llegan a 2000 px, y en una TV de 32 bits eso cierra la app.
void main() {
  late Directory tmp;
  setUpAll(() async {
    await loadDesignFonts();
    tmp = Directory.systemTemp.createTempSync('artwork_decode');
  });
  tearDownAll(() => tmp.deleteSync(recursive: true));

  Future<void> check(WidgetTester tester, Size original, Size surface,
      Widget Function(String url) card) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => tmp.path);
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    final server = (await tester.runAsync(() async {
      HttpOverrides.global = null;
      final recorder = ui.PictureRecorder();
      Canvas(recorder)
          .drawRect(Offset.zero & original, Paint()..color = Colors.green);
      final image = await recorder
          .endRecording()
          .toImage(original.width.round(), original.height.round());
      final bytes =
          (await image.toByteData(format: ui.ImageByteFormat.png))!
              .buffer
              .asUint8List();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) => r.response
        ..headers.contentType = ContentType('image', 'png')
        ..add(bytes)
        ..close());
      return server;
    }))!;
    await pumpDesign(
        tester, Center(child: card('http://127.0.0.1:${server.port}/i.png')),
        surface: surface);
    List<ui.Image> painted() => [
          for (final r in tester.widgetList<RawImage>(
              find.byWidgetPredicate((w) => w is RawImage)))
            if (r.image != null) r.image!,
        ];
    for (var i = 0; i < 400; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
      // La imagen, no solo su fondo de 12 px.
      if (i > 5 && painted().any((p) => p.width > 12)) break;
    }
    final images = painted();
    expect(images.any((p) => p.width > 12), isTrue, reason: 'no cargó');
    final limit = tester.getSize(find.byType(RensiArtwork)).width *
        tester.view.devicePixelRatio;
    for (final i in images) {
      expect(i.width, lessThanOrEqualTo(limit.ceil()),
          reason: '$original en $surface');
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    await tester.runAsync(() => server.close(force: true));
  }

  // Todo en una prueba: la caché de imágenes es una sola y se queda con el
  // reloj de la primera que la usa.
  testWidgets('logos y tarjetas apaisadas, en TV y móvil', (t) async {
    for (final surface in [tvSurface, phoneSurface]) {
      await check(t, const Size(2000, 1200), surface,
          (u) => RensiPosterCard(
              title: 'x', imageUrl: u, logo: true, onPressed: () {}));
      await check(t, const Size(2000, 1200), surface,
          (u) => RensiLandscapeCard(
              title: 'x', imageUrl: u, logo: true, onPressed: () {}));
      for (final original in const [Size(2000, 3000), Size(3840, 2160)]) {
        await check(t, original, surface,
            (u) =>
                RensiLandscapeCard(title: 'x', imageUrl: u, onPressed: () {}));
      }
    }
    await t.pump(const Duration(minutes: 1)); // la limpieza de la caché
  });
}
