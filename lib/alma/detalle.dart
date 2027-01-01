import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/services/app_lock.dart';

import 'interruptores.dart';

/// A qué interruptor obedece una pieza.
enum AlmaPieza { detalles, sorpresas, juegos }

/// La compuerta de todo detalle que se pinta (salvo los relojes, que salen
/// siempre): con su interruptor apagado, o con la app cerrada con PIN, no
/// monta nada y ni siquiera llama a [builder] — no se calcula la frase.
///
/// No escucha nada ni guarda estado: mira `AlmaSwitches.now` al pintar. La
/// pantalla que lo contiene ya hizo `AlmaSwitches.read()` en su carga.
/// [builder] puede devolver null cuando no hay nada que decir.
///
/// Las pruebas de «cero impacto» buscan [AlmaVisible] en el árbol
/// (`test/alma/cero_impacto.dart`).
class AlmaDetalle extends StatelessWidget {
  const AlmaDetalle({
    super.key,
    this.pieza = AlmaPieza.detalles,
    required this.builder,
  });

  final AlmaPieza pieza;
  final Widget? Function(BuildContext context) builder;

  /// ¿Se pinta ahora una pieza de [pieza]?
  static bool shows(AlmaPieza pieza) {
    if (AppLock.locked.value) return false;
    final s = AlmaSwitches.now;
    return switch (pieza) {
      AlmaPieza.detalles => s.detalles,
      AlmaPieza.sorpresas => s.sorpresas,
      AlmaPieza.juegos => s.juegos,
    };
  }

  @override
  Widget build(BuildContext context) {
    if (!shows(pieza)) return const SizedBox.shrink();
    final child = builder(context);
    return child == null ? const SizedBox.shrink() : AlmaVisible(child: child);
  }
}

/// Marca en el árbol de que hay un detalle a la vista.
class AlmaVisible extends StatelessWidget {
  const AlmaVisible({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}
