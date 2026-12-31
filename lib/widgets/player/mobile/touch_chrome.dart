import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Lo que la capa táctil cuenta a lo que `player_widget.dart` pinta encima de
/// ella. Sin capa (TV, escritorio) se queda en sus valores de partida.
abstract final class TouchChrome {
  /// Pantalla bloqueada: nada más puede responder.
  static final ValueNotifier<bool> locked = ValueNotifier(false);

  /// Lo que ocupan por abajo las barras a la vista; 0 si no están.
  static final ValueNotifier<double> bottom = ValueNotifier(0);

  static final Listenable changes = Listenable.merge([locked, bottom]);

  /// La capa se va. En otro turno: quien escucha no puede reconstruirse
  /// mientras el árbol se desmonta.
  static void reset() => Future.microtask(() {
    locked.value = false;
    bottom.value = 0;
  });

  /// El bloqueo también vale para un teclado. Quedan ATRÁS (enseña cómo
  /// desbloquear), el volumen y los botones de unos auriculares.
  static bool blocks(LogicalKeyboardKey key) =>
      locked.value && !_whileLocked.contains(key);

  static final Set<LogicalKeyboardKey> _whileLocked = {
    LogicalKeyboardKey.goBack,
    LogicalKeyboardKey.browserBack,
    LogicalKeyboardKey.escape,
    LogicalKeyboardKey.audioVolumeUp,
    LogicalKeyboardKey.audioVolumeDown,
    LogicalKeyboardKey.audioVolumeMute,
    LogicalKeyboardKey.mediaPlay,
    LogicalKeyboardKey.mediaPause,
    LogicalKeyboardKey.mediaPlayPause,
    LogicalKeyboardKey.mediaStop,
    LogicalKeyboardKey.headsetHook,
    LogicalKeyboardKey.power,
  };
}
