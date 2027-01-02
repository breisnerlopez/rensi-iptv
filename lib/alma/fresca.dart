import 'package:flutter/services.dart' show KeyDownEvent;
import 'package:flutter/widgets.dart';

import 'alma.dart';

/// Mantiene al día una hora («termina a las…») sin temporizadores: vuelve a
/// llamar a [builder], con un [Alma] recién hecho, cuando el usuario hace algo
/// que ya repinta la pantalla:
///
///  - se pulsa una tecla del mando con el foco dentro de lo que envuelve (así
///    se mueve el foco en la TV: de un botón de la ficha a otro, de una
///    tarjeta de Inicio a la siguiente), o el foco entra o sale de ahí;
///  - la ruta vuelve a estar delante (se cerró el reproductor u otra
///    pantalla);
///  - quien ya tiene un `onFocusChange` propio (táctil, foco programado) lo
///    pide con [AlmaFresca.refrescar].
///
/// Solo repinta si cambió el minuto. Con la pantalla quieta y nadie tocando
/// el mando no hace nada: la hora se corrige en cuanto alguien la mira de
/// verdad. Envuelve la zona que contiene los elementos enfocables Y la hora.
///
/// **Zona pequeña.** Una ficha (sus botones y su línea de hora) o una fila de
/// Inicio; nunca la pantalla entera ni un Inicio completo: al cambiar el
/// minuto se repinta todo lo que hay dentro del [builder].
///
/// No añade oyentes propios, no entra en el recorrido del foco y no se queda
/// con ninguna tecla (las deja pasar todas).
class AlmaFresca extends StatefulWidget {
  const AlmaFresca({super.key, required this.builder, this.now});

  final Widget Function(BuildContext context, Alma alma) builder;

  /// Reloj para pruebas.
  final DateTime Function()? now;

  /// Pone al día la hora de la [AlmaFresca] que envuelve a [context], si
  /// cambió el minuto. Para llamarlo desde un `onFocusChange` que ya exista.
  static void refrescar(BuildContext context) =>
      context.findAncestorStateOfType<_AlmaFrescaState>()?._alTocar();

  @override
  State<AlmaFresca> createState() => _AlmaFrescaState();
}

class _AlmaFrescaState extends State<AlmaFresca> {
  int _minuto = -1;

  static int _minutoDe(DateTime t) => t.millisecondsSinceEpoch ~/ 60000;

  void _alTocar() {
    if (!mounted) return;
    final alma = Alma.of(context, now: widget.now);
    if (_minutoDe(alma.now()) != _minuto) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    // Depender de la ruta repinta esto cuando vuelve a estar delante.
    ModalRoute.isCurrentOf(context);
    final alma = Alma.of(context, now: widget.now);
    _minuto = _minutoDe(alma.now());
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (_) => _alTocar(),
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent) _alTocar();
        return KeyEventResult.ignored;
      },
      child: widget.builder(context, alma),
    );
  }
}
