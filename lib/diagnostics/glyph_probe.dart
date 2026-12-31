import 'dart:math' as math;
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
///
/// Va por trozos pequeños con un respiro entre ellos: ni la interfaz ni el dibujo se
/// paran más de un momento.
class GlyphSheet {
  GlyphSheet({
    required this.scale,
    this.textScaler = TextScaler.noScaling,
    String? languageCode,
  }) : letters = [...latin, ...?_extra[languageCode]] {
    // Holgura para la letra más ancha en negrita: que no pise la casilla vecina.
    final em = textScaler.scale(14) * scale;
    cellWidth = (em * 1.1).ceil() + 2;
    cellHeight = (em * 20 / 14).ceil() + 1;
    columns = width ~/ cellWidth;
  }

  /// Píxeles por dp de la pantalla: la letra guardada depende de ello.
  final double scale;

  /// El tamaño de texto con el que pinta la app, no solo el del sistema.
  final TextScaler textScaler;
  final List<String> letters;
  late final int cellWidth, cellHeight, columns;

  static final List<String> latin = ('abcdefghijklmnopqrstuvwxyz'
          'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789áéíóúñüÁÉÍÓÚÑ')
      .split('');

  /// Lo que añade cada idioma. El chino no cabe: ahí solo se miran cifras y latín.
  static final Map<String, List<String>> _extra = {
    'tr': 'çğıöşÇĞİÖŞ'.split(''),
    'de': 'äößÄÖ'.split(''),
    'fr': 'àâçèêëîïôùûÀÇÈÊ'.split(''),
    'pt': 'àâãçêôõÃÇÕ'.split(''),
    'ru': 'абвгдеёжзийклмнопрстуфхцчшщъыьэюя'
            'АБВГДЕЖЗИКЛМНОПРСТУФХЦЧШЩЭЮЯ'
        .split(''),
    // Suelta y unida por los dos lados: son dibujos distintos.
    'ar': [
      for (final c in 'ابتثجحخدذرزسشصضطظعغفقكلمنهويةىأإآءئؤ'.split('')) ...[
        c,
        if (!'اأإآءدذرزوؤةى'.contains(c)) '\u200d$c\u200d',
      ],
    ],
    'hi': 'अआइईउऊएऐओऔकखगघचछजझटठडढणतथदधनपफबभमयरलवशषसह'.split(''),
  };

  static final Map<String, TextStyle> styles = {
    'bodyStrong': RensiType.tv.bodyStrong,
    'label700': RensiType.tv.label.weight(700),
    'body': RensiType.tv.body,
    'badge': RensiType.tv.badge,
  };

  static const int width = 1920, _lettersPerPart = 12;
  static const Duration _breath = Duration(milliseconds: 16);

  int get glyphs => styles.length * letters.length;
  int get parts => (glyphs / _lettersPerPart).ceil();
  int get partHeight => (_lettersPerPart * 4 / columns).ceil() * cellHeight;

  String nameOf(int glyph) =>
      '${styles.keys.elementAt(glyph ~/ letters.length)}:'
      '${letters[glyph % letters.length].replaceAll('\u200d', '')}';

  /// Solo en QA (`glyphs-break`): las `e` salen en blanco hasta que se recree la
  /// superficie de dibujo. No toca lo guardado por el motor; `glyphs-lose`, sí.
  static bool sabotaged = false;

  /// Pinta el trozo [part] en píxeles físicos, en blanco.
  void paint(Canvas canvas, int part) {
    final from = part * _lettersPerPart;
    final to = math.min(from + _lettersPerPart, glyphs);
    var cell = 0;
    for (var glyph = from; glyph < to; glyph++) {
      final letter = letters[glyph % letters.length];
      final text = TextPainter(
        // Sin color propio, el texto sale blanco.
        text: TextSpan(
            text: letter,
            style: styles.values.elementAt(glyph ~/ letters.length)),
        textDirection: TextDirection.ltr,
        textScaler: textScaler,
      )..layout();
      for (var quarter = 0; quarter < 4; quarter++, cell++) {
        if (sabotaged && letter == 'e') continue;
        canvas
          ..save()
          ..scale(scale);
        text.paint(
            canvas,
            Offset((cell % columns * cellWidth + 2 + quarter / 4 + 0.01) / scale,
                (cell ~/ columns * cellHeight + 1) / scale));
        canvas.restore();
      }
      text.dispose();
    }
  }

