// Lo que los controles usan de otros módulos sin importarlos. Cada función la
// conecta su dueño una vez al arrancar la app; mientras esté a null, la opción
// correspondiente no aparece.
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

  /// Número de canal del proveedor, o null si la lista no lo trae.
  static int? Function(ContentItem item)? channelNumber =
      (item) => item.liveStream?.number;
}
