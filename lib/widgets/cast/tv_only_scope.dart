// Una parte de la pantalla que solo maneja quien está delante de la TV: lo
// que decide quién entra y qué puede (interruptores de «Conectar el móvil» y
// de «Enviar a otro aparato», permisos por aparato, «Olvidar»). Mientras SE
// VE, las órdenes del móvil y de la página que mueven o escriben contestan
// `busy` (registro `TvOnlyPrompts` de las órdenes de texto).
//
// Cuenta lo que se ve, no lo que está montado: Ajustes sigue montado cuando
// se sale a Inicio (es una sección del armazón) y su panel recuerda la última
// categoría; una marca que durara lo que el widget dejaría el móvil sin
// teclas en toda la app.
import 'package:flutter/widgets.dart';

import '../../services/commands/areas/text_commands.dart' show TvOnlyPrompts;

class TvOnlyScope extends StatefulWidget {
  const TvOnlyScope({
    super.key,
    required this.reason,
    required this.child,
    this.whileFocused = false,
  });

  /// Para el registro (`conectar-movil`, `ajustes-enviar`).
  final String reason;
  final Widget child;

  /// Es un trozo de una pantalla mayor (un apartado de Ajustes): cuenta solo
  /// mientras el foco está dentro. Si es una pantalla entera, cuenta mientras
  /// es la de arriba, también con un panel o un diálogo suyo abierto encima.
  final bool whileFocused;

  @override
  State<TvOnlyScope> createState() => TvOnlyScopeState();
}

class TvOnlyScopeState extends State<TvOnlyScope> {
  final _focus = FocusNode(
      debugLabel: 'solo-tv', skipTraversal: true, canRequestFocus: false);

  @override
  void initState() {
    super.initState();
    TvOnlyPrompts.checks.add(_counts);
  }

  @override
  void dispose() {
    TvOnlyPrompts.checks.remove(_counts);
    _focus.dispose();
    super.dispose();
  }

  /// Se ve ahora mismo y manda delante: hay que negar las teclas de fuera.
  @visibleForTesting
  bool get counts => _counts();

  bool _counts() {
    if (!mounted) return false;
    // Oculta por el armazón (otra sección a la vista).
    if (!Visibility.of(context)) return false;
    final route = ModalRoute.of(context);
    if (widget.whileFocused) {
      return (route?.isCurrent ?? true) && _focus.hasFocus;
    }
    if (route == null || route.isCurrent) return true;
    if (!route.isActive) return false;
    // Con algo encima: cuenta si es un emergente suyo (panel, diálogo), no
    // si es otra pantalla entera.
    Route<Object?>? top;
    route.navigator?.popUntil((r) {
      top = r;
      return true;
    });
    return top is PopupRoute;
  }

  @override
  Widget build(BuildContext context) => Focus(
        focusNode: _focus,
        skipTraversal: true,
        canRequestFocus: false,
        child: widget.child,
      );
}
