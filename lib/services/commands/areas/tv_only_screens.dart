// Pantallas de la TV que solo se manejan delante de ella, y ventanas
// emergentes que sí se recorren desde fuera. Es la otra mitad de
// `TvOnlyPrompts` (de la base, `../tv_only_prompts.dart`):
//
//  * una PREGUNTA (`TvOnlyPrompts`: un diálogo, «¿Pegar lo enviado?», un
//    PIN) cierra el paso a todo: las órdenes `yieldsToPrompts` contestan
//    `busy` en el despacho, también «atrás»;
//  * una PANTALLA solo de la TV ([TvOnlyScreens]: conectar el móvil, control
//    parental, alta de listas) cierra el paso a las teclas salvo «atrás»,
//    que solo sirve para salir de ella, y —si es un formulario— deja
//    escribir en el campo que enfocó quien está delante.
//
// Las pantallas se apuntan con los widgets de
// `lib/screens/companion/companion_marks.dart`.
abstract final class TvOnlyScreens {
  static final Map<Object, ({String reason, bool allowsText, bool action})>
      _open = {};

  /// Las ventanas emergentes que SÍ se recorren desde fuera (las apunta
  /// `remoteNavigable`): paneles que ni conceden ni destruyen nada. Todo lo
  /// emergente que no esté aquí es una pregunta.
  static final Set<Object> navigable = {};

  /// Entra una pantalla que solo se maneja delante de la TV ([reason], para
  /// el registro). [allowsText]: es un formulario; se puede escribir desde
  /// fuera en el campo que enfocó quien está delante, pero no enviarlo.
  /// Devuelve el asa con la que soltarla.
  ///
  /// [action]: no es una pantalla sino UNA fila o botón (descargar, refrescar
  /// la guía): con el foco encima, desde fuera no se pulsa, pero sí se pasa
  /// de largo con la cruceta.
  static Object enter(String reason,
      {bool allowsText = false, bool action = false}) {
    final handle = Object();
    _open[handle] = (reason: reason, allowsText: allowsText, action: action);
    return handle;
  }

  static void leave(Object handle) => _open.remove(handle);

  /// Hay puesta una pantalla solo de la TV.
  static bool get active => _open.isNotEmpty;

  /// Una tecla de fuera no pasa. [back]: es «atrás», que siempre se deja.
  /// [move]: es la cruceta, que se deja si lo cerrado es solo una fila.
  static bool blocksKey({required bool back, bool move = false}) {
    if (back || _open.isEmpty) return false;
    return !move || _open.values.any((e) => !e.action);
  }

  /// No se puede escribir desde fuera.
  static bool get blocksText => _open.values.any((e) => !e.allowsText);

  /// Qué pantallas lo cierran ahora (pruebas y registro).
  static List<String> get reasons => [for (final e in _open.values) e.reason];

  /// Solo para pruebas.
  static void reset() {
    _open.clear();
    navigable.clear();
  }
}
