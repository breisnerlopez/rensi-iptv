import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/design/rensi_typography.dart';
import 'package:rensi_iptv/diagnostics/drawing_surface.dart';

/// Obliga al motor a guardar letras nuevas en cada cuadro, uno detrás de otro y con
/// las anteriores aún en pantalla, y comprueba que ninguna tanda se perdió.
///
/// Cada cuadro escribe la misma palabra con un tamaño que no se había usado: para el
/// motor son otras letras. Cada [perCheck] cuadros se vuelven a dibujar todas con lo
/// que tiene guardado y se mide su tinta.
class QaGlyphStress {
  QaGlyphStress({required this.scale});
  final double scale;

  static const perCheck = 120, perSurface = 960, columns = 8;
  static const cellWidth = 230, cellHeight = 40, visible = 6;
  static const word = 'Configurar una';

  int batches = 0, checks = 0, surfaces = 0;
  final broken = <int>[];
  final _tick = ValueNotifier(0);
  int _next = 0;

  static TextPainter _text(int n) => TextPainter(
        text: TextSpan(
          text: word,
          style: RensiType.tv.bodyStrong
              .copyWith(letterSpacing: 0)
              .apply(fontSizeDelta: n * 0.004 - 2),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

  /// La tanda [n] en la casilla [cell]. Misma fracción de píxel siempre: si no, serían
  /// otras letras.
  void _paint(Canvas canvas, int n, int cell) {
    final text = _text(n);
    canvas
      ..save()
      ..scale(scale);
    text.paint(
        canvas,
        Offset((cell % columns * cellWidth + 2) / scale,
            (cell ~/ columns * cellHeight + 1) / scale));
    canvas.restore();
    text.dispose();
  }

  Future<void> run(OverlayState overlay, Duration time) async {
    final entry = OverlayEntry(
        builder: (_) => Positioned.fill(
            child: CustomPaint(painter: _StressPainter(this, _tick))));
    overlay.insert(entry);
    final clock = Stopwatch()..start();
    try {
      while (clock.elapsed < time) {
        await refreshDrawingSurface(); // empieza sin letras guardadas
        surfaces++;
        _next = 0;
        while (_next < perSurface && clock.elapsed < time) {
          final from = _next;
          for (var i = 0; i < perCheck; i++) {
            _next++;
            _tick.value++;
            WidgetsBinding.instance.scheduleFrame();
            await WidgetsBinding.instance.endOfFrame;
          }
          batches += perCheck;
          await _check(from);
        }
      }
    } finally {
      entry.remove();
    }
  }

  Future<void> _check(int from) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    for (var i = 0; i < perCheck; i++) {
      _paint(canvas, from + i, i);
    }
    final picture = recorder.endRecording();
    const width = columns * cellWidth;
    const height = perCheck ~/ columns * cellHeight;
    final image = await picture.toImage(width, height);
    picture.dispose();
    final data = await image.toByteData();
    image.dispose();
    if (data == null) return;
    final ink = List.filled(perCheck, 0);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        ink[y ~/ cellHeight * columns + x ~/ cellWidth] +=
            data.getUint8((y * width + x) * 4 + 3);
      }
    }
    checks++;
    broken.addAll(short(ink).map((i) => from + i));
  }

  /// Tamaños vecinos pesan casi igual (salvo saltos de redondeo de un 5–10 %), y todas
  /// las letras de una tanda son nuevas: si se pierde, falta la palabra entera.
  static List<int> short(List<int> ink) => [
        for (var i = 0; i < ink.length; i++)
          if (ink[i] < 0.6 * _around(ink, i)) i,
      ];

  static int _around(List<int> ink, int i) {
    final from = (i - 5).clamp(0, ink.length - 11);
    return (ink.sublist(from, from + 11)..sort())[7];
  }
}

class _StressPainter extends CustomPainter {
  _StressPainter(this.stress, Listenable tick) : super(repaint: tick);
  final QaGlyphStress stress;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..drawRect(Offset.zero & size, Paint())
      ..scale(1 / stress.scale); // en píxeles, como la comprobación
    final last = stress._next - 1;
    for (var n = last; n >= 0 && n > last - QaGlyphStress.visible; n--) {
      stress._paint(canvas, n, n % QaGlyphStress.visible);
    }
  }

  @override
  bool shouldRepaint(_StressPainter old) => false;
}
