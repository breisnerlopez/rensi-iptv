import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/rensi_focus.dart';
import 'package:rensi_iptv/design/rensi_tokens.dart';
import 'package:rensi_iptv/design/rensi_typography.dart';

/// Base de toda pantalla nueva: fondo del tema, tamaño de texto correcto
/// ([RensiTextScale]), estilo `body` por defecto y recorrido de foco de Rensi
/// ([RensiTraversalPolicy]). Sustituye a `Scaffold` como raíz.
///
/// NO aplica márgenes: usa `RensiMetrics.of(context).screenPadding` para no
/// salirte de la zona segura (los carriles sangran hasta el borde a propósito).
class RensiScreen extends StatelessWidget {
  const RensiScreen({
    super.key,
    required this.child,
    this.backgroundColor,
    this.appBar,
    this.bottomBar,
    this.floatingActionButton,
    this.overVideo = false,
    this.resizeToAvoidBottomInset,
  });

  final Widget child;
  final Color? backgroundColor;

  /// Solo móvil/tableta.
  final PreferredSizeWidget? appBar;
  final Widget? bottomBar;
  final Widget? floatingActionButton;

  /// Capas del reproductor: rampa oscura siempre y fondo transparente.
  final bool overVideo;
  final bool? resizeToAvoidBottomInset;

  @override
  Widget build(BuildContext context) {
    final content = RensiTextScale(
      child: Builder(builder: (context) {
        final c = RensiColors.of(context);
        return Scaffold(
          backgroundColor:
              backgroundColor ?? (overVideo ? Colors.transparent : c.bg),
          appBar: appBar,
          bottomNavigationBar: bottomBar,
          floatingActionButton: floatingActionButton,
          resizeToAvoidBottomInset: resizeToAvoidBottomInset,
          body: FocusTraversalGroup(
            policy: RensiTraversalPolicy(),
            child: DefaultTextStyle.merge(
              style: RensiType.of(context).body.heritable.copyWith(color: c.text),
              child: child,
            ),
          ),
        );
      }),
    );
    return overVideo ? RensiDarkScope(child: content) : content;
  }
}
