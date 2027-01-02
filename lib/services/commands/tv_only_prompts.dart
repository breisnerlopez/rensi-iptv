// Lo que solo se contesta delante de la TV, con su mando: mientras haya una
// pregunta abierta (borrar, restaurar, el PIN) el mando del móvil no pulsa ni
// escribe; en una zona delicada (listas y cuentas, aparatos, copia) puede
// moverse y salir, nada más.
abstract final class TvOnlyPrompts {
  static final Map<Object, String> _open = {};
  static final Map<Object, String> _guards = {};

  /// Empieza una pregunta. Devuelve el asa con la que cerrarla.
  static Object enter(String reason) {
    final handle = Object();
    _open[handle] = reason;
    return handle;
  }

  /// Empieza una zona delicada. Se cierra con [leave].
  static Object guard(String reason) {
    final handle = Object();
    _guards[handle] = reason;
    return handle;
  }

  static void leave(Object handle) {
    _open.remove(handle);
    _guards.remove(handle);
  }

  /// Hay una pregunta o una zona delicada abierta ahora.
  static bool get active => _open.isNotEmpty || _guards.isNotEmpty;

  /// Solo hay zonas delicadas: desde fuera se puede pasar y salir.
  static bool get navigable => _open.isEmpty && _guards.isNotEmpty;

  /// Solo para pruebas.
  static void reset() {
    _open.clear();
    _guards.clear();
  }
}
