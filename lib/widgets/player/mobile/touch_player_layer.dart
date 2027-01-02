import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState;
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/movil_icons.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/repositories/prefs/movil_prefs.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/pip_service.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/player/controls/pause_clock.dart';
import 'package:rensi_iptv/widgets/player-buttons/back_button_widget.dart';
import 'package:rensi_iptv/widgets/player-buttons/sleep_timer_widget.dart';
import 'package:rensi_iptv/widgets/player-buttons/video_channel_selector_widget.dart';
import 'package:rensi_iptv/widgets/player-buttons/video_favorite_widget.dart';
import 'package:rensi_iptv/widgets/player-buttons/video_info_widget.dart';
import 'package:rensi_iptv/widgets/player-buttons/video_next_episode_widget.dart';
import 'package:rensi_iptv/widgets/player-buttons/video_settings_widget.dart';
import 'package:rensi_iptv/widgets/player-buttons/video_title_widget.dart';

import 'touch_chrome.dart';
import 'touch_device.dart';
import 'touch_gestures.dart';

/// Controles del reproductor para teléfono y tableta: gestos, barras, bloqueo,
/// giro e imagen en imagen. En TV no se monta (ver `video_widget.dart`).
class TouchPlayerLayer extends StatefulWidget {
  /// Cuántas veces se ha escrito la frase de hora de fin (pruebas: no se
  /// escribe en cada tic de posición).
  @visibleForTesting
  static int endsFormats = 0;

  const TouchPlayerLayer({
    super.key,
    required this.player,
    required this.settings,
    this.onChromeChanged,
  });

  final Player player;
  final TouchGestureSettings settings;

  /// Las barras aparecen o se van: el subtítulo sube para no quedar debajo.
  final ValueChanged<bool>? onChromeChanged;

  static const Duration idle = Duration(seconds: 4);
  static const double holdRate = 2;

  @override
  State<TouchPlayerLayer> createState() => TouchPlayerLayerState();
}

/// Lo que se enseña en medio mientras dura un gesto.
@immutable
class _Hud {
  const _Hud({
    required this.icon,
    required this.text,
    this.detail,
    this.level,
    this.align = Alignment.topCenter,
  });
  final IconData icon;
  final String text;
  final String? detail;

  /// De 0 a 1, para brillo, volumen y posición.
  final double? level;
  final Alignment align;
}

