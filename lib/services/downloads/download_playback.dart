import 'package:provider/provider.dart';

import '../../controllers/cast_sender_controller.dart';
import '../app_navigator.dart';
import '../player_state.dart';

/// Algo que se está viendo ahora mismo.
class ActivePlayback {
  const ActivePlayback({
    required this.contentId,
    this.url,
    this.localPath,
    this.playlistId,
  });

  final String contentId;

  /// Dirección del proveedor, si se ve de la red.
  final String? url;

  /// Archivo de este aparato, si se ve sin red (o se envía a la TV desde aquí).
  final String? localPath;

  /// Al enviar a la TV no se conoce la dirección, sí la lista.
  final String? playlistId;

  bool get usesProvider => localPath == null;
}

/// Conexiones con el proveedor que no son del reproductor ni de una descarga
/// (la vista previa de la guía): quién la tiene → dirección.
final sideConnections = <Object, String>{};

/// Lo que se está viendo en este aparato o se está enviando a la TV. Un vídeo
/// en pausa cuenta: mantiene abierta su conexión.
List<ActivePlayback> readActivePlayback() {
  final out = <ActivePlayback>[];
  if (PlayerState.isPlayerActive) {
    final item = PlayerState.currentContent;
    if (item != null) {
      final remote = item.url.startsWith('http');
      out.add(ActivePlayback(
        contentId: item.id,
        url: remote ? item.url : null,
        localPath: remote ? null : item.url,
      ));
    }
  }
  for (final url in sideConnections.values) {
    out.add(ActivePlayback(contentId: '', url: url));
  }
  final context = appNavigatorKey.currentContext;
  if (context != null) {
    try {
      final cast = Provider.of<CastSenderController>(context, listen: false);
      final media = cast.media;
      // Desde que se elige la TV: cuando empiece a pedir, el hueco ya está libre.
      if (cast.phase != CastPhase.idle &&
          cast.phase != CastPhase.error &&
          media != null) {
        out.add(ActivePlayback(
          contentId: media.channelId,
          localPath: media.contentType == 'file'
              ? media.localFilePath ?? ''
              : null,
          playlistId: media.playlistId,
        ));
      }
    } on ProviderNotFoundException {
      // Árbol sin casting (pruebas, modo receptor).
    }
  }
  return out;
}
