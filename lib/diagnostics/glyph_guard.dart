import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/design/rensi_display.dart';
import 'package:rensi_iptv/design/rensi_typography.dart';
import 'package:rensi_iptv/diagnostics/drawing_surface.dart';
import 'package:rensi_iptv/diagnostics/glyph_probe.dart';
import 'package:rensi_iptv/qa/qa_mode.dart';
import 'package:rensi_iptv/services/downloads/download_playback.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/video_decoder_service.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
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
/// Mira cuando hay letras nuevas o una superficie nueva, nunca en cada cuadro:
///  - al abrir y al volver a la app, enseguida y otra vez con todo ya quieto;
///  - con todo quieto, al terminar de cargar una lista, al volver a Inicio (como mucho
///    una vez por minuto) y al cambiar el idioma o el tamaño del texto.
/// Nunca con vídeo. Recrear parpadea: dos veces por arranque como mucho.
class GlyphGuard with WidgetsBindingObserver {
  GlyphGuard({
    required this.busy,
    Future<GlyphLook?> Function(bool Function() stop)? probe,
    Future<bool> Function()? heal,
    Future<void> Function()? calm,
    this.onlyWarn = false,
    @visibleForTesting this.onProbe,
  })  : _probe = probe ?? _measure,
        _heal = heal ?? refreshDrawingSurface,
        _calm = calm ?? stillScreen;

  static const Duration first = Duration(milliseconds: 700),
      settle = Duration(seconds: 4),
      quiet = Duration(seconds: 3),
      retry = Duration(seconds: 5),
      homeEvery = Duration(minutes: 1),
      healEvery = Duration(minutes: 10);
  static const int maxHeals = 2;

  /// Hay vídeo en pantalla, o puede haberlo.
  final bool Function() busy;

  /// Detecta y avisa, sin recrear (QA: para fotografiar el fallo).
  final bool onlyWarn;
  final Future<GlyphLook?> Function(bool Function() stop) _probe;
  final Future<bool> Function() _heal;
  final Future<void> Function() _calm;
  final VoidCallback? onProbe;

  Timer? _timer, _sinceKey, _sinceHome, _sinceHeal;
  int _heals = 0;
  bool _running = false, _closed = false;

  /// Superficie recién creada: queda la mirada de enseguida.
  bool _early = false;

  /// Pidieron mirar mientras ya se estaba mirando.
  bool _pending = false;

  static GlyphGuard? _installed;

  /// Solo en las TV MediaTek, donde se ha visto.
  @visibleForTesting
  static bool affects(DeviceVideoFacts? facts, {required bool television}) =>
      television && facts != null && isMediaTekTv(facts);

  /// Al arrancar la app, antes del primer cuadro. En QA manda la preferencia
  /// `qa_letras`: `true`, `false` o `aviso`.
  static Future<void> install() async {
    final television = ResponsiveHelper.isTelevisionDevice;
    String? forced;
    if (kRensiQa) {
      final prefs = await SharedPreferences.getInstance();
      forced = prefs.get('qa_letras')?.toString();
      GlyphSheet.sabotaged = prefs.get('qa_letras_rotas') == true;
    }
    final on = switch (forced) {
      'true' || 'aviso' => true,
      'false' => false,
      _ => television &&
          affects(await VideoDecoderService.deviceFacts(),
              television: television),
    };
    if (!on) return;
    (_installed = GlyphGuard(busy: _video, onlyWarn: forced == 'aviso')).start();
  }

  /// El reproductor (también en pausa, en ventana o cambiando de título) o la vista
  /// previa de la guía.
  static bool _video() =>
      PlayerState.isPlayerActive ||
      PlayerState.replacing ||
      sideConnections.isNotEmpty;

  /// Para `navigatorObservers`: ve cuándo se estrena o se recupera la portada.
  static final NavigatorObserver observer = _Homecoming();

