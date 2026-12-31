import 'package:flutter/widgets.dart';

/// Nodos de foco por posición para una lista perezosa. La posición elegida
/// vive en el estado de la pantalla; el foco real la sigue cuando el elemento
/// existe.
class CatalogFocusPool {
  CatalogFocusPool(this.label);

  final String label;
  final Map<int, FocusNode> _nodes = {};

  FocusNode nodeAt(int index) =>
      _nodes.putIfAbsent(index, () => FocusNode(debugLabel: '$label:$index'));

  /// True si había un elemento construido en [index] y ya tiene el foco.
  bool request(int index) {
    final node = _nodes[index];
    if (node == null || node.context == null || !node.canRequestFocus) {
      return false;
    }
    node.requestFocus();
    return true;
  }

  /// Suelta los nodos de elementos ya reciclados.
  void trim() {
    if (_nodes.length < 120) return;
    _nodes.removeWhere((_, n) {
      if (n.context != null || n.hasFocus) return false;
      n.dispose();
      return true;
    });
  }

  void dispose() {
    for (final n in _nodes.values) {
      n.dispose();
    }
    _nodes.clear();
  }
}
