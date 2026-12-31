// Los recursos de marca del repositorio son los que dibuja tool/marca, y
// cumplen lo que piden los lanzadores. Si falla «al día»:
//   flutter test test/marca/generar_marca.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';

import '../../tool/marca/generador.dart';

typedef Pixeles = ({int w, int h, List<int> rgba});

Future<Pixeles> leer(String ruta) async {
  final codec = await ui.instantiateImageCodec(File(ruta).readAsBytesSync());
  final img = (await codec.getNextFrame()).image;
  final data = await img.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
  return (w: img.width, h: img.height, rgba: data!.buffer.asUint8List());
}

/// Fracción de píxeles que se apartan más de [tol] en algún canal.
double distintos(List<int> a, List<int> b, {int tol = 24}) {
  var n = 0;
  for (var i = 0; i < a.length; i += 4) {
    // Lo transparente no tiene color que comparar.
    if (a[i + 3] < 8 && b[i + 3] < 8) continue;
    for (var k = 0; k < 4; k++) {
      if ((a[i + k] - b[i + k]).abs() > tol) {
        n++;
        break;
      }
    }
  }
  return n / (a.length / 4);
}

void main() {
  const res = 'android/app/src/main/res';
  const resQa = 'android/app/src/qa/res';
  final marca = Marca();

  test('los colores son los del sistema de diseño', () {
    expect(MarcaColor.bg, RensiColors.dark().bg);
    expect(MarcaColor.crema, RensiColors.dark().focus);
    expect(MarcaColor.terracota, RensiAccents.terracotta.accentInk);
    String hex(Color c) =>
        '#${(c.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0').toUpperCase()}';
    final colores = File('$res/values/colors.xml').readAsStringSync();
    expect(colores, contains('ic_launcher_background">${hex(MarcaColor.terracota)}<'));
    expect(colores, contains('rensi_bg">${hex(MarcaColor.bg)}<'));
    expect(File('$resQa/values/colors.xml').readAsStringSync(),
        contains('ic_launcher_background">${hex(MarcaColor.qa)}<'));
  });

  test('los vectores están al día', () {
    marca.vectores().forEach((ruta, xml) =>
        expect(File(ruta).readAsStringSync(), xml, reason: ruta));
  });

  testWidgets('las imágenes están al día', (tester) async {
    await tester.runAsync(() async {
      for (final i in marca.imagenes()) {
        final hay = await leer(i.ruta);
        expect((hay.w, hay.h), (i.ancho, i.alto), reason: i.ruta);
        // Los bordes suavizados varían entre máquinas; el dibujo, no.
        expect(distintos(hay.rgba, await i.rgba()), lessThan(0.01),
            reason: i.ruta);
      }
    });
  });

  testWidgets('banner: 16:9, opaco, con aire y sin el rojo antiguo',
      (tester) async {
    await tester.runAsync(() async {
      for (final (dir, qa) in [(res, false), (resQa, true)]) {
        for (final (d, w) in [('xhdpi', 320), ('xxhdpi', 480), ('xxxhdpi', 640)]) {
          final b = await leer('$dir/drawable-$d/tv_banner.png');
          expect((b.w, b.h), (w, w * 9 ~/ 16));
          final borde = (8 * w / 320).round();
          for (var y = 0; y < b.h; y++) {
            for (var x = 0; x < b.w; x++) {
              final p = (y * b.w + x) * 4;
              final (r, g, bl) = (b.rgba[p], b.rgba[p + 1], b.rgba[p + 2]);
              expect(b.rgba[p + 3], 255);
              expect(r > 200 && g < 60 && bl < 60, isFalse, reason: 'rojo');
              if (x < borde || y < borde || x >= b.w - borde || y >= b.h - borde) {
                expect((r, g, bl), (0x0C, 0x0A, 0x09), reason: '$dir $d $x,$y');
              }
              if (!qa) expect(bl > r + 20, isFalse, reason: 'color de QA');
            }
          }
        }
      }
    });
  });

  test('el motivo del icono cabe en lo que ningún lanzador recorta', () {
    for (final qa in [false, true]) {
      const lado = Rect.fromLTWH(0, 0, 108, 108);
      for (final (t, o, s) in marca.piezas(lado, qa: qa, escala: 62 / 88.56)) {
        final r = o & Size(t.box.width * s, t.box.height * s);
        for (final p in [r.topLeft, r.topRight, r.bottomLeft, r.bottomRight]) {
          expect((p - lado.center).distance, lessThanOrEqualTo(33),
              reason: 'qa: $qa');
        }
      }
    }
  });

  test('icono adaptativo con capa monocroma; arranque sin blanco', () {
    final icono =
        File('$res/mipmap-anydpi-v26/ic_launcher.xml').readAsStringSync();
    expect(icono, contains('<monochrome'));
    for (final v in ['values', 'values-night', 'values-v31', 'values-night-v31']) {
      final xml = File('$res/$v/styles.xml').readAsStringSync();
      expect(xml, contains('@drawable/launch_background'), reason: v);
      expect(xml, contains('windowBackground">@color/rensi_bg<'), reason: v);
      expect(xml.contains('windowSplashScreenBackground">@color/rensi_bg<'),
          v.endsWith('v31'),
          reason: v);
    }
    expect(Directory('$res/drawable-v21').existsSync(), isFalse,
        reason: 'taparía el arranque de drawable/');
  });
}
