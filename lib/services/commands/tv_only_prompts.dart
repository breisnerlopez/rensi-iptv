// Preguntas que solo se contestan delante de la TV, con su mando («¿Recibir la
// configuración?», «¿Pegar lo enviado?», el PIN parental, el código de
// emparejar). Mientras haya una, nadie de fuera pulsa teclas ni escribe: las
// órdenes que se declaran `yieldsToPrompts` contestan `busy`.
//
// De la base para que lo usen todas las áreas; la cara app lo reexporta.
abstract final class TvOnlyPrompts {
  static final Map<Object, String> _open = {};

  /// Comprobaciones de la app: true = hay una pregunta en pantalla (la app
  /// añade «hay un diálogo encima»).
  static final List<bool Function()> checks = [];

  /// Empieza una pregunta ([reason], para el registro). Devuelve el asa con
  /// la que cerrarla.
  static Object enter(String reason) {
    final handle = Object();
    _open[handle] = reason;
    return handle;
  }

  static void leave(Object handle) {
    _open.remove(handle);
    _guards.remove(handle);
  }

  static final Map<Object, String> _guards = {};

  /// Empieza una ZONA delicada ([reason], para el registro): una pantalla o
  /// una fila donde se borran datos, se cambian el PIN, las cuentas del
  /// proveedor, los aparatos o la copia. No es una pregunta: desde fuera se
  /// puede pasar por ella (flechas y ATRÁS, ver [navigable]), pero nadie de
  /// fuera pulsa, acepta ni escribe. Se cierra con [leave].
  static Object guard(String reason) {
    final handle = Object();
    _guards[handle] = reason;
    return handle;
  }

  /// Hay una zona delicada abierta ahora.
  static bool get guarded => _guards.isNotEmpty;

  /// Lo único que hay es una zona delicada, sin pregunta abierta: quien
  /// maneja la pantalla desde fuera puede moverse y salir, nada más.
  static bool get navigable => _guards.isNotEmpty && !_asking;

  static int _originating = 0;

  /// Hay en marcha algo cuyas preguntas son solo-TV (una orden del
  /// asistente): el PIN o la confirmación destructiva que la app abra
  /// mientras tanto tampoco los contesta nadie de fuera. Las mismas
  /// preguntas abiertas por la persona con su mando siguen aceptando el
  /// mando del móvil.
  static bool get originating => _originating > 0;

  /// Ejecuta [body] marcando como solo-TV las preguntas que abra.
  static Future<T> originate<T>(Future<T> Function() body) async {
    _originating++;
    try {
      return await body();
    } finally {
      _originating--;
    }
  }

  /// Hay una pregunta o una zona delicada abierta ahora: lo de fuera cede.
  static bool get active => _guards.isNotEmpty || _asking;

  static bool get _asking {
    if (_open.isNotEmpty) return true;
    for (final check in checks.toList()) {
      try {
        if (check()) return true;
      } catch (_) {
        // Si no se puede saber, se supone que sí: mejor negar una tecla.
        return true;
      }
    }
    return false;
  }

  /// Solo para pruebas.
  static void reset() {
    _open.clear();
    _guards.clear();
    checks.clear();
    _originating = 0;
  }
}
