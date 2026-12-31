import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/diagnostics/drawing_surface.dart';
import 'package:rensi_iptv/diagnostics/glyph_probe.dart';
import 'package:rensi_iptv/qa/qa_mode.dart';
import 'package:rensi_iptv/services/downloads/download_playback.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/video_decoder_service.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Letras que el motor dejó en blanco: las detecta y las hace dibujar otra vez.
///
/// En Flutter 3.35 (y en `master` a finales de 2026) Impeller sube las letras nuevas sin
/// esperar a que la GPU acabe con las del cuadro anterior (`blit_pass_vk.cc`, barrera
/// con origen `TopOfPipe`; el mismo patrón que flutter/flutter#195695). Encaja con lo
/// visto, que falte entera la tanda de un cuadro y sin ningún error, pero no está
/// confirmado.
///
/// Por eso mira dos veces por superficie de dibujo (al abrir y al volver a la app). La
/// primera, enseguida, pide de una vez las letras más usadas: menos cuadros seguidos
/// subiendo letras. La segunda comprueba con todo ya quieto. Recrear parpadea:
/// nunca con vídeo, ni la segunda vez mientras se usa el mando, y una vez por arranque.
/// Fuera de esas dos miradas no hace nada en ningún cuadro.
class GlyphGuard with WidgetsBindingObserver {
  GlyphGuard({
    required this.busy,
    Future<List<String>> Function()? probe,
    Future<bool> Function()? heal,
    @visibleForTesting this.onProbe,
  })  : _probe = probe ?? _measure,
        _heal = heal ?? refreshDrawingSurface;

  static const Duration first = Duration(milliseconds: 700),
      settle = Duration(seconds: 4),
      quiet = Duration(seconds: 3),
      retry = Duration(seconds: 5);
  static const int maxHeals = 1;

  /// Hay vídeo en pantalla, o puede haberlo.
  final bool Function() busy;
  final Future<List<String>> Function() _probe;
  final Future<bool> Function() _heal;
  final VoidCallback? onProbe;

  Timer? _timer;
  Timer? _sinceKey;
  int _heals = 0;
  bool _running = false, _closed = false;

  /// Solo en las TV MediaTek, donde se ha visto: cada mirada cuesta unas décimas.
  /// En la app QA manda la preferencia `qa_letras`.
  static Future<bool> wanted() async {
    if (!ResponsiveHelper.isTelevisionDevice) return false;
    if (kRensiQa) {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.get('qa_letras') case final bool forced) return forced;
    }
    return isMediaTekTv(await VideoDecoderService.deviceFacts());
  }

  /// Al arrancar la app, antes del primer cuadro.
  static Future<void> install() async {
    if (!await wanted()) return;
    if (kRensiQa) {
      final prefs = await SharedPreferences.getInstance();
      GlyphSheet.sabotaged = prefs.get('qa_letras_rotas') == true;
    }
    (_installed = GlyphGuard(busy: _video)).start();
  }

  static GlyphGuard? _installed;

  /// El reproductor (también en pausa o en ventana) o la vista previa de la guía.
  static bool _video() =>
      PlayerState.isPlayerActive || sideConnections.isNotEmpty;

  /// QA: rompe la hoja de control y vuelve a mirar, como al volver a la app. Falso si
  /// el remedio no está puesto.
  static bool breakForQa() {
    final guard = _installed;
    if (!kRensiQa || guard == null) return false;
    GlyphSheet.sabotaged = true;
    guard._surfaceIsNew();
    return true;
  }

  void start() {
    HardwareKeyboard.instance.addHandler(_onKey);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _surfaceIsNew());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _surfaceIsNew();
  }

  bool _early = false;

  void _surfaceIsNew() {
    _early = true;
    _again(first);
  }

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

  bool get _wait => busy() || (!_early && (_sinceKey?.isActive ?? false));

  Future<void> _check() async {
    if (_closed || _running) return;
    if (_wait) return _again(retry);
    _running = true;
    onProbe?.call();
    try {
      final clock = Stopwatch()..start();
      final broken = await _probe();
      if (broken.isEmpty) {
        debugPrint('RENSI_LETRAS sanas ms=${clock.elapsedMilliseconds}');
        return;
      }
      debugPrint('RENSI_LETRAS detectado n=${broken.length} '
          'letras=${broken.take(12).join(',')} ms=${clock.elapsedMilliseconds}');
      if (_heals >= maxHeals) {
        debugPrint('RENSI_LETRAS sin-curar motivo=ya-recreada');
        return;
      }
      if (_closed) return;
      if (_wait) return _again(retry);
      _heals++;
      clock.reset();
      final done = await _heal();
      final took = clock.elapsedMilliseconds;
      final left = (await _probe()).length;
      debugPrint(done && left == 0
          ? 'RENSI_LETRAS curado ms=$took'
          : 'RENSI_LETRAS sin-curar recreada=$done quedan=$left');
    } catch (e) {
      debugPrint('RENSI_LETRAS sin comprobar: ${e.runtimeType}');
    } finally {
      _running = false;
      if (_early) {
        _early = false;
        _again(settle);
      }
    }
  }

  void dispose() {
    _closed = true;
    _timer?.cancel();
    _sinceKey?.cancel();
    HardwareKeyboard.instance.removeHandler(_onKey);
    WidgetsBinding.instance.removeObserver(this);
  }

  static Future<List<String>> _measure() {
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    return GlyphSheet(
      scale: view.devicePixelRatio,
      textScaler: MediaQueryData.fromView(view).textScaler,
    ).broken();
  }
}