  /// Letras en blanco, como `bodyStrong:C`. Las dibuja el mismo motor, con las
  /// mismas letras guardadas que la pantalla. Nulo si [stop] pidió dejarlo.
  Future<GlyphLook?> look({bool Function()? stop}) async {
    var uiMost = 0, uiAll = 0, gpuMost = 0, gpuAll = 0;
    final images = <ByteData>[];
    final clock = Stopwatch();
    for (var part = 0; part < parts; part++) {
      if (part > 0) await Future<void>.delayed(_breath);
      if (stop?.call() ?? false) return null;
      clock
        ..reset()
        ..start();
      final recorder = ui.PictureRecorder();
      paint(Canvas(recorder), part);
      final picture = recorder.endRecording();
      final painted = clock.elapsedMicroseconds;
      final image = await picture.toImage(width, partHeight);
      picture.dispose();
      final data = await image.toByteData();
      image.dispose();
      final drawn = clock.elapsedMicroseconds - painted;
      uiAll += painted;
      uiMost = math.max(uiMost, painted);
      gpuAll += drawn;
      gpuMost = math.max(gpuMost, drawn);
      if (data == null) return const GlyphLook([], 'sin-imagen');
      images.add(data);
    }
    clock.reset();
    // Contar son un millón de puntos: fuera del hilo de la interfaz.
    final ink = await compute(_inkOf, (images, cellWidth, cellHeight, columns));
    String ms(int us) => (us / 1000).toStringAsFixed(1);
    return GlyphLook(
        blanks(ink.sublist(0, glyphs * 4)),
        'trozos=$parts ui_max=${ms(uiMost)} ui=${ms(uiAll)} '
        'dibujo_max=${ms(gpuMost)} dibujo=${ms(gpuAll)} '
        'aparte=${clock.elapsedMilliseconds}');
  }

  /// Tinta (alfa) de cada casilla de las imágenes RGBA.
  static List<int> _inkOf((List<ByteData>, int, int, int) job) {
    final (images, cellWidth, cellHeight, columns) = job;
    const cells = _lettersPerPart * 4;
    final ink = List.filled(images.length * cells, 0);
    for (final (part, rgba) in images.indexed) {
      for (var y = 0; y < rgba.lengthInBytes ~/ (4 * width); y++) {
        final row = y ~/ cellHeight * columns;
        for (var x = 0; x < columns * cellWidth; x++) {
          final cell = row + x ~/ cellWidth;
          if (cell < cells) {
            ink[part * cells + cell] += rgba.getUint8((y * width + x) * 4 + 3);
          }
        }
      }
    }
    return ink;
  }

  /// Una letra pesa casi lo mismo en sus cuatro posiciones: la que se queda muy
  /// por debajo de las otras, o todas a cero, está rota.
  List<String> blanks(List<int> ink) {
    final found = <String>{};
    for (var g = 0; g < ink.length; g += 4) {
      final four = ink.sublist(g, g + 4);
      final most = four.reduce(math.max);
      if (four.any((v) => v == 0 || v < most * 0.4)) found.add(nameOf(g ~/ 4));
    }
    return found.toList();
  }
}

/// Lo visto en una mirada y lo que costó: `ui` para la interfaz, `dibujo` ocupa el
/// hilo de dibujo y `aparte` no estorba. En ms; `_max` es el peor trozo.
class GlyphLook {
  const GlyphLook(this.broken, this.cost);
  final List<String> broken;
  final String cost;
}

/// La hoja, en la pantalla de verdad: para mirarla en una captura.
class GlyphSheetPainter extends CustomPainter {
  const GlyphSheetPainter(this.sheet);
  final GlyphSheet sheet;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..drawRect(Offset.zero & size, Paint())
      ..scale(1 / sheet.scale);
    for (var part = 0; part < sheet.parts; part++) {
      sheet.paint(canvas, part);
      canvas.translate(0, sheet.partHeight.toDouble());
    }
  }

  @override
  bool shouldRepaint(GlyphSheetPainter old) => false;
}
