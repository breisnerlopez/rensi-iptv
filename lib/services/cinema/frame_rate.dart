import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/repositories/prefs/cine_prefs.dart';
import 'package:rensi_iptv/services/mpv_properties.dart';

import 'cinema_device.dart';

/// Modo de pantalla en el que un vídeo de [fps] sale sin tirones, o null para no
/// tocar nada: ya va bien, no hay ninguno mejor o cambiar haría parpadear la
/// imagen y [seamlessOnly] no lo permite.
ScreenMode? chooseScreenMode(ScreenModes screen, double fps,
    {required bool seamlessOnly}) {
  final now = screen.current;
  if (now == null || !(fps >= 10 && fps <= 130)) return null;
  // Cuánto se aparta de un múltiplo exacto: 24 en 60 Hz es el tirón de siempre;
  // 23,976 en 24 Hz es un fotograma repetido cada 40 s.
  double error(ScreenMode m) {
    final times = (m.hz / fps).round();
    return times < 1 ? 1 : (m.hz / (fps * times) - 1).abs();
  }

  const exact = 0.0004, close = 0.0015;
  int quality(ScreenMode m) {
    final e = error(m);
    return e <= exact ? 2 : e <= close ? 1 : 0;
  }

  var best = now;
  for (final m in screen.modes) {
    if (m.width != now.width || m.height != now.height) continue;
    if (seamlessOnly && !now.seamless.any((hz) => (hz - m.hz).abs() < 0.01)) {
      continue;
    }
    final better = quality(m) - quality(best);
    // Entre dos igual de buenos, el que ya está; si hay que cambiar, el más
    // rápido: los menús también se mueven.
    if (better > 0 || better == 0 && best != now && m.hz > best.hz) best = m;
  }
  return best == now ? null : best;
}

/// Pone la pantalla a la frecuencia del vídeo y la devuelve al salir.
class FrameRateMatcher {
  FrameRateMatcher(this.player, {required this.isLive}) {
    _sub = player.stream.videoParams.listen((p) {
      if ((p.dw ?? 0) > 0) unawaited(_match());
    });
  }

  final Player player;
  final bool isLive;
  StreamSubscription<dynamic>? _sub;
  bool _changed = false;
  bool _disposed = false;
  bool _busy = false;

  /// `false` cuando el usuario no quiere que se toque la frecuencia. Lo mira
  /// también el plano, que da su propia pista al compositor.
  static bool hintAllowed = true;

  static Future<String> modeFor({required bool isLive}) async {
    final scope = await afrScopePref.read();
    final applies = scope == 'all' || (scope == 'live') == isLive;
    final mode = applies ? await afrModePref.read() : 'off';
    hintAllowed = mode != 'off';
    return mode;
  }

  Future<void> _match() async {
    if (_busy || _disposed) return;
    _busy = true;
    try {
      final mode = await modeFor(isLive: isLive);
      if (mode == 'off' || !CinemaDevice.screen.value.canChangeRate) return;
      final fps =
          double.tryParse(await MpvProperties.read(player, 'container-fps'));
      if (fps == null || _disposed) return;
      await CinemaDevice.load(); // el modo activo pudo cambiar
      final best = chooseScreenMode(CinemaDevice.screen.value, fps,
          seamlessOnly: mode != 'always');
      if (best == null || _disposed) return;
      debugPrint('RENSI_CINE pantalla fps=${fps.toStringAsFixed(3)}'
          ' hz=${best.hz.toStringAsFixed(2)} modo=$mode');
      _changed = true;
      await CinemaDevice.setScreenMode(best.id);
    } finally {
      _busy = false;
    }
  }

  void dispose() {
    _disposed = true;
    unawaited(_sub?.cancel());
    if (_changed) unawaited(CinemaDevice.setScreenMode(0));
  }
}
