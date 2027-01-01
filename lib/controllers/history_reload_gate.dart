import 'dart:async';

import 'package:rensi_iptv/services/player_state.dart';

/// Aplaza la recarga de «Continuar viendo» mientras hay un reproductor encima.
///
/// El reproductor guarda por dónde va cada 20 s y lo anuncia; el Inicio, que
/// sigue montado debajo, recargaba y se reconstruía cada vez, sin que nadie lo
/// viera. Ahora se apunta y se recarga UNA vez cuando el reproductor se cierra.
class HistoryReloadGate {
  HistoryReloadGate(
    this._reload, {
    bool Function()? playing,
    this.poll = const Duration(milliseconds: 500),
  }) : _playing = playing ?? (() => PlayerState.isPlayerActive);

  final void Function() _reload;
  final bool Function() _playing;

  /// Cada cuánto se mira si el reproductor se fue: no avisa al cerrarse.
  final Duration poll;

  Timer? _waiting;

  /// Hay una recarga apuntada.
  bool get pending => _waiting != null;

  /// El historial cambió.
  void changed() {
    if (!_playing()) {
      _waiting?.cancel();
      _waiting = null;
      _reload();
      return;
    }
    _waiting ??= Timer.periodic(poll, (_) {
      if (_playing()) return;
      _waiting?.cancel();
      _waiting = null;
      _reload();
    });
  }

  void dispose() {
    _waiting?.cancel();
    _waiting = null;
  }
}
