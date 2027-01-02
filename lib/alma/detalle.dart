import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/services/app_lock.dart';

import 'interruptores.dart';

/// De qué clase es una pieza, para la única regla de «¿se enseña ahora?»
/// ([almaPermite], que desde fuera se llama `Alma.permite`).
enum AlmaPieza {
  /// Una hora de reloj («termina a las…»). No nombra nada.
  hora,

  /// Una frase que habla de un título o del historial («lo dejaste el
  /// martes», «te quedan 2 episodios», el saludo con lo que estabas viendo).
  titulo,

  /// Un huevo de pascua.
  sorpresa,

  /// La sala de atrás y sus juegos.
  juego,
}

/// LA regla, en un solo sitio:
///
///  - Todo lo nuevo obedece a su interruptor: horas y frases, a
///    `alma_detalles`; sorpresas, a `alma_huevos`; juegos, a `alma_juegos`.
///  - El bloqueo de la app calla lo que lleva título (y sorpresas y juegos);
///    las horas, no.
///  - La hora de fin que ya existía en la cabecera del reproductor de TV se
///    muestra siempre: no pasa por aquí ni por `Alma`.
///
/// No escucha nada: mira `AlmaSwitches.now` y `AppLock.locked` al preguntar.
bool almaPermite(AlmaPieza pieza) {
  final s = AlmaSwitches.now;
  return switch (pieza) {
    AlmaPieza.hora => s.detalles,
    AlmaPieza.titulo => s.detalles && !AppLock.locked.value,
    AlmaPieza.sorpresa => s.sorpresas && !AppLock.locked.value,
    AlmaPieza.juego => s.juegos && !AppLock.locked.value,
  };
}

/// La compuerta de todo detalle que se pinta: si [almaPermite] dice que no,
/// no monta nada y ni siquiera llama a [builder] — no se calcula la frase.
///
/// No escucha nada ni guarda estado. [builder] puede devolver null cuando no
/// hay nada que decir. Las pruebas de «cero impacto» buscan [AlmaVisible] en
/// el árbol (`test/alma/cero_impacto.dart`).
class AlmaDetalle extends StatelessWidget {
  const AlmaDetalle({
    super.key,
    this.pieza = AlmaPieza.titulo,
    required this.builder,
  });

  final AlmaPieza pieza;
  final Widget? Function(BuildContext context) builder;

  @override
  Widget build(BuildContext context) {
    if (!almaPermite(pieza)) return const SizedBox.shrink();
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
