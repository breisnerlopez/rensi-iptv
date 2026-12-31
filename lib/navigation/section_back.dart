import 'package:flutter/material.dart';

/// Orden en que una pantalla de primer nivel responde a ATRÁS.
///
/// Flutter avisa de un ATRÁS vetado a TODOS los `PopScope` de la ruta a la vez,
/// así que dos niveles con su propio `PopScope` reaccionarían los dos a una
/// sola pulsación. Aquí hay una lista: el armazón pregunta del último registrado
/// al primero y se queda con el primero que lo consume.
class SectionBackController {
  final List<_SectionBackState> _handlers = [];

  /// True si alguna capa de la sección ha usado este ATRÁS.
  bool handle() {
    for (final h in _handlers.reversed.toList()) {
      if (h.mounted && h.widget.enabled && h.widget.onBack()) return true;
    }
    return false;
  }
}

/// Pone un [SectionBackController] al alcance de una sección.
class SectionBackScope extends InheritedWidget {
  const SectionBackScope(
      {super.key, required this.controller, required super.child});

  final SectionBackController controller;

  @override
  bool updateShouldNotify(SectionBackScope old) => old.controller != controller;
}

/// Una capa que ATRÁS puede cerrar dentro de una sección (panel, filtro,
/// segunda columna). [onBack] devuelve true si ha hecho algo con la pulsación;
/// con false, ATRÁS sigue subiendo hasta el raíl.
///
/// Fuera del armazón (una pantalla abierta como ruta) equivale a un `PopScope`:
/// si [onBack] no consume, se cierra la ruta.
class SectionBack extends StatefulWidget {
  const SectionBack({
    super.key,
    required this.onBack,
    this.enabled = true,
    required this.child,
  });

  final bool Function() onBack;
  final bool enabled;
  final Widget child;

  @override
  State<SectionBack> createState() => _SectionBackState();
}

class _SectionBackState extends State<SectionBack> {
  SectionBackController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = context
        .dependOnInheritedWidgetOfExactType<SectionBackScope>()
        ?.controller;
    if (next == _controller) return;
    _controller?._handlers.remove(this);
    _controller = next;
    next?._handlers.add(this);
  }

  @override
  void dispose() {
    _controller?._handlers.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_controller != null) return widget.child;
    return PopScope<Object?>(
      canPop: !widget.enabled,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || widget.onBack()) return;
        Navigator.of(context).pop();
      },
      child: widget.child,
    );
  }
}
