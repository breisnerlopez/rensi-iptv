import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/playback/open/quick_open.dart';
import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';
import 'package:rensi_iptv/repositories/prefs/decoder_prefs.dart';
import 'package:rensi_iptv/services/cast/cast_events.dart';
import 'package:rensi_iptv/services/download_service.dart';
import 'package:rensi_iptv/services/downloads/download_playback.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/utils/connectivity_helper.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

/// Con el foco quieto en «Reproducir» de una ficha, va bajando el índice de la
/// película: en un MP4 está al final y puede pesar más de 15 MB, segundos en negro
/// al abrir. Al irse el foco, salir de la app o reproducir, se corta.
///
/// Muchas cuentas admiten una sola conexión: si hay cualquier otra en uso, o el
/// proveedor acaba de rechazar algo, no se pide nada.
class IndexAhead with WidgetsBindingObserver {
  IndexAhead(this.focus, this.url) {
    focus.addListener(_moved);
    WidgetsBinding.instance.addObserver(this);
  }

  static const Duration rest = Duration(milliseconds: 700);

  @visibleForTesting
  static bool Function() isTv = () => ResponsiveHelper.isTelevisionDevice;
  @visibleForTesting
  static Future<void> Function(String url) fetch = QuickOpen.ahead;
  @visibleForTesting
  static Future<void> Function() cut = QuickOpen.stopAhead;

  final FocusNode focus;

  /// Lo que se reproduciría ahora, o null si aún no se sabe.
  final String? Function() url;

  Timer? _timer;
  bool _asked = false, _closed = false;

  void _moved() {
    if (!focus.hasPrimaryFocus) return stop();
    if (_asked || (_timer?.isActive ?? false)) return;
    _timer = Timer(rest, _start);
  }

  Future<void> _start() async {
    final target = url();
    if (target == null) {
      _timer = Timer(rest, _start);
      return;
    }
    _asked = true;
    if (!await allowed() || !_asked || _closed) return;
    // Que las descargas sepan que la conexión está cogida.
    sideConnections[this] = target;
    await fetch(target);
    sideConnections.remove(this);
  }

  /// Corta lo que hubiera en marcha.
  void stop() {
    _timer?.cancel();
    if (!_asked) return;
    _asked = false;
    sideConnections.remove(this);
    unawaited(cut());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return stop();
    _moved();
  }

  void dispose() {
    stop();
    _closed = true;
    focus.removeListener(_moved);
    WidgetsBinding.instance.removeObserver(this);
  }

  static Future<bool> allowed() async {
    bool free() =>
        !PlayerState.isPlayerActive &&
        !PlayerState.replacing &&
        !CastEvents.sessionActive &&
        !QuickOpen.providerFailed &&
        readActivePlayback().isEmpty;
    if (!isTv() || !free()) return false;
    if (!await indexAheadEnabled.read()) return false;
    if (await externalPlayerDefault.read()) return false;
    if (await ConnectivityHelper.isCellularOnly()) return false;
    final downloads = await DownloadService.instance.all();
    // Otra vez: mientras se preguntaba pudo empezar algo.
    return free() && !downloads.any((d) => d.status == 'downloading');
  }
}
