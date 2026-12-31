// Escribe los recursos de marca. No acaba en `_test.dart` a propósito: la suite
// no lo ejecuta. Uso: flutter test test/marca/generar_marca.dart
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';

import '../../tool/marca/generador.dart';
import '../design/design_harness.dart';
import '../fixtures/demo_catalog.dart';

void _escribir(String ruta, List<int> bytes) => File(ruta)
  ..parent.createSync(recursive: true)
  ..writeAsBytesSync(bytes);

void main() {
  setUpAll(loadDesignFonts);

  testWidgets('recursos', (tester) async {
    await tester.runAsync(() async {
      final marca = Marca();
      marca.vectores().forEach((r, x) => _escribir(r, x.codeUnits));
      for (final i in marca.imagenes()) {
        _escribir(i.ruta, await i.png());
      }
      Future<Uint8List> losa(int px) => marca
          .imagenes()
          .firstWhere((i) => i.ruta.endsWith('app_icon_$px.png'))
          .png();
      _escribir(
        'windows/runner/resources/app_icon.ico',
        codificarIco({
          for (final px in [16, 32, 64, 256])
            px: await losa(px),
        }),
      );
      // Alternativa de trazo recto, para elegir: no la usa nadie.
      final recto = Marca(monograma: 'monograma-recto');
      for (final (nombre, original) in [
        ('icono-trazo-recto', 'docs/marca/logo.png'),
        ('banner-trazo-recto', 'docs/marca/play-banner-tv-1280x720.png'),
      ]) {
        final i = recto.imagenes().firstWhere((i) => i.ruta == original);
        _escribir('docs/marca/alternativas/$nombre.png', await i.png());
      }
    });
  });

  testWidgets('cabecera de la ficha de tienda', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1024, 500);
    addTearDown(tester.view.reset);
    final clave = GlobalKey();
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      home: RepaintBoundary(
        key: clave,
        child: CustomPaint(
          painter: _Cabecera(Marca()),
          child: Material(
            type: MaterialType.transparency,
            child: Stack(children: [
            for (var i = 0; i < 3; i++)
              Positioned(
                left: 548.0 + i * 148,
                top: 147,
                width: 136,
                height: 204,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: RensiTitleArt(title: demoMovies[i].title),
                ),
              ),
            ]),
          ),
        ),
      ),
    ));
    await tester.runAsync(() async {
      final img = await (clave.currentContext!.findRenderObject()!
              as RenderRepaintBoundary)
          .toImage();
      final data = await img.toByteData();
      _escribir(
        'docs/marca/play-cabecera-1024x500.png',
        codificarPng(data!.buffer.asUint8List(), 1024, 500, alfa: false),
      );
    });
  });
}

class _Cabecera extends CustomPainter {
  _Cabecera(this.marca);
  final Marca marca;
  @override
  void paint(Canvas canvas, Size size) => marca.cabecera(canvas);
  @override
  bool shouldRepaint(_) => false;
}
