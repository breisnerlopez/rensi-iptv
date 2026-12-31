// La TV como receptora con otra app delante: servicio en primer plano que la
// mantiene localizable, y abrir Rensi cuando un teléfono envía algo.
// Lado Android: cast/CastReceiverPlugin.kt.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

class CastReceiverBackground {
  const CastReceiverBackground();

  static const _channel =
      MethodChannel('info.breisner.rensi.iptv/castreceiver');

  Future<bool> _ask(String method, [Object? args]) async {
    try {
      return await _channel.invokeMethod<bool>(method, args) ?? false;
    } catch (_) {
      return false; // no es Android, o un test
    }
  }

  /// Empieza a mantener vivo el receptor. Android solo lo permite con la app
  /// delante.
  Future<bool> keepAlive({
    required String title,
    required String text,
    required String channel,
    required String channelDescription,
  }) =>
      _ask('keepAlive', {
        'title': title,
        'text': text,
        'channel': channel,
        'channelDescription': channelDescription,
      });

  Future<void> release() => _ask('release');

  /// Puede abrirse sola con otra app delante.
  Future<bool> canOpen() => _ask('canOpen');

  /// Lleva al ajuste del sistema que lo permite. false = no lo hay.
  Future<bool> askOpen() => _ask('askOpen');

  bool get inFront {
    final state = WidgetsBinding.instance.lifecycleState;
    // null: aún no ha llegado ningún aviso, así que acaba de abrirse.
    return state == null ||
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
  }

  /// Trae Rensi delante si no lo está. false = no se pudo: en segundo plano no se
  /// pinta nada, y el vídeo sonaría sin verse.
  Future<bool> bringToFront() async {
    if (inFront) return true;
    if (!await _ask('open')) return false;
    for (var i = 0; i < 50 && !inFront; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return inFront;
  }
}
