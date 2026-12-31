// Acceso opcional del receptor de casting al motor del reproductor.
//
// PlayerWidget avisa hoy por EventBus de posición, pausa, volumen y pistas; con
// eso el receptor funciona. Lo que no publica (búfer, errores, retardos y
// edición de la cola en caliente) lo obtiene de aquí si el reproductor se
// registra:
//
//   initState:  CastPlayerBridge.attach(_player, replaceQueue: _replaceQueue);
//   dispose:    CastPlayerBridge.detach(_player);
//
// Sin registrarse, el receptor simplemente no anuncia esas capacidades y el
// móvil no enseña los controles.
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import '../../models/playlist_content_model.dart';
import '../mpv_properties.dart';

class CastPlayerBridge {
  CastPlayerBridge._(this.player, this.replaceQueue);

  final Player player;

  /// Cambia la cola sin cortar lo que suena; [index] es la posición del elemento
  /// en curso dentro de la nueva. Devuelve false si no pudo.
  final bool Function(List<ContentItem> queue, int index)? replaceQueue;

  static final ValueNotifier<CastPlayerBridge?> current = ValueNotifier(null);

  static void attach(Player player,
      {bool Function(List<ContentItem> queue, int index)? replaceQueue}) {
    current.value = CastPlayerBridge._(player, replaceQueue);
  }

  /// Solo suelta si sigue siendo el registrado: al cambiar de contenido el
  /// reproductor nuevo se registra antes de que el viejo se destruya.
  static void detach(Player player) {
    if (identical(current.value?.player, player)) current.value = null;
  }

  /// Cambia una propiedad de mpv sin bloquear la interfaz.
  Future<void> applyProperty(String name, String value) =>
      MpvProperties.write(player, name, value);
}
