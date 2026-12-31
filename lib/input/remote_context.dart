import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/input/rensi_action.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/widgets/epg_guide_sheet.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';
import 'package:rensi_iptv/widgets/tv/tv_keyboard.dart';

/// Declara en qué contexto está lo que hay debajo. Es opcional: sin él,
/// [RemoteContextInfo.current] lo deduce del árbol.
class RemoteContextScope extends StatelessWidget {
  const RemoteContextScope({
    super.key,
    required this.remoteContext,
    this.controls = false,
    required this.child,
  });

  final RemoteContext remoteContext;

  /// La capa tiene controles que se recorren con la cruceta (transporte,
  /// opciones, selector): cruceta, OK y ATRÁS conservan su función ahí aunque el
  /// usuario los haya cambiado para el vídeo limpio.
  final bool controls;

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

class RemoteContextInfo {
  const RemoteContextInfo(this.context, {this.onControls = false, this.owner});

  final RemoteContext context;

  /// El foco está en un control, no en la superficie de vídeo.
  final bool onControls;

  /// Elemento que define el contexto (el reproductor, por ejemplo).
  final BuildContext? owner;

  /// La pantalla del reproductor, si el contexto es el suyo.
  ModalRoute<Object?>? get playerRoute {
    final owner = this.owner;
    return context.isPlayer && owner != null && owner.mounted
        ? ModalRoute.of(owner)
        : null;
  }

  /// La registra una capa de controles con foco propio, invisible para Flutter:
  /// true mientras tenga algo abierto que se recorra con la cruceta.
  static bool Function()? playerControlsOpen;

  /// Contexto de lo que tiene el foco ahora mismo.
  static RemoteContextInfo current() {
    final focus = FocusManager.instance.primaryFocus;
    final at = focus?.context;
    if (focus == null || at == null || !at.mounted) {
      return const RemoteContextInfo(RemoteContext.navigation);
    }
    RemoteContextInfo? found;
    var typing = false;
    void visit(Element e) {
      final w = e.widget;
      if (w is EditableText || w is TvKeyboard) typing = true;
      if (found != null) return;
      if (w is RemoteContextScope) {
        found = RemoteContextInfo(w.remoteContext,
            onControls: w.controls ||
                (w.remoteContext.isPlayer &&
                    (playerControlsOpen?.call() ?? false)),
            owner: e);
      } else if (w is EpgGuideSheet) {
        found = RemoteContextInfo(RemoteContext.guide, owner: e);
      } else if (w is PlayerWidget) {
        found = RemoteContextInfo(
          _playerContext(),
          // Un botón (Reintentar, en la pantalla de error) no escucha teclas por
          // su cuenta; la superficie de vídeo, sí.
          // Con un panel abierto la cruceta es suya, tenga ya el foco o no.
          onControls: PlayerState.showVideoSettings ||
              PlayerState.showVideoInfo ||
              PlayerState.showChannelList ||
              (playerControlsOpen?.call() ?? false) ||
              focus.onKeyEvent == null ||
              _insideFocusable(focus, e),
          owner: e,
        );
      }
    }

    visit(at as Element);
    at.visitAncestorElements((e) {
      visit(e);
      return !typing;
    });
    if (typing) return const RemoteContextInfo(RemoteContext.text);
    return found ??
        (ModalRoute.of(at) == null ? _playerBelow() : null) ??
        const RemoteContextInfo(RemoteContext.navigation);
  }

  static RemoteContext _playerContext() =>
      PlayerState.currentContent?.contentType == ContentType.liveStream
          ? RemoteContext.livePlayer
          : RemoteContext.vodPlayer;

  /// Los paneles del reproductor van al Overlay raíz, fuera de toda ruta: el
  /// contexto sigue siendo el del reproductor que hay debajo, si es la pantalla
  /// actual.
  static RemoteContextInfo? _playerBelow() {
    RemoteContextInfo? found;
    void visit(Element e) {
      if (found != null) return;
      final w = e.widget;
      final context = w is PlayerWidget
          ? _playerContext()
          : w is RemoteContextScope && w.remoteContext.isPlayer
              ? w.remoteContext
              : null;
      if (context != null && (ModalRoute.of(e)?.isCurrent ?? false)) {
        found = RemoteContextInfo(context, onControls: true, owner: e);
        return;
      }
      e.visitChildren(visit);
    }

    (appNavigatorKey.currentContext as Element?)?.visitChildren(visit);
    return found;
  }

  /// Pantallas abiertas de reproductor (o, con [guide], también de guía), estén
  /// o no tapadas por otra.
  static Set<ModalRoute<Object?>> openRoutes({bool guide = false}) {
    final found = <ModalRoute<Object?>>{};
    void visit(Element e) {
      final w = e.widget;
      if (w is PlayerWidget ||
          (w is RemoteContextScope &&
              (w.remoteContext.isPlayer ||
                  (guide && w.remoteContext == RemoteContext.guide)))) {
        final route = ModalRoute.of(e);
        if (route != null && route.isActive) found.add(route);
        return;
      }
      e.visitChildren(visit);
    }

    (appNavigatorKey.currentContext as Element?)?.visitChildren(visit);
    return found;
  }

  /// El reproductor escucha en un nodo propio que envuelve a sus controles: si
  /// el foco tiene por encima otro nodo enfocable del mismo reproductor, está en
  /// un control.
  static bool _insideFocusable(FocusNode focus, Element player) {
    for (final n in focus.ancestors) {
      final c = n.context;
      if (c == null || !c.mounted) continue;
      var inside = false;
      c.visitAncestorElements((e) {
        inside = e == player;
        return !inside;
      });
      if (!inside) return false;
      if (n is! FocusScopeNode && n.canRequestFocus && !n.skipTraversal) {
        return true;
      }
    }
    return false;
  }
}
