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

  /// ¿Hay que ignorar [action] porque la pantalla actual exige terminar antes?
  static bool blocks(RensiAction action, RemoteContextInfo info) =>
      _leaving.contains(action) && _holds(_top(), info);

  /// Vuelve a la primera pantalla o hasta la primera que no deje salir.
  static void popToHome(RemoteContextInfo info) => appNavigatorKey.currentState
      ?.popUntil((r) => r.isFirst || _holds(r, info));

  static Route<dynamic>? _top() {
    Route<dynamic>? top;
    appNavigatorKey.currentState?.popUntil((r) {
      top = r;
      return true;
    });
    return top;
  }

  static bool _holds(Route<dynamic>? route, RemoteContextInfo info) {
    if (route == null || route.isFirst) return false;
    // El reproductor pide confirmación para salir con ATRÁS corto, pero una
    // orden explícita sí lo cierra.
    if (route == info.playerRoute) return false;
    return route.popDisposition == RoutePopDisposition.doNotPop ||
        (route is PopupRoute && !route.barrierDismissible);
  }
}
