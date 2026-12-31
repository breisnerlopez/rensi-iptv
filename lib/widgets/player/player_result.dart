import 'package:rensi_iptv/models/playlist_content_model.dart';

/// Por qué se acabó la reproducción.
enum PlayerEnd {
  /// Se vio el último título de la cola hasta el final. Con «reproducir
  /// siguiente» apagado, un episodio intermedio visto entero acaba como
  /// [closedByUser]: mirar `position` y `duration`.
  completed,

  /// Se cortó la conexión o el servidor no respondió, ya sin reintentos.
  networkError,

  /// El motor no pudo con el archivo.
  playbackError,

  /// El usuario salió.
  closedByUser,
}

/// Cómo acabó el reproductor. Llega a [PlayerWidget.onFinished] y, si la ruta se
/// abrió como `Route<PlayerResult>`, también como su valor al cerrarse. Una ruta
/// que cierra el sistema (ATRÁS en el teléfono) devuelve null: quien necesite
/// siempre el motivo debe usar [PlayerWidget.onFinished], que solo falta si la
/// ruta se retira del navegador sin cerrarla (`removeRoute`).
class PlayerResult {
  const PlayerResult({
    required this.end,
    required this.item,
    required this.position,
    required this.duration,
  });

  final PlayerEnd end;

  /// Lo último que sonó, que tras un avance automático no es lo que se abrió.
  final ContentItem item;
  final Duration position;

  /// Cero si no se llegó a saber.
  final Duration duration;

  @override
  String toString() =>
      'PlayerResult(${end.name}, ${position.inSeconds}/${duration.inSeconds} s)';
}
