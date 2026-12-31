import 'package:flutter/widgets.dart';

/// Qué hay hacia un lado del elemento enfocado, dentro de su mismo ámbito.
sealed class FocusEdge {
  const FocusEdge();
}

/// Hay un vecino en la misma banda: el recorrido normal acierta.
class FocusEdgeNeighbour extends FocusEdge {
  const FocusEdgeNeighbour();
}

/// No hay nadie en la misma banda, pero sí un elemento a ese lado (una columna
/// más corta que la rejilla, por ejemplo).
class FocusEdgeOffBand extends FocusEdge {
  const FocusEdgeOffBand(this.node);
  final FocusNode node;
}

/// Es el borde: a ese lado no queda nada a lo que tenga sentido ir.
class FocusEdgeEnd extends FocusEdge {
  const FocusEdgeEnd();
}

/// Mira qué hay a la izquierda (o derecha, con [toRight]) de [focused].
///
/// La geometría de Flutter no basta: sin vecino en la banda elige «el más
/// cercano» de toda la página, y desde la primera tarjeta de un carril saltaba
/// a una tarjeta medio oculta de OTRO carril desplazado, en vez de al raíl.
/// Por eso las tarjetas de otros carriles horizontales no cuentan.
FocusEdge focusEdge(FocusNode focused, {required bool toRight}) {
  final scope = focused.nearestScope;
  final context = focused.context;
  if (scope == null || context == null) return const FocusEdgeEnd();
  final from = focused.rect;
  final own = _horizontalScrollable(context);

  FocusNode? best;
  double bestDistance = double.infinity;
  for (final node in scope.traversalDescendants) {
    if (identical(node, focused) || node.context == null) continue;
    final rect = node.rect;
    final onSide = toRight
        ? rect.center.dx >= from.right && rect != from
        : rect.center.dx <= from.left && rect != from;
    if (!onSide) continue;
    final carousel = _horizontalScrollable(node.context!);
    if (rect.top < from.bottom - 0.5 && rect.bottom > from.top + 0.5) {
      return const FocusEdgeNeighbour();
    }
    if (carousel != null && carousel != own) continue;
    final distance = (rect.center.dy - from.center.dy).abs();
    if (distance < bestDistance) {
      bestDistance = distance;
      best = node;
    }
  }
  return best == null ? const FocusEdgeEnd() : FocusEdgeOffBand(best);
}

ScrollableState? _horizontalScrollable(BuildContext context) {
  var s = Scrollable.maybeOf(context);
  while (s != null) {
    if (axisDirectionToAxis(s.axisDirection) == Axis.horizontal) return s;
    s = Scrollable.maybeOf(s.context);
  }
  return null;
}
