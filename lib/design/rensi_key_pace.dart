import 'package:clock/clock.dart';
import 'package:flutter/services.dart';

/// Freno ÚNICO de la tecla mantenida: 12 movimientos por segundo como mucho.
///
/// Mide el tiempo con el reloj de la app, NUNCA con `KeyEvent.timeStamp`: el
/// motor de Flutter para Android lo rellena con `KeyEvent.getEventTime()`, en
/// milisegundos, y Dart lo lee como microsegundos. Un freno de 83 ms medido con
/// él duraba 83 segundos y se tragaba todas las repeticiones del mando.
abstract final class RensiKeyPace {
  static const Duration minStep = Duration(milliseconds: 83);

  static DateTime? _last;
  static KeyEvent? _judged;
  static bool _verdict = false;

  /// True si [event] es una repetición que llega demasiado pronto y hay que
  /// descartar. Se puede preguntar varias veces por el mismo evento.
  static bool tooSoon(KeyEvent event) {
    if (identical(event, _judged)) return _verdict;
    _judged = event;
    final last = _last;
    final now = clock.now();
    if (event is KeyRepeatEvent && last != null) {
      final since = now.difference(last);
      // Negativo: han puesto el aparato en hora. No se pierde la pulsación.
      if (!since.isNegative && since < minStep) return _verdict = true;
    }
    _last = now;
    return _verdict = false;
  }
}
