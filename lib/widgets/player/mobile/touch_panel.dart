import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

/// Ancho de un panel lateral sobre el vídeo. En TV, [tv]; en táctil, casi todo
/// el teléfono (un tercio son 120 dp y no cabe ni un título) y 400 como mucho.
double playerPanelWidth(BuildContext context, {required double tv}) {
  if (ResponsiveHelper.isTenFoot(context)) return tv;
  return math.min(400, MediaQuery.sizeOf(context).width - RensiSpace.s8);
}

/// En táctil, tocar fuera del panel lo cierra. En TV no cambia nada.
class TouchPanelDismiss extends StatelessWidget {
  const TouchPanelDismiss({
    super.key,
    required this.onClose,
    required this.child,
  });

  final VoidCallback onClose;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (ResponsiveHelper.isTenFoot(context)) return child;
    return Stack(
      fit: StackFit.expand,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          // El lector de pantalla tiene el botón de cerrar.
          excludeFromSemantics: true,
          onTap: onClose,
        ),
        child,
      ],
    );
  }
}

/// Contenido del panel fuera de la muesca y de la barra de gestos (táctil).
class TouchPanelSafeArea extends StatelessWidget {
  const TouchPanelSafeArea({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ResponsiveHelper.isTenFoot(context)
      ? child
      : SafeArea(left: false, child: child);
}
