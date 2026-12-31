import 'package:flutter/widgets.dart';

/// Mientras la pantalla de [child] sea la de arriba, el foco no sale de ella.
///
/// Una pantalla tapada puede pedir el foco cuando termina de cargar (el Inicio,
/// un carril, una vuelta de otra pantalla) y Flutter se lo da: el mando manejaba
/// entonces lo que no se ve. Aquí se devuelve en el mismo turno, antes de que
/// llegue ninguna tecla. Un diálogo encima es la pantalla de arriba: no se toca.
class PlayerFocusGuard extends StatefulWidget {
  const PlayerFocusGuard({super.key, required this.child});
  final Widget child;

  @override
  State<PlayerFocusGuard> createState() => _PlayerFocusGuardState();
}

class _PlayerFocusGuardState extends State<PlayerFocusGuard> {
  ModalRoute<Object?>? _route;

  /// Último foco dentro de esta pantalla.
  FocusNode? _last;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_onFocus);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onFocus);
    super.dispose();
  }

  void _onFocus() {
    final node = FocusManager.instance.primaryFocus;
    final at = node?.context;
    final route = _route;
    if (!mounted || route == null || at == null || !at.mounted) return;
    final owner = ModalRoute.of(at);
    if (owner == route) {
      _last = node;
      return;
    }
    // Sin pantalla propia: capas sueltas (paneles del teléfono, aviso del PIN).
    if (owner == null || !route.isCurrent) return;
    final last = _last;
    if (last != null && last.context?.mounted == true && last.canRequestFocus) {
      last.requestFocus();
    } else {
      FocusScope.of(context).requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
