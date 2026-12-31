import 'package:flutter/material.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/tv/focus_highlight.dart';

/// Botones de un aviso superpuesto al reproductor, manejables con el mando.
///
/// `autofocus` no sirve ahí: el reproductor ya tiene el foco y Flutter solo lo
/// concede si nadie más lo tiene. Aquí se pide de forma explícita al aparecer y
/// se devuelve a [returnFocusTo] al desaparecer. En pantallas táctiles no toca
/// el foco.
class TvOverlayActions extends StatefulWidget {
  const TvOverlayActions({
    super.key,
    required this.primary,
    this.secondary,
    this.returnFocusTo,
  });

  /// Recibe el nodo que debe usar el botón principal.
  final Widget Function(FocusNode focusNode) primary;
  final Widget? secondary;
  final FocusNode? returnFocusTo;

  @override
  State<TvOverlayActions> createState() => _TvOverlayActionsState();
}

class _TvOverlayActionsState extends State<TvOverlayActions> {
  static int _mounted = 0;

  final FocusNode _primaryNode = FocusNode(debugLabel: 'TvOverlayPrimary');
  final FocusScopeNode _scope = FocusScopeNode(debugLabel: 'TvOverlayActions');

  @override
  void initState() {
    super.initState();
    _mounted++;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ResponsiveHelper.isDesktopOrTV(context)) {
        _primaryNode.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _mounted--;
    final target = widget.returnFocusTo;
    if (target != null && _scope.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // `parent` null = el reproductor ya no está; otro aviso montado = el
        // foco es suyo.
        if (_mounted == 0 && target.parent != null) target.requestFocus();
      });
    }
    _primaryNode.dispose();
    _scope.dispose();
    super.dispose();
  }

  Widget _ring(Widget child) =>
      FocusHighlight(shape: const StadiumBorder(), child: child);

  @override
  Widget build(BuildContext context) => FocusScope(
        node: _scope,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _ring(widget.primary(_primaryNode)),
            if (widget.secondary != null) ...[
              const SizedBox(height: 10),
              _ring(widget.secondary!),
            ],
          ],
        ),
      );
}
