import 'package:flutter/foundation.dart';

/// Muchos proveedores cierran la conexión de un canal cada pocos segundos o
/// minutos. Para FFmpeg eso es un fin de archivo, mpv da el canal por terminado
/// y había que recargarlo: el decodificador se destruye y se vuelve a crear, y
/// la TV deja la imagen en negro un par de segundos (medido en una MediaTek).
/// Con esto la conexión se repone DENTRO del mismo flujo y el decodificador ni
/// se entera.
///
/// Van en `stream-lavf-o`: quien abre la conexión es mpv, y en `demuxer-lavf-o`
/// estas opciones no hacen nada. Solo en directo: en un archivo, el fin es el
/// fin. Un intento al momento y otro al segundo; si no, el fin de flujo llega
/// como siempre y el reproductor recarga. Un 4xx no se reintenta, y un servidor
/// que calla sin cerrar no es un fin de archivo: eso sigue como estaba.
abstract final class LiveReconnect {
  // Sin `reconnect=1`: ese repone también tras un tiempo de espera agotado, y
  // FFmpeg abre la conexión nueva con la vieja aún abierta (`http_seek_internal`):
  // dos a la vez, que muchos proveedores rechazan. Del servidor colgado se
  // sigue ocupando el vigilante, como siempre.
  static const standard =
      'reconnect_at_eof=1,reconnect_streamed=1,reconnect_delay_max=2';

  static String _options = standard;
  static String get options => _options;

  /// Las pruebas miden también cómo era sin esto.
  @visibleForTesting
  static set options(String value) => _options = value;
}
