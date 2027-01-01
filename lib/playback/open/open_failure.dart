/// Por qué no se abre algo: la misma clasificación para el directo y para el
/// cine y las series.
///
/// mpv dice «Failed to open» para todo, así que se decide por el código con el
/// que contesta el servidor.
enum OpenFailure {
  /// Caído, callado, 5xx, demasiadas peticiones…: puede pasarse solo.
  temporary,

  /// 401 o 403: el proveedor no deja.
  refused,

  /// 404 o 410: no existe.
  missing;

  /// [status]: null si no contestó.
  static OpenFailure of(int? status) => switch (status) {
        401 || 403 => refused,
        404 || 410 => missing,
        _ => temporary,
      };
}
