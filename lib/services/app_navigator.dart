import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/navigation/app_section.dart';

/// Navigator global de la app. Permite abrir overlays/hojas (p. ej. los
/// controles del mini-control de casting) desde el `builder` de MaterialApp,
/// que está por encima del Navigator y no tiene uno en su árbol local.
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

/// Lo que el armazón de navegación (raíl, barra inferior) ofrece al resto de
/// la app sin que haga falta importarlo.
abstract interface class AppNavigationShell {
  /// La ruta en la que está montado.
  ModalRoute<Object?>? get route;

  /// Deja la sección de Inicio seleccionada, con el foco en su contenido.
  void showHome();

  /// Abre [section] con el foco en su contenido, si esta lista la tiene.
  void showSection(AppSection section);

  void showSearch();
}

abstract final class AppNavigation {
  static final List<AppNavigationShell> _shells = [];

  static void attach(AppNavigationShell shell) => _shells.add(shell);
  static void detach(AppNavigationShell shell) => _shells.remove(shell);

  /// Cierra lo que haya encima del armazón (reproductor, ficha, diálogo) y deja
  /// Inicio detrás. Se llama ANTES de abrir algo pedido desde fuera de la app
  /// (`rensi://open…`): así un enlace no se apila sobre un reproductor que
  /// sigue sonando y ATRÁS desde la ficha vuelve a Inicio.
  ///
  /// Devuelve false si no hay armazón montado (aún cargando, alta de lista).
  static bool prepareForExternalLink() {
    final shell = _backToShell();
    shell?.showHome();
    return shell != null;
  }

  /// Cierra lo que haya encima del armazón y abre [section] (null: la búsqueda).
  static bool openSection(AppSection? section) {
    final shell = _backToShell();
    section == null ? shell?.showSearch() : shell?.showSection(section);
    return shell != null;
  }

  static AppNavigationShell? _backToShell() {
    if (_shells.isEmpty) return null;
    final shell = _shells.last;
    final navigator = appNavigatorKey.currentState ?? shell.route?.navigator;
    final route = shell.route;
    if (navigator == null || route == null) return null;
    // `popUntil` no consulta los `PopScope`: también cierra un reproductor que
    // pide confirmación para salir.
    navigator.popUntil((r) => r == route || r.isFirst);
    return shell;
  }
}
