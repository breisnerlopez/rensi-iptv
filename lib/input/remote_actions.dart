import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/input/builtin_actions.dart';
import 'package:rensi_iptv/input/remote_context.dart';
import 'package:rensi_iptv/input/rensi_action.dart';
import 'package:rensi_iptv/input/route_guard.dart';

/// Devuelve true si ha hecho algo con la acción.
typedef RemoteActionHandler = bool Function(RemoteContextInfo info);

/// Quién ejecuta cada [RensiAction]. Por orden:
///
/// 1. la pantalla que la haya registrado ([RemoteActionScope]), la más reciente
///    primero;
/// 2. la ejecución propia de este módulo ([builtinActions]);
/// 3. la tecla de Flutter que ya la dispara en los widgets ([syntheticKeyOf]).
abstract final class RemoteActions {
  static final Map<RensiAction, List<RemoteActionHandler>> _handlers = {};

  /// Registra quién ejecuta [action]. Devuelve la función que lo retira.
  static VoidCallback register(
      RensiAction action, RemoteActionHandler handler) {
    _handlers.putIfAbsent(action, () => []).add(handler);
    return () {
      final list = _handlers[action];
      list?.remove(handler);
      if (list?.isEmpty ?? false) _handlers.remove(action);
    };
  }

  /// Acciones que hoy no ejecuta nadie mientras una pantalla no las registre.
  /// El selector no las ofrece. **Quien implemente una la quita de aquí** (las de
  /// una pantalla siempre montada, como el raíl, aparecen solas al registrarse).
  static const Set<RensiAction> awaitingConsumer = {
    RensiAction.goMovies,
    RensiAction.goSeries,
    RensiAction.goLive,
    RensiAction.goGuide,
    RensiAction.goMyList,
    RensiAction.goSettings,
    RensiAction.voiceSearch,
    RensiAction.markWatched,
    RensiAction.listStart,
    RensiAction.listEnd,
    RensiAction.jumpToLetter,
    RensiAction.sortFilter,
    RensiAction.toggleView,
    RensiAction.showTransport,
    RensiAction.statistics,
    RensiAction.videoLooksWrong,
    RensiAction.audioDelay,
    RensiAction.lastChannel,
    RensiAction.showBanner,
    RensiAction.goToLiveEdge,
    RensiAction.enterChannelNumber,
    RensiAction.guideOverlay,
    RensiAction.channelGroups,
    RensiAction.guideNow,
    RensiAction.guideNextDay,
    RensiAction.guidePreviousDay,
  };

  /// ¿Se puede ofrecer? («Ignorar» siempre.)
  static bool isAvailable(RensiAction action) =>
      !awaitingConsumer.contains(action) || _handlers.containsKey(action);

  /// ¿La puede ejecutar ahora alguien sin pasar por una tecla?
  static bool canRunDirectly(RensiAction action, RemoteContextInfo info) =>
      _handlers.containsKey(action) ||
      (builtinActions[action]?.available(info) ?? false);

  /// Ejecuta por las vías 1 y 2. False si nadie la atiende. Una acción que
  /// cambiaría de pantalla durante un aviso bloqueante se da por atendida sin
  /// hacer nada.
  static bool runDirectly(RensiAction action, RemoteContextInfo info) {
    if (canRunDirectly(action, info) && RouteGuard.blocks(action, info)) {
      return true;
    }
    for (final h in [...?_handlers[action]?.reversed]) {
      if (h(info)) return true;
    }
    final builtin = builtinActions[action];
    if (builtin == null || !builtin.available(info)) return false;
    unawaited(Future.sync(() => builtin.run(info)).catchError(
      (Object e) => debugPrint('remote action ${action.name}: ${e.runtimeType}'),
    ));
    return true;
  }

  /// Vía 3: la tecla que los widgets entienden para esa acción.
  static LogicalKeyboardKey? syntheticKeyOf(RensiAction action) =>
      switch (action) {
        RensiAction.activate => LogicalKeyboardKey.select,
        RensiAction.back => LogicalKeyboardKey.goBack,
        RensiAction.moveUp => LogicalKeyboardKey.arrowUp,
        RensiAction.moveDown => LogicalKeyboardKey.arrowDown,
        RensiAction.moveLeft => LogicalKeyboardKey.arrowLeft,
        RensiAction.moveRight => LogicalKeyboardKey.arrowRight,
        RensiAction.contextMenu => LogicalKeyboardKey.contextMenu,
        RensiAction.playFocused => LogicalKeyboardKey.mediaPlayPause,
        RensiAction.pageUp => LogicalKeyboardKey.pageUp,
        RensiAction.pageDown => LogicalKeyboardKey.pageDown,
        RensiAction.togglePlay => LogicalKeyboardKey.mediaPlayPause,
        RensiAction.play => LogicalKeyboardKey.mediaPlay,
        RensiAction.pause => LogicalKeyboardKey.mediaPause,
        RensiAction.seekBack => LogicalKeyboardKey.mediaRewind,
        RensiAction.seekForward => LogicalKeyboardKey.mediaFastForward,
        RensiAction.nextEpisode => LogicalKeyboardKey.channelUp,
        RensiAction.previousEpisode => LogicalKeyboardKey.channelDown,
        RensiAction.channelUp => LogicalKeyboardKey.channelUp,
        RensiAction.channelDown => LogicalKeyboardKey.channelDown,
        _ => null,
      };
}

/// Registra acciones mientras [child] está montado:
///
/// ```dart
/// RemoteActionScope(
///   actions: {RensiAction.goMovies: (_) => _select(AppSection.movies)},
///   child: …,
/// )
/// ```
class RemoteActionScope extends StatefulWidget {
  const RemoteActionScope({
    super.key,
    required this.actions,
    required this.child,
  });

  final Map<RensiAction, RemoteActionHandler> actions;
  final Widget child;

  @override
  State<RemoteActionScope> createState() => _RemoteActionScopeState();
}

class _RemoteActionScopeState extends State<RemoteActionScope> {
  final List<VoidCallback> _undo = [];

  void _register() {
    for (final a in widget.actions.keys) {
      // A través de `widget`: siempre el cierre de la última reconstrucción.
      _undo.add(RemoteActions.register(
          a, (info) => widget.actions[a]?.call(info) ?? false));
    }
  }

  void _unregister() {
    for (final u in _undo) {
      u();
    }
    _undo.clear();
  }

  @override
  void initState() {
    super.initState();
    _register();
  }

  @override
  void didUpdateWidget(RemoteActionScope old) {
    super.didUpdateWidget(old);
    final same = old.actions.length == widget.actions.length &&
        old.actions.keys.every(widget.actions.containsKey);
    if (same) return;
    _unregister();
    _register();
  }

  @override
  void dispose() {
    _unregister();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
