import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/screens/search/search_cards.dart';

/// Recorrido de cruceta entre las dos columnas de Buscar en TV.
///
/// El recorrido geométrico de Flutter no sirve entre filas de distinto largo: si
/// la fila de abajo tiene un solo póster y el foco está en el quinto, se la
/// salta; y desde el borde de una columna puede caer en la otra. Aquí:
///
///  - vertical: siempre a la fila contigua, al elemento más cercano (o al
///    recordado, en un carril);
///  - horizontal: se queda en la fila; en el borde interior cruza de columna y
///    en cualquier otro borde no pasa nada.
class SearchColumn extends StatelessWidget {
  const SearchColumn({
    super.key,
    required this.node,
    required this.crossing,
    required this.onCross,
    required this.child,
    this.isFixed,
    this.onFocusChange,
  });

  /// No enfocable: solo delimita la columna.
  final FocusNode node;

  /// Tecla que cruza a la otra columna desde el borde.
  final TraversalDirection crossing;
  final VoidCallback onCross;
  final ValueChanged<bool>? onFocusChange;

  /// Elementos que no se desplazan con el resto (los filtros). Con la página
  /// bajada, una fila que asoma por detrás de ellos queda «más lejos» en la
  /// pantalla y aun así es la siguiente hacia arriba.
  final bool Function(FocusNode node)? isFixed;
  final Widget child;

  /// Más allá de esto no hay una fila contigua, sino un hueco aún sin construir
  /// (la rejilla está cargando la página siguiente): el foco espera.
  static const double _reach = 420;

  static final Map<LogicalKeyboardKey, TraversalDirection> _arrows = {
    LogicalKeyboardKey.arrowUp: TraversalDirection.up,
    LogicalKeyboardKey.arrowDown: TraversalDirection.down,
    LogicalKeyboardKey.arrowLeft: TraversalDirection.left,
    LogicalKeyboardKey.arrowRight: TraversalDirection.right,
  };

  @override
  Widget build(BuildContext context) => Focus(
        focusNode: node,
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: onFocusChange,
        onKeyEvent: _onKey,
        child: child,
      );

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final direction = _arrows[event.logicalKey];
    final current = FocusManager.instance.primaryFocus;
    if (direction == null || current == null || identical(current, node)) {
      return KeyEventResult.ignored;
    }
    // Dentro de un campo de texto, izquierda y derecha mueven el cursor.
    if (current.context?.findAncestorWidgetOfExactType<EditableText>() !=
            null &&
        (direction == TraversalDirection.left ||
            direction == TraversalDirection.right)) {
      return KeyEventResult.ignored;
    }
    final next = _next(current, direction);
    if (next != null) {
      final vertical = direction == TraversalDirection.up ||
          direction == TraversalDirection.down;
      (vertical ? RensiFocusMemory.redirect(next) : next).requestFocus();
    } else if (direction == crossing && event is KeyDownEvent) {
      // Con la tecla mantenida no se cruza: se frena en el borde.
      onCross();
    }
    return KeyEventResult.handled;
  }

  FocusNode? _next(FocusNode current, TraversalDirection direction) {
    final from = current.rect;
    final candidates = [
      for (final n in focusables(node))
        if (!identical(n, current)) (n, n.rect),
    ];
    bool sameRow(Rect a, Rect b) =>
        math.min(a.bottom, b.bottom) - math.max(a.top, b.top) >
        math.min(a.height, b.height) / 2;

    switch (direction) {
      case TraversalDirection.left:
      case TraversalDirection.right:
        final right = direction == TraversalDirection.right;
        (FocusNode, double)? best;
        for (final (n, r) in candidates) {
          if (!sameRow(from, r)) continue;
          final gap = right ? r.left - from.right : from.left - r.right;
          if (gap < -2) continue;
          if (best == null || gap < best.$2) best = (n, gap);
        }
        return best?.$1;
      case TraversalDirection.up:
      case TraversalDirection.down:
        final down = direction == TraversalDirection.down;
        var beyond = [
          for (final c in candidates)
            if (!sameRow(from, c.$2) &&
                (down
                    ? c.$2.center.dy > from.center.dy &&
                        c.$2.top - from.bottom < _reach
                    : c.$2.center.dy < from.center.dy &&
                        from.top - c.$2.bottom < _reach))
              c,
        ];
        if (beyond.isEmpty) return null;
        final fixed = isFixed;
        if (fixed != null) {
          final here = fixed(current);
          final sameZone =
              beyond.where((c) => fixed(c.$1) == here).toList(growable: false);
          if (sameZone.isNotEmpty) beyond = sameZone;
        }
        final row = beyond.reduce((a, b) {
          final nearer = down ? a.$2.top <= b.$2.top : a.$2.bottom >= b.$2.bottom;
          return nearer ? a : b;
        }).$2;
        (FocusNode, double)? best;
        for (final (n, r) in beyond) {
          if (!sameRow(row, r)) continue;
          final d = (r.center.dx - from.center.dx).abs();
          if (best == null || d < best.$2) best = (n, d);
        }
        return best?.$1;
    }
  }

  /// Lo que puede recibir el foco dentro de [column], en orden de lectura.
  static Iterable<FocusNode> focusables(FocusNode column) =>
      column.traversalDescendants.where((n) =>
          n.canRequestFocus &&
          !n.skipTraversal &&
          n.context?.findRenderObject()?.attached == true);

  /// La primera tarjeta de resultado de [column], o null si no hay ninguna.
  static FocusNode? firstResult(FocusNode column) {
    for (final n in focusables(column)) {
      if (SearchResultMark.holds(n)) return n;
    }
    return null;
  }

  /// La tarjeta de [column] más cercana a [spot].
  static FocusNode? nearestResult(FocusNode column, Rect spot) {
    (FocusNode, double)? best;
    for (final n in focusables(column)) {
      if (!SearchResultMark.holds(n)) continue;
      final d = (n.rect.center - spot.center).distanceSquared;
      if (best == null || d < best.$2) best = (n, d);
    }
    return best?.$1;
  }

  /// El elemento de [column] que cuelga del widget con [key].
  static FocusNode? withKey(FocusNode column, Key key) {
    for (final n in focusables(column)) {
      var found = false;
      n.context!.visitAncestorElements((e) {
        found = e.widget.key == key;
        return !found && !identical(e, column.context);
      });
      if (found) return n;
    }
    return null;
  }
}
