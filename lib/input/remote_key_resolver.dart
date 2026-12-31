import 'package:flutter/services.dart';
import 'package:rensi_iptv/input/remote_bindings_store.dart';
import 'package:rensi_iptv/input/remote_key.dart';
import 'package:rensi_iptv/input/rensi_action.dart';

/// Puerta para quien prefiera preguntar «¿qué acción es esta tecla?» en vez de
/// comparar `LogicalKeyboardKey`:
///
/// ```dart
/// switch (RemoteKeyResolver.actionOf(event, RemoteContext.vodPlayer)) {
///   RensiAction.togglePlay => …,
/// }
/// ```
///
/// Un consumidor que resuelve por aquí NO necesita más para el remapeo de la
/// pulsación corta: con [RemoteKeyInterceptor] instalado, las teclas cambiadas
/// por el usuario ya le llegan traducidas o como acción registrada.
abstract final class RemoteKeyResolver {
  static RensiAction actionOf(
    KeyEvent event,
    RemoteContext context, {
    KeyPress press = KeyPress.short,
  }) =>
      RemoteBindingsStore.instance.bindings
          .actionOf(context, RemoteKey.fromEvent(event), press);
}
