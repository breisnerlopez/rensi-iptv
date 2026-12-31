import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/input/remote_context.dart';
import 'package:rensi_iptv/input/rensi_action.dart';
import 'package:rensi_iptv/services/app_navigator.dart';

/// Acciones que quitan pantallas o ponen otra encima desde cualquier sitio.
///
/// `popUntil` no consulta los `PopScope`: sin este freno, mantener ATRÁS durante
/// una importación quitaba el aviso de progreso y, al acabar, el cierre
/// programado de ese aviso cerraba el Inicio.
abstract final class RouteGuard {
  static const Set<RensiAction> _leaving = {
    RensiAction.goHome,
    RensiAction.goSearch,
    RensiAction.goMovies,
    RensiAction.goSeries,
    RensiAction.goLive,
    RensiAction.goGuide,
    RensiAction.goMyList,
    RensiAction.goSettings,
    RensiAction.voiceSearch,
    RensiAction.resumeLast,
    RensiAction.lastLiveChannel,
    RensiAction.switchPlaylist,
  };

  /// ¿Hay que ignorar [action] porque hay un aviso que exige terminar antes?
  /// (Una pantalla con `PopScope`, como el propio Inicio, no es un aviso.)
  static bool blocks(RensiAction action, RemoteContextInfo info) {
    if (!_leaving.contains(action)) return false;
    final top = _top();
    return top is PopupRoute && _holds(top, const {});
  }

  /// Vuelve a la primera pantalla o hasta la primera que no deje salir.
  static void popToHome(RemoteContextInfo info) {
    final open = RemoteContextInfo.openRoutes(guide: true);
    appNavigatorKey.currentState
        ?.popUntil((r) => r.isFirst || _holds(r, open));
  }

  /// Cierra lo que haya encima de [target]. False si algo intermedio no dejó.
  static bool popTo(Route<dynamic> target, RemoteContextInfo info) {
    final open = RemoteContextInfo.openRoutes(guide: true);
    appNavigatorKey.currentState
        ?.popUntil((r) => r == target || r.isFirst || _holds(r, open));
    return target.isCurrent;
  }

  static Route<dynamic>? _top() {
    Route<dynamic>? top;
    appNavigatorKey.currentState?.popUntil((r) {
      top = r;
      return true;
    });
    return top;
  }

  static bool _holds(Route<dynamic>? route, Set<Route<dynamic>> open) {
    if (route == null || route.isFirst) return false;
    // El reproductor y la guía dan otro uso al ATRÁS corto, pero una orden
    // explícita sí los cierra.
    if (open.contains(route)) return false;
    return route.popDisposition == RoutePopDisposition.doNotPop ||
        (route is PopupRoute && !route.barrierDismissible);
  }
}
