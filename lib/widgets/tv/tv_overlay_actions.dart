import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
    this.onOtherKey,
    this.ring = true,
  });

  /// Recibe el nodo que debe usar el botón principal.
  final Widget Function(FocusNode focusNode) primary;
  final Widget? secondary;

  /// Apagado para los botones del sistema de diseño, que ya marcan su foco.
  final bool ring;
  final FocusNode? returnFocusTo;

  /// Las teclas que no son de estos botones (canal, multimedia, menú…) siguen
  /// yendo al reproductor aunque el foco esté aquí.
  final KeyEventResult Function(FocusNode node, KeyEvent event)? onOtherKey;

  static final Set<LogicalKeyboardKey> _ownKeys = {
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
    LogicalKeyboardKey.gameButtonA,
    LogicalKeyboardKey.goBack,
    LogicalKeyboardKey.escape,
  };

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

  bool _hadFocus = false;

  // Aquí y no en dispose(): para entonces los botones ya soltaron el foco.
  @override
  void deactivate() {
    _hadFocus = _scope.hasFocus;
    super.deactivate();
  }

  @override
  void dispose() {
    _mounted--;
    final target = widget.returnFocusTo;
    if (target != null && _hadFocus) {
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

  Widget _ring(Widget child) => widget.ring
      ? FocusHighlight(shape: const StadiumBorder(), child: child)
      : child;

  @override
  Widget build(BuildContext context) => FocusScope(
        node: _scope,
        onKeyEvent: (node, event) =>
            TvOverlayActions._ownKeys.contains(event.logicalKey)
                ? KeyEventResult.ignored
                : widget.onOtherKey?.call(node, event) ??
                    KeyEventResult.ignored,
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
