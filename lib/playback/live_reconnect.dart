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
/// como siempre y el reproductor recarga. Un 4xx acaba igual en fin de flujo.
abstract final class LiveReconnect {
  // `reconnect=1` ya lo pone mpv por su cuenta; lo que faltaba para un canal
  // (que no se puede rebobinar) es `reconnect_streamed`. Va escrito para que
  // no dependa de eso. OJO: FFmpeg repone igual una conexión que CALLA (agota
  // los 5 s de espera) que una que el servidor cierra, y en el primer caso abre
  // la nueva con la vieja aún sin soltar (`http_seek_internal`): un instante
  // con dos. Si el proveedor la rechaza, sigue la vieja y todo va como antes.
  static const standard =
      'reconnect=1,reconnect_at_eof=1,reconnect_streamed=1,reconnect_delay_max=2';

  static String _options = standard;
  static String get options => _options;

  /// Las pruebas miden también cómo era sin esto.
  @visibleForTesting
  static set options(String value) => _options = value;
}