@visibleForTesting
class TouchPlayerLayerState extends State<TouchPlayerLayer>
    with WidgetsBindingObserver
    implements TouchGestureTarget {
  final TouchDevice _device = TouchDevice.instance;
  final List<StreamSubscription<dynamic>> _subs = [];
  final ValueNotifier<_Hud?> _hud = ValueNotifier(null);

  bool _chrome = false;
  bool _locked = false;
  bool _unlockShown = false;
  bool _hint = false;
  bool _pip = false;
  bool _autoPip = false;
  bool _dimmed = false;
  bool _couldSeek = false;
  bool _front = true;
  final GlobalKey _bottomKey = GlobalKey();
  Timer? _hide, _hudHide;
  double? _rateBefore;
  double? _slider;
  double _sentLevel = -1;

  /// Destino pedido y aún sin alcanzar: sin él la barra volvería un instante al
  /// punto de partida.
  Duration? _pending;
  Timer? _pendingTimeout;

  Player get _p => widget.player;
  bool get _live =>
      PlayerState.currentContent?.contentType == ContentType.liveStream;
  bool get _seekable => duration > Duration.zero;

  @visibleForTesting
  bool get isLocked => _locked;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    TouchOrientation.attach();
    PipService.instance.isInPip.addListener(_onPip);
    _subs.addAll([
      _p.stream.playing.listen(_onPlaying),
      _p.stream.buffering.listen((_) => _rebuild()),
      _p.stream.duration.listen((_) {
        // En directo la duración crece sin parar: solo importa si se puede saltar.
        if (_seekable != _couldSeek) _onSeekable();
      }),
      _p.stream.position.listen((at) {
        final to = _pending;
        if (to != null && (at - to).abs() < const Duration(seconds: 2)) {
          _clearPending();
        }
      }),
      _p.stream.width.listen((_) => unawaited(_syncPip())),
      _device.pipActions.listen(_onPipAction),
      EventBus().on<ContentItem>('player_content_item').listen((_) {
        _clearPending();
        _onSeekable();
      }),
    ]);
    _couldSeek = _seekable;
    unawaited(_preparePip());
  }

  /// La hora de fin bajo la línea de tiempo; en pausa, «si sigues ahora…».
  /// Null con los detalles apagados. El 2× de mantener pulsado no cuenta: es
  /// pasajero.
  ///
  /// La posición llega varias veces por segundo y, reproduciendo, la hora de
  /// fin no cambia: la frase solo se vuelve a escribir cuando cambia el minuto
  /// en que acaba, el día, la velocidad, el idioma o pausa/marcha.
  ///
  /// La compuerta es la de la fachada (devuelve null con los detalles
  /// apagados); aquí no se pregunta otra vez.
  String? _endsAt(Alma alma, Duration left) {
    if (left <= Duration.zero) return null;
    final before = _rateBefore ?? _p.state.rate;
    final rate = before > 0 ? before : 1.0;
    final playing = _p.state.playing;
    final now = alma.now();
    final at = now.add(left * (1 / rate));
    // Se comparan los campos, no un resumen: sin colisiones posibles.
    final key = (
      minute: at.millisecondsSinceEpoch ~/ 60000,
      day: now.day,
      rate: rate,
      playing: playing,
      locale: alma.loc.localeName,
      h24: MediaQuery.alwaysUse24HourFormatOf(context),
      on: Alma.permite(AlmaPieza.hora),
    );
    if (key == _endsKey) return _endsText;
    _endsKey = key;
    TouchPlayerLayer.endsFormats++;
    return _endsText = playing
        ? alma.endsAt(left, speed: rate)
        : alma.pauseEnd(left, speed: rate);
  }

  ({int minute, int day, double rate, bool playing, String locale, bool h24, bool on})?
      _endsKey;
  String? _endsText;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    PipService.instance.isInPip.removeListener(_onPip);
    for (final s in _subs) {
      s.cancel();
    }
    _hide?.cancel();
    _hudHide?.cancel();
    _pendingTimeout?.cancel();
    _hud.dispose();
    // Desmontada con el dedo puesto (un error, un reintento): el motor sigue.
    if (_rateBefore case final before?) _p.setRate(before).ignore();
    TouchChrome.reset();
    if (_dimmed) unawaited(_device.resetBrightness());
    TouchOrientation.detach();
    super.dispose();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  /// ATRÁS lo atiende la ruta; aquí solo importa si la app se va: soltar el 2×,
  /// porque el dedo ya no está.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final front = state == AppLifecycleState.resumed;
    if (!front) holdSpeed(false);
    // Con la app detrás no hay tic de pausa; al volver, la hora se recalcula.
    if (front != _front && mounted) setState(() => _front = front);
  }

  // --- Reproducción ------------------------------------------------------------

  void _onPlaying(bool playing) {
    unawaited(_syncPip());
    // En pausa las barras se quedan; al seguir, se van solas.
    if (_chrome) _armHide();
    _rebuild();
  }

  void _onSeekable() {
    _couldSeek = _seekable;
    unawaited(_syncPip());
    _rebuild();
  }

  @override
  Duration get position => _pending ?? _p.state.position;

  @override
  Duration get duration => _live ? Duration.zero : _p.state.duration;

  @override
  void playOrPause() {
    final resumes = !_p.state.playing;
    unawaited(_p.playOrPause());
    if (!_chrome) {
      _showHud(
        _Hud(
          icon: resumes ? RensiIcons.play : RensiIcons.pause,
          text: resumes ? context.loc.play : context.loc.pause,
        ),
      );
    }
  }

  @override
  void seekTo(Duration target) {
    _pending = target;
    _pendingTimeout?.cancel();
    _pendingTimeout = Timer(const Duration(seconds: 2), () {
      _clearPending();
      _rebuild();
    });
    unawaited(_p.seek(target));
    _rebuild();
  }

  void _clearPending() {
    _pendingTimeout?.cancel();
    _pending = null;
  }

  void _skip(int side) =>
      seekTo(_clamp(position + widget.settings.step * side));

  Duration _clamp(Duration d) {
    final last = duration - const Duration(seconds: 1);
    if (d > last) d = last;
    return d < Duration.zero ? Duration.zero : d;
  }

  // --- Barras ------------------------------------------------------------------

  @override
  void toggleChrome() {
    if (_locked) return _showUnlock();
    _setChrome(!_chrome);
  }

  void _setChrome(bool on) {
    if (_chrome == on) return on ? _armHide() : null;
    setState(() => _chrome = on);
    widget.onChromeChanged?.call(on);
    if (on) {
      _armHide();
      unawaited(_countHint());
    } else {
      _hide?.cancel();
      _hint = false;
    }
  }

  /// Los gestos no se ven: se cuentan las tres primeras veces.
  Future<void> _countHint() async {
    final seen = await touchHintSeen.read();
    if (seen >= 3 || !mounted || !_chrome) return;
    setState(() => _hint = true);
    await touchHintSeen.write(seen + 1);
  }

  void _armHide() {
    _hide?.cancel();
    _hide = Timer(TouchPlayerLayer.idle, () {
      if (!mounted) return;
      // En pausa, arrastrando la barra o con lector de pantalla, no se van.
      if (!_p.state.playing ||
          _slider != null ||
          MediaQuery.accessibleNavigationOf(context)) {
        return _armHide();
      }
      _setChrome(false);
    });
  }

  // --- Indicadores de los gestos ---------------------------------------------

  void _showHud(
    _Hud? hud, {
    Duration? hold = const Duration(milliseconds: 700),
  }) {
    _hudHide?.cancel();
    _hud.value = hud;
    if (hud == null || hold == null) return;
    _hudHide = Timer(hold, () => _hud.value = null);
  }

  @override
  void previewSeek(Duration? target, Duration from, {required bool taps}) {
    if (target == null) {
      return _showHud(_hud.value, hold: const Duration(milliseconds: 350));
    }
    final delta = target - from;
    final forward = !delta.isNegative;
    final total = duration.inMilliseconds;
    _showHud(
      _Hud(
        icon: forward ? TouchIcons.fast : TouchIcons.rewind,
        text: formatTouchTime(target),
        detail:
            '${forward ? '+' : '−'}${taps ? '${delta.inSeconds.abs()} s' : formatTouchTime(delta.abs())}',
        level: total == 0 ? null : target.inMilliseconds / total,
        align: taps ? Alignment(forward ? 0.8 : -0.8, 0) : Alignment.topCenter,
      ),
      hold: null,
    );
  }

  @override
  Future<double?> readLevel(TouchLevel level) {
    _sentLevel = -1;
    return level == TouchLevel.brightness
        ? _device.brightness()
        : _device.volume();
  }

  @override
  void setLevel(TouchLevel level, double value) {
    final bright = level == TouchLevel.brightness;
    final percent = (value * 100).round();
    _showHud(
      _Hud(
        icon: bright
            ? (percent < 35 ? TouchIcons.brightnessLow : RensiIcons.brightness)
            : (percent == 0 ? RensiIcons.mute : RensiIcons.volume),
        text: '$percent %',
        level: value,
      ),
      hold: null,
    );
    // El dedo informa decenas de veces por segundo; el sistema tiene 15 pasos.
    if ((value - _sentLevel).abs() < 0.01 && value > 0 && value < 1) return;
    if (value == _sentLevel) return;
    _sentLevel = value;
    if (bright) {
      _dimmed = true;
      unawaited(_device.setBrightness(value));
    } else {
      unawaited(_device.setVolume(value));
    }
  }

  @override
  void levelDone() => _showHud(_hud.value);

  @override
  void setZoom(bool fill) {
    final fit = fill ? BoxFit.cover : BoxFit.contain;
    if (PlayerState.videoFit.value != fit) _setFit(fit);
  }

  void _setFit(BoxFit fit) {
    PlayerState.videoFit.value = fit;
    unawaited(UserPreferences.setVideoFit(PlayerState.videoFitToString(fit)));
    _showHud(_Hud(icon: RensiIcons.aspect, text: _fitName(fit)));
    _rebuild();
  }

  void _cycleFit() => _setFit(switch (PlayerState.videoFit.value) {
    BoxFit.contain => BoxFit.cover,
    BoxFit.cover => BoxFit.fill,
    _ => BoxFit.contain,
  });

  String _fitName(BoxFit fit) => switch (fit) {
    BoxFit.cover => context.loc.fit_cover,
    BoxFit.fill => context.loc.fit_fill,
    _ => context.loc.fit_contain,
  };

  @override
  void holdSpeed(bool on) {
    if (on) {
      // Un directo no puede adelantarse a la emisión.
      if (_live || _rateBefore != null || !_p.state.playing) return;
      _rateBefore = _p.state.rate;
      unawaited(_p.setRate(TouchPlayerLayer.holdRate));
      _showHud(const _Hud(icon: TouchIcons.fast, text: '2×'), hold: null);
      return;
    }
    final before = _rateBefore;
    if (before == null) return;
    _rateBefore = null;
    unawaited(_p.setRate(before));
    _showHud(null);
  }

  // --- Bloqueo y giro ----------------------------------------------------------

  void _lock() {
    _setChrome(false);
    setState(() => _locked = true);
    TouchChrome.locked.value = true;
    _showUnlock();
  }

  void _unlock() {
    _hide?.cancel();
    setState(() => _locked = _unlockShown = false);
    TouchChrome.locked.value = false;
    _setChrome(true);
  }

  void _showUnlock() {
    setState(() => _unlockShown = true);
    _hide?.cancel();
    _hide = Timer(TouchPlayerLayer.idle, () {
      if (mounted && !MediaQuery.accessibleNavigationOf(context)) {
        setState(() => _unlockShown = false);
      }
    });
  }

  void _onBackWhileLocked(bool didPop) {
    if (didPop || !_locked) return;
    // El reproductor acaba de decir «pulsa atrás de nuevo»: aquí no es verdad.
    ScaffoldMessenger.maybeOf(context)?.removeCurrentSnackBar();
    _showUnlock();
  }

  void _rotate() {
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    unawaited(TouchOrientation.force(landscape: !landscape));
    _armHide();
  }

  // --- Imagen en imagen --------------------------------------------------------

  Future<void> _preparePip() async {
    final available = await PipService.instance.isAvailable();
    if (!available || !mounted) return;
    final wanted = await UserPreferences.getAutoPipOnHome();
    final touch = await _device.hasTouchscreen();
    if (!mounted) return;
    // En una caja de TV que no se declara como tal, INICIO no deja nada flotando.
    _autoPip = wanted && (touch ?? !ResponsiveHelper.isDesktopOrTV(context));
    setState(() => _pip = true);
    await _syncPip();
  }

  /// Al salir de la app, solo se queda flotando lo que está sonando.
  Future<void> _syncPip() async {
    if (!_pip || !mounted) return;
    final playing = _p.state.playing;
    final loc = context.loc;
    final seconds = widget.settings.step.inSeconds;
    await PipService.instance.setAutoEnter(_autoPip && playing);
    // El reproductor solo la manda en teléfonos; las tabletas también flotan.
    final (w, h) = (_p.state.width ?? 0, _p.state.height ?? 0);
    if (w > 0 && h > 0) {
      await PipService.instance.updateAspectRatio(width: w, height: h);
    }
    if (!mounted) return;
    await _device.setPipControls(
      playing: playing,
      seekable: _seekable,
      toggle: playing ? loc.pause : loc.play,
      back: loc.mov_player_rewind(seconds),
      forward: loc.mov_player_forward(seconds),
    );
  }

  void _onPip() {
    if (!mounted) return;
    if (PipService.instance.isInPip.value) {
      holdSpeed(false);
      _showHud(null);
      _setChrome(false);
    }
    setState(() {});
  }

  void _onPipAction(String action) {
    switch (action) {
      case 'toggle':
        unawaited(_p.playOrPause());
      case 'back' when _seekable:
        _skip(-1);
      case 'forward' when _seekable:
        _skip(1);
    }
  }

  void _enterPip() {
    _setChrome(false);
    unawaited(
      PipService.instance.enterPip(
        width: math.max(1, _p.state.width ?? 16),
        height: math.max(1, _p.state.height ?? 9),
      ),
    );
  }

  /// Lo que se pinta encima (el aviso de siguiente episodio) sube con la barra.
  void _measureBottom() {
    if (!mounted) return;
    final bar = _bottomKey.currentContext?.findRenderObject() as RenderBox?;
    final all = context.findRenderObject() as RenderBox?;
    TouchChrome.bottom.value = bar == null || all == null || !bar.hasSize
        ? 0
        : all.size.height - bar.localToGlobal(Offset.zero, ancestor: all).dy;
  }

  // --- Dibujo --------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureBottom());
    // En la ventana flotante solo cabe el vídeo; los botones los pone Android.
    if (PipService.instance.isInPip.value) return const SizedBox.expand();
    final loc = context.loc;
    return PopScope(
      canPop: !_locked,
      onPopInvokedWithResult: (didPop, _) => _onBackWhileLocked(didPop),
      child: RensiTextScale(
        child: Material(
          type: MaterialType.transparency,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (_locked)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _showUnlock,
                  child: Semantics(label: loc.mov_player_locked),
                )
              else
                Semantics(
                  button: true,
                  label: _chrome
                      ? loc.mov_player_hide_controls
                      : loc.mov_player_show_controls,
                  onTap: toggleChrome,
                  child: TouchGestures(
                    target: this,
                    settings: widget.settings,
                    child: const SizedBox.expand(),
                  ),
                ),
              if (_p.state.buffering && !_chrome)
                const IgnorePointer(child: Center(child: _Spinner())),
              if (_chrome && !_locked) ..._bars(context),
              if (_locked && _unlockShown) _unlockButton(context),
              IgnorePointer(
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(RensiSpace.s5),
                    child: ValueListenableBuilder(
                      valueListenable: _hud,
                      builder: (_, hud, __) => hud == null
                          ? const SizedBox.shrink()
                          : Align(
                              alignment: hud.align,
                              child: _HudView(hud: hud),
                            ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _unlockButton(BuildContext context) => SafeArea(
    child: Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: const EdgeInsets.all(RensiSpace.s6),
        child: _Pill(
          icon: RensiIcons.unlock,
          label: context.loc.mov_player_unlock,
          onTap: _unlock,
        ),
      ),
    ),
  );

  List<Widget> _bars(BuildContext context) {
    final c = RensiColors.dark();
    Widget shade(Alignment from) => IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: from,
            end: Alignment.center,
            colors: [c.scrimDialog, c.scrimDialog.withValues(alpha: 0)],
          ),
        ),
      ),
    );
    return [
      shade(Alignment.topCenter),
      shade(Alignment.bottomCenter),
      SafeArea(
        minimum: const EdgeInsets.symmetric(
          horizontal: RensiSpace.s2,
          vertical: RensiSpace.s2,
        ),
        child: Column(
          children: [
            _topBar(),
            Expanded(child: Center(child: _transport(context))),
            KeyedSubtree(key: _bottomKey, child: _bottomBar(context)),
          ],
        ),
      ),
    ];
  }

  Widget _topBar() => Row(
    children: [
      const BackButtonWidget(),
      const Expanded(child: VideoTitleWidget()),
      const VideoFavoriteWidget(),
      const SleepTimerWidget(),
      VideoSettingsWidget(remaining: () => duration - position),
    ],
  );

  Widget _transport(BuildContext context) {
    final loc = context.loc;
    final playing = _p.state.playing;
    final seconds = widget.settings.step.inSeconds;
    Widget skip(int side) => _TouchButton(
      icon: side < 0 ? TouchIcons.rewind : TouchIcons.fast,
      size: 32,
      label: side < 0
          ? loc.mov_player_rewind(seconds)
          : loc.mov_player_forward(seconds),
      onTap: () {
        _skip(side);
        _armHide();
      },
    );
    // La línea de tiempo y el transporte no se invierten en árabe.
    return Directionality(
      textDirection: TextDirection.ltr,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_seekable) skip(-1),
            const SizedBox(width: RensiSpace.s5),
            _p.state.buffering
                ? const SizedBox.square(
                    dimension: 72,
                    child: Center(child: _Spinner()),
                  )
                : _TouchButton(
                    icon: playing ? RensiIcons.pause : RensiIcons.play,
                    size: 48,
                    box: 72,
                    filled: true,
                    label: playing ? loc.pause : loc.play,
                    onTap: () {
                      unawaited(_p.playOrPause());
                      _armHide();
                    },
                  ),
            const SizedBox(width: RensiSpace.s5),
            if (_seekable) skip(1),
          ],
        ),
      ),
    );
  }

  Widget _bottomBar(BuildContext context) {
    final loc = context.loc;
    final t = RensiType.of(context);
    final c = RensiColors.dark();
    final fit = PlayerState.videoFit.value;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_hint)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: RensiSpace.s2),
            child: Text(
              _live ? loc.mov_player_hint_live : loc.mov_player_hint,
              textAlign: TextAlign.center,
              style: t.caption.copyWith(color: c.text2),
            ),
          ),
        if (_live)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Padding(
              padding: const EdgeInsets.all(RensiSpace.s2),
              child: _LiveBadge(label: loc.live),
            ),
          )
        else if (_seekable)
          _TouchTimeline(
            player: _p,
            pending: () => _pending,
            endsAt: _endsAt,
            onScrub: (v) => _slider = v,
            onSeek: (to) {
              _slider = null;
              seekTo(_clamp(to));
              _armHide();
            },
          ),
        // En pausa la hora de fin se mueve sola: un tic por minuto mientras las
        // barras están a la vista. Al reanudar u ocultarlas se desmonta.
        if (!_live &&
            _seekable &&
            _front &&
            !_p.state.playing &&
            Alma.permite(AlmaPieza.hora))
          PauseClock(onMinute: _rebuild),
        // En los móviles más estrechos se desplaza en vez de recortarse.
        LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: box.maxWidth),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      _TouchButton(
                        icon: RensiIcons.lock,
                        label: loc.mov_player_lock,
                        onTap: _lock,
                      ),
                      _TouchButton(
                        icon: RensiIcons.aspect,
                        label: '${loc.screen_fit}: ${_fitName(fit)}',
                        onTap: () {
                          _cycleFit();
                          _armHide();
                        },
                      ),
                      _TouchButton(
                        icon: TouchIcons.rotate,
                        label: loc.mov_player_rotate,
                        onTap: _rotate,
                      ),
                      if (_pip)
                        _TouchButton(
                          icon: RensiIcons.pip,
                          label: loc.mov_player_pip,
                          onTap: _enterPip,
                        ),
                    ],
                  ),
                  Row(
                    children: [
                      VideoChannelSelectorWidget(
                        queue: PlayerState.queue,
                        currentIndex: PlayerState.currentIndex,
                      ),
                      const VideoInfoWidget(),
                      const VideoNextEpisodeWidget(),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// `1:02:03` o `2:03`.
String formatTouchTime(Duration d) {
  final s = d.inSeconds;
  String two(int v) => v.toString().padLeft(2, '0');
  final h = s ~/ 3600;
  final m = (s ~/ 60) % 60;
  return h > 0 ? '$h:${two(m)}:${two(s % 60)}' : '$m:${two(s % 60)}';
}

/// Posición, barra y duración. Se reconstruye sola: el resto de controles no se
/// repinta con cada segundo.
class _TouchTimeline extends StatefulWidget {
  const _TouchTimeline({
    required this.player,
    required this.pending,
    required this.endsAt,
    required this.onScrub,
    required this.onSeek,
  });

  final Player player;
  final Duration? Function() pending;

  /// Frase de hora de fin para lo que queda, o null si no toca decirla.
  final String? Function(Alma alma, Duration left) endsAt;
  final ValueChanged<double?> onScrub;
  final ValueChanged<Duration> onSeek;

  @override
  State<_TouchTimeline> createState() => _TouchTimelineState();
}

class _TouchTimelineState extends State<_TouchTimeline> {
  double? _drag;
  bool _cancelled = false;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.dark();
    final accent = RensiColors.of(context).accent;
    final style = RensiType.of(context).label.copyWith(
      color: c.text,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final alma = Alma.of(context);
    final direction = Directionality.of(context);
    return StreamBuilder<Duration>(
      stream: widget.player.stream.position,
      builder: (context, _) {
        final s = widget.player.state;
        final total = math.max(1, s.duration.inMilliseconds).toDouble();
        final at =
            _drag ?? (widget.pending() ?? s.position).inMilliseconds.toDouble();
        final value = at.clamp(0.0, total);
        String time(double ms) =>
            formatTouchTime(Duration(milliseconds: ms.round()));
        final ends = s.duration > Duration.zero
            ? widget.endsAt(
                alma, Duration(milliseconds: (total - value).round()))
            : null;
        final bar = Directionality(
          textDirection: TextDirection.ltr,
          child: Row(
            children: [
              const SizedBox(width: RensiSpace.s2),
              Text(time(value), style: style),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    activeTrackColor: accent,
                    thumbColor: accent,
                    secondaryActiveTrackColor: c.text.withValues(alpha: 0.45),
                    inactiveTrackColor: c.text.withValues(alpha: 0.24),
                    trackHeight: 4,
                  ),
                  child: Listener(
                    onPointerDown: (_) => _cancelled = false,
                    onPointerCancel: (_) => _cancelled = true,
                    child: Slider(
                      max: total,
                      value: value,
                      secondaryTrackValue: s.buffer.inMilliseconds
                          .toDouble()
                          .clamp(0.0, total),
                      semanticFormatterCallback: time,
                      onChanged: (v) {
                        setState(() => _drag = v);
                        widget.onScrub(v);
                      },
                      onChangeEnd: (v) {
                        setState(() => _drag = null);
                        if (_cancelled) return widget.onScrub(null);
                        widget.onSeek(Duration(milliseconds: v.round()));
                      },
                    ),
                  ),
                ),
              ),
              Text(time(total), style: style),
              const SizedBox(width: RensiSpace.s2),
            ],
          ),
        );
        if (ends == null) return bar;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            bar,
            // La frase sí sigue la dirección del idioma.
            Directionality(
              textDirection: direction,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: RensiSpace.s2),
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: AlmaVisible(
                    child: Text(
                      ends,
                      key: const ValueKey('touch_ends_at'),
                      maxLines: 2,
                      textAlign: TextAlign.end,
                      overflow: TextOverflow.ellipsis,
                      style: RensiType.of(context)
                          .caption
                          .copyWith(color: c.text2),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _TouchButton extends StatelessWidget {
  const _TouchButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.size = 24,
    this.box = 48,
    this.filled = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final double size, box;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.dark();
    return IconButton(
      icon: Icon(icon, size: size),
      tooltip: label,
      color: c.text,
      onPressed: onTap,
      style: filled
          ? IconButton.styleFrom(backgroundColor: c.controlOverVideo)
          : null,
      constraints: BoxConstraints.tightFor(width: box, height: box),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.dark();
    return FilledButton.icon(
      onPressed: onTap,
      style: FilledButton.styleFrom(
        backgroundColor: c.overVideo,
        foregroundColor: c.text,
        minimumSize: const Size(48, 48),
      ),
      icon: Icon(icon),
      label: Text(label),
    );
  }
}

class _Spinner extends StatelessWidget {
  const _Spinner();
  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 40,
    child: CircularProgressIndicator(
      strokeWidth: 3,
      color: RensiColors.of(context).accent,
    ),
  );
}

class _LiveBadge extends StatelessWidget {
  const _LiveBadge({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.dark();
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.liveInk,
        borderRadius: RensiRadius.badgeAll,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: RensiSpace.s2,
          vertical: RensiSpace.s1,
        ),
        child: Text(
          label,
          style: RensiType.of(context).label.copyWith(color: c.text),
        ),
      ),
    );
  }
}

class _HudView extends StatelessWidget {
  const _HudView({required this.hud});
  final _Hud hud;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.dark();
    final t = RensiType.of(context);
    final level = hud.level;
    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: c.overVideo,
          borderRadius: RensiRadius.containerAll,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: RensiSpace.s4,
            vertical: RensiSpace.s3,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(hud.icon, color: c.text, size: 24),
                  const SizedBox(width: RensiSpace.s2),
                  Text(
                    hud.text,
                    style: t.heading.copyWith(
                      color: c.text,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (hud.detail case final d?) ...[
                    const SizedBox(width: RensiSpace.s2),
                    Text(d, style: t.label.copyWith(color: c.text2)),
                  ],
                ],
              ),
              if (level != null) ...[
                const SizedBox(height: RensiSpace.s2),
                SizedBox(
                  width: 140,
                  child: LinearProgressIndicator(
                    value: level.clamp(0.0, 1.0),
                    minHeight: 4,
                    borderRadius: RensiRadius.badgeAll,
                    backgroundColor: c.text.withValues(alpha: 0.24),
                    color: RensiColors.of(context).accent,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
