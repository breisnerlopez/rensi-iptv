// Zona delicada: lo que hay dentro solo se pulsa, se acepta o se escribe con
// el mando de ESTE aparato. El mando del móvil (`CastRemoteInput`) y las
// órdenes de fuera que manejan la pantalla ceden mientras esté abierta
// (`TvOnlyPrompts.guard`); moverse y salir con ATRÁS sí se puede, para que
// quien llegó con el móvil no se quede atrapado.
//
// Qué pantallas y filas la llevan lo fija
// test/security/tv_only_structure_test.dart.
import 'package:flutter/widgets.dart';

import '../services/commands/tv_only_prompts.dart';

class TvOnlyGuard extends StatefulWidget {
  /// Mientras [child] esté montado (una pantalla entera).
  const TvOnlyGuard({super.key, required this.reason, required this.child})
      : whenFocused = false;

  /// Solo mientras el foco esté dentro de [child] (una fila entre otras que
  /// no son delicadas).
  const TvOnlyGuard.whenFocused(
      {super.key, required this.reason, required this.child})
      : whenFocused = true;

  final String reason;
  final Widget child;
  final bool whenFocused;

  /// Mientras dura [body]: un diálogo que no es de `showRensiDialog` y lo que
  /// desencadena.
  static Future<T> during<T>(String reason, Future<T> Function() body) async {
    final handle = TvOnlyPrompts.guard(reason);
    try {
      return await body();
    } finally {
      TvOnlyPrompts.leave(handle);
    }
  }

  @override
  State<TvOnlyGuard> createState() => _TvOnlyGuardState();
}

class _TvOnlyGuardState extends State<TvOnlyGuard> {
  Object? _handle;

  /// Las que dependen del foco. No envuelven nada en un `Focus` (no tocan el
  /// recorrido de la cruceta): miran dónde cae el foco cada vez que cambia.
  static final Set<_TvOnlyGuardState> _watching = {};

  static void _onFocusChanged() {
    final focused = <_TvOnlyGuardState>{};
    final context = FocusManager.instance.primaryFocus?.context;
    if (context != null && context.mounted) {
      context.visitAncestorElements((element) {
        if (element is StatefulElement && element.state is _TvOnlyGuardState) {
          focused.add(element.state as _TvOnlyGuardState);
        }
        return true;
      });
    }
    for (final guard in _watching.toList()) {
      guard._set(focused.contains(guard));
    }
  }

  void _set(bool on) {
    if (on == (_handle != null)) return;
    if (on) {
      _handle = TvOnlyPrompts.guard(widget.reason);
    } else {
      TvOnlyPrompts.leave(_handle!);
      _handle = null;
    }
  }

  @override
  void initState() {
    super.initState();
    if (!widget.whenFocused) return _set(true);
    if (_watching.isEmpty) {
      FocusManager.instance.addListener(_onFocusChanged);
    }
    _watching.add(this);
  }

  @override
  void dispose() {
    if (_watching.remove(this) && _watching.isEmpty) {
      FocusManager.instance.removeListener(_onFocusChanged);
    }
    _set(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
