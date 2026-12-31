import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

/// Lo que el teléfono y la tableta piden al sistema: contenido de borde a borde,
/// barras transparentes con iconos legibles y el gesto de atrás predictivo. En
/// una TV no hace nada.
abstract final class TouchChrome {
  /// Al arrancar. Android 15 ya obliga al borde a borde; en los anteriores solo
  /// se activaba al cerrar el primer vídeo y toda la app daba un salto.
  static Future<void> install() async {
    if (ResponsiveHelper.isTelevisionDevice) return;
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  /// Transición que sigue al dedo al volver con el gesto (Android 14+). Sin
  /// gesto, y en Android anteriores, un fundido corto.
  static const PageTransitionsTheme _transitions = PageTransitionsTheme(
    builders: {
      TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
      TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
    },
  );

  /// Envuelve toda la app desde `MaterialApp.builder`.
  static Widget wrap(BuildContext context, Widget child) {
    if (ResponsiveHelper.isTenFoot(context)) return child;
    return Theme(
      data: Theme.of(context).copyWith(pageTransitionsTheme: _transitions),
      child: child,
    );
  }

  static SystemUiOverlayStyle barsFor(Brightness brightness) {
    final icons =
        brightness == Brightness.dark ? Brightness.light : Brightness.dark;
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: icons,
      statusBarBrightness: brightness,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness: icons,
      systemNavigationBarContrastEnforced: false,
    );
  }
}
