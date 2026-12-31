import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/design/rensi_typography.dart';

/// Busca letras que el motor de dibujo dejó en blanco.
///
/// En alguna TV, con Impeller sobre Vulkan, a veces faltan letras hasta cerrar la
/// app. El motor guarda cada letra ya dibujada por tipo, tamaño, grosor y cuarto de
/// píxel; si una se guardó vacía, sale vacía siempre. Aquí se vuelven a pedir las de
/// los estilos de TV, en sus cuatro posiciones, y se mide la tinta de cada una.
class GlyphSheet {
  GlyphSheet({required this.scale, this.textScaler = TextScaler.noScaling});

  /// Píxeles por dp de la pantalla: la letra guardada depende de ello.
  final double scale;
  final TextScaler textScaler;

  static const String letters = 'abcdefghijklmnopqrstuvwxyz'
      'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789áéíóúñüÁÉÍÓÚÑ';
  static const int columns = 60, cellWidth = 32, cellHeight = 40;

  static final Map<String, TextStyle> styles = {
    'bodyStrong': RensiType.tv.bodyStrong,
    'label700': RensiType.tv.label.weight(700),
    'body': RensiType.tv.body,
    'badge': RensiType.tv.badge,
  };

  static final int cells = styles.length * letters.length * 4;
  static final int width = columns * cellWidth;
  static final int height = (cells / columns).ceil() * cellHeight;

  /// Solo en QA (`glyphs-break`): las `e` salen en blanco, como en la TV, hasta que se
  /// recree la superficie de dibujo.
  static bool sabotaged = false;

  /// Pinta la hoja en píxeles físicos, en blanco.
  void paint(Canvas canvas) {
    var n = 0;
    for (final style in styles.values) {
      for (final letter in letters.split('')) {
        final text = TextPainter(
          // Sin color propio, el texto sale blanco.
          text: TextSpan(text: letter, style: style),
          textDirection: TextDirection.ltr,
          textScaler: textScaler,
        )..layout();
        for (var quarter = 0; quarter < 4; quarter++, n++) {
          canvas
            ..save()
            ..scale(scale);
          if (!sabotaged || letter != 'e') {
            text.paint(
                canvas,
                Offset((n % columns * cellWidth + 2 + quarter / 4 + 0.01) / scale,
                    (n ~/ columns * cellHeight + 1) / scale));
          }
          canvas.restore();
        }
        text.dispose();
      }
    }
  }

  /// Letras en blanco, como `bodyStrong:C`. Las dibuja el mismo motor, con las
  /// mismas letras guardadas que la pantalla.
  Future<List<String>> broken() async {
    final recorder = ui.PictureRecorder();
    paint(Canvas(recorder));
    final picture = recorder.endRecording();
    final image = await picture.toImage(width, height);
    picture.dispose();
    final data = await image.toByteData();
    image.dispose();
    // Contar son dos millones de puntos: fuera del hilo de la interfaz.
    return data == null ? const [] : blanks(await compute(inkOf, data));
  }

  /// Tinta (alfa) de cada casilla de una imagen RGBA de [width] píxeles de ancho.
  static List<int> inkOf(ByteData rgba) {
    final ink = List.filled(cells, 0);
    for (var y = 0; y < height; y++) {
      final row = y ~/ cellHeight * columns;
      for (var x = 0; x < width; x++) {
        final cell = row + x ~/ cellWidth;
        if (cell < cells) ink[cell] += rgba.getUint8((y * width + x) * 4 + 3);
      }
    }
    return ink;
  }

  /// Una letra pesa casi lo mismo en sus cuatro posiciones: la que se queda muy
  /// por debajo de las otras, o todas a cero, está rota.
  static List<String> blanks(List<int> ink) {
    final names = styles.keys.toList();
    final found = <String>{};
    for (var g = 0; g < cells; g += 4) {
      final four = ink.sublist(g, g + 4);
      final most = four.reduce((a, b) => a > b ? a : b);
      if (four.any((v) => v == 0 || v < most * 0.4)) {
        final n = g ~/ 4;
        found.add('${names[n ~/ letters.length]}:${letters[n % letters.length]}');
      }
    }
    return found.toList();
  }
}

/// La hoja, en la pantalla de verdad: para contarla en una captura.
class GlyphSheetPainter extends CustomPainter {
  const GlyphSheetPainter(this.sheet);
  final GlyphSheet sheet;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..drawRect(Offset.zero & size, Paint())
      ..scale(1 / sheet.scale);
    sheet.paint(canvas);
  }

  @override
  bool shouldRepaint(GlyphSheetPainter old) => false;
}
