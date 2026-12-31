import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/diagnostics/drawing_surface.dart';
import 'package:rensi_iptv/diagnostics/glyph_probe.dart';
import 'package:rensi_iptv/qa/qa_mode.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Letras que el motor dejó en blanco: las detecta y las hace dibujar otra vez.
///
/// Mira una vez por superficie de dibujo, tras la primera carga y al volver a la app:
/// la propia prueba deja guardadas las letras más usadas, y las sanas ya no se
/// estropean. Espera a que no haya vídeo ni teclas, porque recrear parpadea.
class GlyphGuard {
  GlyphGuard({
    required this.busy,
    Future<List<String>> Function()? probe,
    Future<bool> Function()? heal,
  })  : _probe = probe ?? _measure,
        _heal = heal ?? refreshDrawingSurface;

  /// SIN DECIDIR: apagado hasta comparar motores en la TV. La otra salida es
  /// `SKIA_ON_MEDIATEK` en DrawEngine.kt; al elegir una, se borra la otra.
  static const bool enabled = false;

  static const Duration settle = Duration(seconds: 8),
      quiet = Duration(seconds: 3),
      retry = Duration(seconds: 5);
  static const int maxHeals = 2;

  /// Hay vídeo en pantalla, o puede haberlo.
  final bool Function() busy;
  final Future<List<String>> Function() _probe;
  final Future<bool> Function() _heal;

  Timer? _timer;
  Timer? _sinceKey;
  int _heals = 0;
  bool _running = false, _closed = false;

  /// En la app QA manda la preferencia `qa_letras`.
  static Future<bool> wanted() async {
    if (!ResponsiveHelper.isTelevisionDevice) return false;
    if (!kRensiQa) return enabled;
    final prefs = await SharedPreferences.getInstance();
    return prefs.get('qa_letras') as bool? ?? enabled;
  }

  void start() {
    HardwareKeyboard.instance.addHandler(_onKey);
    schedule();
  }

  /// La superficie es nueva: hay que volver a mirar.
  void schedule() => _again(settle);

  void _again(Duration wait) {
    if (_closed) return;
    _timer?.cancel();
    _timer = Timer(wait, _check);
  }

  bool _onKey(KeyEvent event) {
    _sinceKey?.cancel();
    _sinceKey = Timer(quiet, () {});
    return false;
  }

  bool get _wait => busy() || (_sinceKey?.isActive ?? false);

  Future<void> _check() async {
    if (_closed || _running) return;
    if (_wait) return _again(retry);
    _running = true;
    try {
      final clock = Stopwatch()..start();
      final broken = await _probe();
      if (broken.isEmpty) {
        debugPrint('RENSI_LETRAS rotas=0 ms=${clock.elapsedMilliseconds}');
        return;
      }
      if (_heals >= maxHeals) {
        debugPrint('RENSI_LETRAS rotas=${broken.length} sin curar');
        return;
      }
      if (_closed) return;
      if (_wait) return _again(retry);
      _heals++;
      final done = await _heal();
      final left = (await _probe()).length;
      debugPrint(
          'RENSI_LETRAS rotas=${broken.length} recreada=$done quedan=$left');
    } catch (e) {
      debugPrint('RENSI_LETRAS sin comprobar: ${e.runtimeType}');
    } finally {
      _running = false;
    }
  }

  void dispose() {
    _closed = true;
    _timer?.cancel();
    _sinceKey?.cancel();
    HardwareKeyboard.instance.removeHandler(_onKey);
  }

  static Future<List<String>> _measure() {
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    return GlyphSheet(
      scale: view.devicePixelRatio,
      textScaler: MediaQueryData.fromView(view).textScaler,
    ).broken();
  }
}
