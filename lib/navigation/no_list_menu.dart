import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Sin lista no hay raíl: la tecla MENU abre Ajustes desde cualquier punto de
/// la pantalla que no la use para otra cosa.
class NoListMenu extends StatelessWidget {
  const NoListMenu({super.key, required this.onSettings, required this.child});

  /// Nulo: MENU sigue sin hacer nada aquí.
  final VoidCallback? onSettings;
  final Widget child;

  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (_, event) {
          if (onSettings == null ||
              event.logicalKey != LogicalKeyboardKey.contextMenu) {
            return KeyEventResult.ignored;
          }
          if (event is KeyDownEvent) onSettings!();
          return KeyEventResult.handled;
        },
        child: child,
      );
}