  /// Hay letras nuevas en pantalla (otro idioma): conviene mirar cuando pare.
  static void newLetters() => _installed?.lookSoon();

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
    RensiDisplay.instance.addListener(lookSoon);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _surfaceIsNew());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _surfaceIsNew();
  }

  @override
  void didChangeTextScaleFactor() => lookSoon();

  void _surfaceIsNew() {
    _early = true;
    _again(first);
  }

  /// Mira cuando todo esté quieto.
  void lookSoon() {
    if (_running) _pending = true;
    // Con la de enseguida pendiente ya hay otra detrás.
    if (_running || _early) return;
    _again(settle);
  }

  /// De vuelta en la portada.
  void backHome() {
    if (_closed || (_sinceHome?.isActive ?? false)) return;
    _sinceHome = Timer(homeEvery, () {});
    lookSoon();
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
    var unfinished = false;
    try {
      await _calm();
      final seen = await _probe(() => _closed || busy());
      if (_closed) return;
      if (seen == null) {
        unfinished = true;
      } else if (seen.broken.isEmpty) {
        debugPrint('RENSI_LETRAS sanas ${seen.cost}');
      } else {
        debugPrint('RENSI_LETRAS detectado n=${seen.broken.length} '
            'letras=${seen.broken.take(12).join(',')} ${seen.cost}');
        unfinished = !await _cure();
      }
    } catch (e) {
      debugPrint('RENSI_LETRAS sin comprobar: ${e.runtimeType}');
    } finally {
      _running = false;
      if (unfinished) {
        _again(retry);
      } else if (_early || _pending) {
        _early = _pending = false;
        _again(settle);
      }
    }
  }

  /// Falso si no era el momento y hay que volver a intentarlo.
  Future<bool> _cure() async {
    if (onlyWarn || _heals >= maxHeals || (_sinceHeal?.isActive ?? false)) {
      debugPrint('RENSI_LETRAS sin-curar '
          'motivo=${onlyWarn ? 'solo-aviso' : 'ya-recreada'}');
      return true;
    }
    // El primer parpadeo, al abrir, no espera a que se suelte el mando; otro más sí.
    if (_wait || (_heals > 0 && (_sinceKey?.isActive ?? false))) return false;
    _heals++;
    _sinceHeal = Timer(healEvery, () {});
    final clock = Stopwatch()..start();
    final done = await _heal();
    final took = clock.elapsedMilliseconds;
    await _calm();
    final left = await _probe(() => _closed || busy());
    debugPrint(switch (left?.broken.length) {
      null => 'RENSI_LETRAS recreada=$done sin comprobar: hay vídeo',
      0 when done => 'RENSI_LETRAS curado ms=$took',
      final n => 'RENSI_LETRAS sin-curar recreada=$done quedan=$n',
    });
    if ((left?.broken.length ?? 0) == 0 || _heals >= maxHeals) return true;
    // La superficie nueva también puede perder letras: queda un intento, y vale más
    // otro parpadeo que diez minutos sin ellas.
    _sinceHeal?.cancel();
    return false;
  }

  /// Vuelve cuando la pantalla lleva un momento sin pintar, o al cabo de [stillLimit].
  /// Mirar sube letras, y si la GPU sigue con el cuadro anterior las puede perder ella
  /// misma: lo que faltaba tras recrear en la TV era justo el primer trozo.
  @visibleForTesting
  static Future<void> stillScreen() async {
    const step = Duration(milliseconds: 50);
    var still = 0;
    for (var waited = Duration.zero; still < 3 && waited < stillLimit; waited += step) {
      await Future<void>.delayed(step);
      still = SchedulerBinding.instance.hasScheduledFrame ? 0 : still + 1;
    }
  }

  static const Duration stillLimit = Duration(milliseconds: 1500);

  void dispose() {
    _closed = true;
    for (final t in [_timer, _sinceKey, _sinceHome, _sinceHeal]) {
      t?.cancel();
    }
    HardwareKeyboard.instance.removeHandler(_onKey);
    RensiDisplay.instance.removeListener(lookSoon);
    WidgetsBinding.instance.removeObserver(this);
  }

  /// La hoja con las letras que pinta la app ahora mismo.
  static GlyphSheet sheet() {
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    final context = appNavigatorKey.currentContext;
    return GlyphSheet(
      scale: view.devicePixelRatio,
      textScaler: TextScaler.linear(
          rensiTvUserTextFactor(MediaQueryData.fromView(view).textScaler)),
      languageCode: context == null
          ? null
          : Localizations.maybeLocaleOf(context)?.languageCode,
    );
  }

  static Future<GlyphLook?> _measure(bool Function() stop) =>
      sheet().look(stop: stop);
}

/// Una lista recién cargada estrena portada; una ficha cerrada la recupera.
class _Homecoming extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    // Al cargar una lista se vacía la pila después de poner la portada.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (route.isActive && route.isFirst) GlyphGuard.newLetters();
    });
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute is PageRoute && previousRoute.isFirst) {
      GlyphGuard._installed?.backHome();
    }
  }
}
