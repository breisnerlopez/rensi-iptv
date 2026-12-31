import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/services/app_navigator.dart';

/// Primer elemento vivo del árbol cuyo widget cumple [test]. Permite observar
/// la app (reproductor, pantalla de inicio) sin tocar sus archivos.
Element? findInTree(bool Function(Widget widget) test) {
  final root = appNavigatorKey.currentContext;
  if (root is! Element || !root.mounted) return null;
  Element? found;
  void visit(Element e) {
    if (found != null) return;
    if (test(e.widget)) {
      found = e;
      return;
    }
    e.visitChildElements(visit);
  }

  root.visitChildElements(visit);
  return found;
}
