// Lo que los controles usan de otros módulos sin importarlos. Cada función la
// conecta su dueño una vez al arrancar la app; mientras esté a null, la opción
// correspondiente no aparece.
import 'dart:io';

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

  /// ¿El servidor de [url] no contesta? Solo se conecta, sin pedirle nada:
  /// distingue una caída de un rechazo (403), en el que no hay que insistir.
  static Future<bool> Function(String url) serverDown = _serverDown;

  static Future<bool> _serverDown(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return false;
    try {
      final s = await Socket.connect(uri.host, uri.port,
          timeout: const Duration(seconds: 4));
      s.destroy();
      return false;
    } on SocketException {
      return true;
    } catch (_) {
      return false;
    }
  }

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
