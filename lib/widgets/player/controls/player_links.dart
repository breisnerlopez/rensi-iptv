// Lo que los controles usan de otros módulos sin importarlos. Cada función la
// conecta su dueño una vez al arrancar la app; mientras esté a null, la opción
// correspondiente no aparece.
import 'dart:async';

import 'package:rensi_iptv/diagnostics/provider_response.dart';
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';

import 'player_controls_delegate.dart';

abstract final class PlayerLinks {
  /// Abre una sección de la app («Ir a…» y la tecla Live TV). Se llama con el
  /// reproductor ya cerrado y la posición guardada.
  static void Function(PlayerDestination destination)? openSection;

  /// Se espera antes de abrir (o reabrir) una dirección, como mucho 5 s: ahí las
  /// descargas ceden la conexión de esa cuenta. Se conecta con
  /// `PlayerLinks.beforeOpen = DownloadService.instance.yieldTo`.
  static Future<void> Function(String url)? beforeOpen;

  /// Qué contesta el servidor a [url], o null si calla o no se llega a él. Solo
  /// se lee el código: la conexión se corta sin bajar nada.
  static Future<int?> Function(String url, String userAgent, Duration within)
      httpStatus = _httpStatus;

  /// Corta la pregunta en marcha, si la hay: ya no hace falta la respuesta.
  static void stopAsking() => ProviderProbe.stop();

  /// ¿Es de un canal la pregunta que se va a hacer? (para el registro)
  static bool askingLive = false;

  /// La pregunta es la petición de diagnóstico: una, corta y cerrada. De paso
  /// deja apuntado (enmascarado) lo que contestan si no es vídeo.
  ///
  /// Si el relevo está grabando ese canal NO se pregunta: la pregunta es una
  /// conexión más con el proveedor, al mismo canal, y la cuenta tiene un tope.
  /// Se contesta null («calla»): quien pregunta lo trata como un fallo
  /// pasajero y reintenta por el relevo, que reengancha sin conexión nueva.
  static Future<int?> _httpStatus(
      String url, String userAgent, Duration within) async {
    if (recordingThere(url)) {
      askSkipped++;
      return null;
    }
    return asker(url, userAgent, within);
  }

  /// ¿Graba el relevo ese canal? Las pruebas lo sustituyen.
  static bool Function(String url) recordingThere = LiveRelay.isRecording;

  /// La pregunta de verdad; las pruebas cuentan cuántas se hacen.
  static Future<int?> Function(String url, String userAgent, Duration within)
      asker = (url, userAgent, within) =>
          ProviderProbe.ask(url, userAgent, within, live: askingLive);

  /// Preguntas que no se hicieron por estar grabando (para el diagnóstico).
  static int askSkipped = 0;

  /// Identidad en la cola: dos listas pueden usar el mismo id para canales
  /// distintos, y la búsqueda las mezcla.
  static (String?, String) keyOf(ContentItem item) =>
      (item.liveStream?.playlistId ?? item.m3uItem?.playlistId, item.id);

  /// [keyOf] en una cadena: para recordar «último canal».
  static String recallKey(ContentItem item) =>
      '${keyOf(item).$1 ?? ''}\u0001${item.id}';

  /// ¿Son el mismo? Si uno no dice de qué lista es, basta el id.
  static bool same(ContentItem a, ContentItem b) {
    final (la, ia) = keyOf(a);
    final (lb, ib) = keyOf(b);
    return ia == ib && (la == null || lb == null || la == lb);
  }

  /// Trae a la cola el canal con ese número cuando no está en ella (un grupo de
  /// miles se carga por partes). Falso si no existe o está bloqueado.
  static Future<bool> Function(int number)? loadNumber;

  /// ¿Se da la vuelta al llegar al final de la cola? No, si es solo un trozo del
  /// grupo: se saltaría al otro extremo del trozo. Null = sí.
  static bool Function()? zapWraps;

  /// «Ver desde el principio» el programa del canal que se ve, si tiene archivo.
  /// Se llama con el reproductor abierto: quien la conecta lo cierra.
  static void Function()? startOver;

  /// Número de canal del proveedor, o null si la lista no lo trae.
  static int? Function(ContentItem item)? channelNumber =
      (item) => item.liveStream?.number;
}
