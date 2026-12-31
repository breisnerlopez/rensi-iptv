import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/playback/mpv_plane_controller.dart';
import 'package:rensi_iptv/screens/epg/epg_reminders.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/video_decoder_session.dart';

/// Cierra el reproductor en marcha y, solo cuando ha soltado del todo su
/// conexión, llama a [open]. Abrir antes serían dos conexiones con el proveedor,
/// que a muchas cuentas les cuesta el corte. Falso, sin abrir nada, si no
/// termina de cerrarse.
Future<bool> replacePlayer(
  NavigatorState navigator,
  Future<void> Function() open, {
  Duration limit = const Duration(seconds: 12),
  @visibleForTesting bool Function(Widget w)? isPlayer,
}) async {
  PlayerState.replacing = true;
  try {
    await EpgReminderAlerts.closeActivePlayer(navigator, isPlayer: isPlayer);
    if (PlayerState.isPlayerActive) return false;
    await VideoDecoderSession.previousReleased();
    await MpvPlaneController.previousReleased();
    final closed = await PlayerState.released
        .then((_) => true, onError: (_) => true)
        .timeout(limit, onTimeout: () => false);
    if (!closed || !navigator.mounted) return false;
    await open();
    return true;
  } finally {
    PlayerState.replacing = false;
  }
}
