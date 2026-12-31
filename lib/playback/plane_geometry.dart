import 'dart:math' as math;
import 'dart:ui' show Rect, Size;

import 'package:flutter/painting.dart' show BoxFit;

/// Rectángulo del plano, en píxeles físicos, dentro de una ventana de tamaño
/// [window] para un vídeo cuyo tamaño de pantalla (con la proporción de píxel ya
/// aplicada) es [video].
///
/// Con [BoxFit.cover] y compañía el rectángulo se sale de la ventana a
/// propósito: el compositor recorta lo que sobra.
///
/// [overscan] es la fracción que se reserva por lado (0 = nada).
Rect planeRect({
  required Size window,
  required Size video,
  BoxFit fit = BoxFit.contain,
  double overscan = 0,
}) {
  final w = window.width * (1 - 2 * overscan);
  final h = window.height * (1 - 2 * overscan);
  if (w <= 0 || h <= 0) return Rect.zero;
  if (video.width <= 0 || video.height <= 0) {
    return _centered(window, w, h);
  }
  final sx = w / video.width;
  final sy = h / video.height;
  final (double kx, double ky) = switch (fit) {
    BoxFit.contain => (math.min(sx, sy), math.min(sx, sy)),
    BoxFit.cover => (math.max(sx, sy), math.max(sx, sy)),
    BoxFit.fill => (sx, sy),
    BoxFit.fitWidth => (sx, sx),
    BoxFit.fitHeight => (sy, sy),
    BoxFit.none => (1.0, 1.0),
    BoxFit.scaleDown => (
        math.min(1.0, math.min(sx, sy)),
        math.min(1.0, math.min(sx, sy)),
      ),
  };
  var rw = video.width * kx;
  var rh = video.height * ky;
  // Una banda de menos de 2 px no es una banda: es un redondeo (1722×720 en una
  // caja de 1.78 no, pero 1920×1088 sí). Llenar evita una línea negra fina.
  if ((rw - w).abs() < 2) rw = w;
  if ((rh - h).abs() < 2) rh = h;
  return _centered(window, rw, rh);
}

Rect _centered(Size window, double w, double h) {
  // Enteros y pares: algunos planos de vídeo no aceptan posiciones impares.
  int even(double v) => (v / 2).round() * 2;
  final iw = even(w);
  final ih = even(h);
  return Rect.fromLTWH(
    even((window.width - iw) / 2).toDouble(),
    even((window.height - ih) / 2).toDouble(),
    iw.toDouble(),
    ih.toDouble(),
  );
}
