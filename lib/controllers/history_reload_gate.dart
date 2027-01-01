import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/services/player_state.dart';

/// Aplaza la recarga de «Continuar viendo» mientras hay un reproductor encima.
///
/// El reproductor guarda por dónde va cada 20 s y lo anuncia; el Inicio, que
/// sigue montado debajo, recargaba y se reconstruía cada vez, sin que nadie lo
/// viera. Ahora se apunta y se recarga UNA vez cuando el reproductor se cierra.
class HistoryReloadGate {
  /// [playing]: verdadero mientras hay un reproductor; de fábrica,
  /// [PlayerState.playerActive].
  HistoryReloadGate(this._reload, {ValueListenable<bool>? playing})
      : _playing = playing ?? PlayerState.playerActive;

  final void Function() _reload;
  final ValueListenable<bool> _playing;

  bool _pending = false;
  Timer? _soon;

  /// Hay una recarga apuntada.
  bool get pending => _pending;

  /// El historial cambió.
  void changed() {
    if (!_playing.value) {
      _forget();
      _reload();
      return;
    }
    if (_pending) return;
    _pending = true;
    _playing.addListener(_onPlaying);
  }

  void _onPlaying() {
    if (_playing.value || _soon != null) return;
    // El aviso llega dentro del `dispose` del reproductor, con el árbol
    // cerrado: recargar ahí mismo reconstruiría el Inicio a destiempo.
    _soon = Timer(Duration.zero, () {
      _soon = null;
      if (_playing.value) return; // se abrió otro entre medias: sigue apuntada
      _forget();
      _reload();
    });
  }

  void _forget() {
    if (_pending) _playing.removeListener(_onPlaying);
    _pending = false;
    _soon?.cancel();
    _soon = null;
  }

  void dispose() => _forget();
}
