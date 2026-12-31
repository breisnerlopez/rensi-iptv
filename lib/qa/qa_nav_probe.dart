import 'package:flutter/widgets.dart';

import 'qa_bridge.dart';

/// Balizas `NAV`. Las rutas de la app no llevan nombre: se identifica cada una
/// por la primera pantalla que monta.
class QaNavObserver extends NavigatorObserver {
  /// Pantalla actual, para `STATE` y el resto de balizas.
  static String? current;
  static final _names = Expando<String>();
  static final _screen = RegExp(r'(Screen|Home|Page|Dialog|Sheet|Player)$');

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _report('push', route, route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _report('pop', route, previousRoute);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _report('remove', route, previousRoute);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (newRoute != null) _report('replace', newRoute, newRoute);
  }

  void _report(String op, Route<dynamic> route, Route<dynamic>? top) {
    // La de salida se nombra ya, antes de que se desmonte.
    if (op == 'pop' || op == 'remove') _nameOf(route);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (op != 'remove' && top != null) current = _nameOf(top);
      QaBridge.instance.beacon('NAV', {
        'op': op,
        'route': _nameOf(route),
        'current': current,
      });
    });
  }

  static String _nameOf(Route<dynamic> route) {
    final known = _names[route];
    if (known != null) return known;
    final root = route is ModalRoute ? route.subtreeContext : null;
    String? name;
    if (root is Element && root.mounted) {
      void visit(Element e) {
        if (name != null) return;
        final type = e.widget.runtimeType.toString();
        // `DisplayFeatureSubScreen` es de Flutter y envuelve todos los diálogos.
        if (type != 'DisplayFeatureSubScreen' && _screen.hasMatch(type)) {
          name = type;
          return;
        }
        e.visitChildElements(visit);
      }

      root.visitChildElements(visit);
    }
    if (name != null) return _names[route] = name!;
    return route.settings.name ?? route.runtimeType.toString();
  }
}
