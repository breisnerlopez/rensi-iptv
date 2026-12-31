// Máquina de estados de los controles de TV: qué capa está abierta, qué
// elemento tiene el foco, qué hace cada tecla y cuándo caduca cada cosa.
//
// El foco es LÓGICO: un identificador (`focusId`) que la vista pinta. El foco
// de Flutter se queda siempre en el nodo del reproductor, que entrega aquí
// todas las teclas. Con eso ninguna capa oculta puede quedarse una tecla, ni el
// foco puede perderse al abrir o cerrar capas, y todo el comportamiento se
// prueba sin pintar nada.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show KeyEventResult;
import 'package:rensi_iptv/l10n/app_localizations.dart';

import 'player_controls_delegate.dart';
import 'player_key_map.dart';
import 'seek_accumulator.dart';
import 'track_labels.dart';
import 'tv_panels.dart';

enum TvPlayerLayer {
  /// Vídeo limpio.
  none,

  /// Título, línea de tiempo y botones (películas y series).
  transport,

  /// Canal con ahora/después, sin foco (directo).
  banner,

  /// Fichas Audio · Subtítulos · … (en directo, con el banner encima).
  options,

  /// Selector lateral.
  panel,

  /// Sinopsis y reparto tras unos segundos en pausa.
  pauseInfo,

  /// Pantalla casi negra tras 5 min en pausa.
  dimmed,

  /// «¿Sigues ahí?».
  stillThere,
}

/// Avisos con botón que salen sobre el vídeo limpio.
enum TvPlayerPrompt { none, nextEpisode, skipIntro }

@immutable
class TvPlayerToast {
  const TvPlayerToast(this.text, {this.kind = TvToastKind.info});
  final String text;
  final TvToastKind kind;
}

enum TvToastKind { info, favorite, channel }

class TvPlayerController extends ChangeNotifier {
  TvPlayerController({
    required this.delegate,
    DateTime Function()? clock,
    PlayerKeyResolver? resolver,
  })  : _now = clock ?? DateTime.now,
        _resolver = resolver {
    _snap = delegate.snapshot.value;
    delegate.snapshot.addListener(_onSnapshot);
    delegate.progress.addListener(_onProgress);
    delegate.settings.addListener(_onSettings);
    _applyAutoAdvance();
  }

  /// Punto de enganche del módulo de remapeo: tabla de teclas por contexto.
  static PlayerKeyResolver keyResolver = defaultPlayerKeyResolver;

  /// Umbral de pulsación larga (PLAN §4.3).
  static Duration longPress = const Duration(milliseconds: 450);

  static const Duration backHoldToExit = Duration(milliseconds: 800);
  static const Duration seekCommitDelay = Duration(milliseconds: 700);
  static const Duration seekCommitDelayOnBar = Duration(milliseconds: 2500);
  static const Duration percentTimeout = Duration(seconds: 3);
  static const Duration numberTimeout = Duration(seconds: 2);
  static const Duration zapDebounce = Duration(milliseconds: 350);
  static const Duration pauseInfoDelay = Duration(seconds: 8);
  static const Duration dimDelay = Duration(minutes: 5);
  static const Duration afterChoiceDelay = Duration(seconds: 4);
  static const Duration toastDuration = Duration(seconds: 3);
  static const Duration exitAtEndDelay = Duration(milliseconds: 1200);
  static const Duration skipIntroWindow = Duration(minutes: 3);
  static const Duration skipIntroVisible = Duration(seconds: 12);
  static const int stillThereAfterEpisodes = 3;
  static const Duration stillThereAfter = Duration(hours: 4);

  final PlayerControlsDelegate delegate;
  final DateTime Function() _now;
  final PlayerKeyResolver? _resolver;

  /// Textos del idioma activo; los fija la vista antes de pintar.
  late AppLocalizations loc;

  /// Con un servicio de accesibilidad activo ninguna capa caduca.
  bool accessible = false;

  /// La vista sabe pintar el panel de pausa con sinopsis.
  bool hasPauseInfo = false;

  /// Abrir un diálogo de texto o un explorador necesita un `BuildContext`: lo
  /// resuelve la vista.
  VoidCallback? onRequestSubtitleUrl;
  VoidCallback? onRequestSubtitleFile;

  late PlayerSnapshot _snap;
  PlayerSnapshot get snap => _snap;
  PlayerControlsSettings get settings => delegate.settings.value;

  TvPlayerLayer _layer = TvPlayerLayer.none;
  TvPlayerLayer get layer => _layer;

  String _transportFocus = 'play';
  String _optionFocus = 'audio';
  bool _navigated = false;

  // Selectores: pila (Más → Temporizador…), con el foco de cada nivel.
  final List<_PanelLevel> _panels = [];
  TvPlayerLayer _panelParent = TvPlayerLayer.none;
  TvPanelData? _panelData;

  // Salto.
  final SeekAccumulator _seek = SeekAccumulator();
  bool _seekNeedsOk = false;
  bool _barEntered = false;
  Duration? _landing;
  Timer? _seekTimer;
  Timer? _landingTimer;

  // Avisos.
  TvPlayerPrompt _prompt = TvPlayerPrompt.none;
  int _promptButton = 0;
  bool _nextDismissed = false;
  bool _skipIntroDone = false;
  Timer? _skipIntroTimer;

  // Directo.
  int? _pendingChannel;
  Timer? _zapTimer;
  final Map<int, List<PlayerProgramme>> _programmes = {};
  Timer? _programmeTimer;

  // Número en curso («123»).
  String _number = '';
  Timer? _numberTimer;

  TvPlayerToast? _toast;
  Timer? _toastTimer;

  Timer? _hideTimer;
  Timer? _pauseInfoTimer;
  Timer? _dimTimer;
  Timer? _exitTimer;

  // Pulsaciones en curso.
  LogicalKeyboardKey? _holdKey;
  PlayerKeyBinding? _holdBinding;
  Timer? _holdTimer;
  bool _backDown = false;
  Timer? _backHoldTimer;
  DateTime? _lastBackHandled;
  DateTime? _lastMove;
  int _moveRepeats = 0;

  // «¿Sigues ahí?» y paso automático.
  bool _expectedChange = false;
  int _autoEpisodes = 0;
  DateTime? _lastKeyAt;
  bool _sleepAtEnd = false;
  bool? _autoAdvanceApplied;
  bool _disposed = false;

  // --- Lo que lee la vista --------------------------------------------------

  /// Identificador del elemento con foco, o null si no hay nada enfocado.
  String? get focusId {
    switch (_layer) {
      case TvPlayerLayer.transport:
        return _transportFocus;
      case TvPlayerLayer.options:
        return _optionFocus;
      case TvPlayerLayer.panel:
        final p = panel;
        if (p == null || p.rows.isEmpty) return null;
        final i = _panels.last.index;
        return i >= 0 && i < p.rows.length ? p.rows[i].id : null;
      case TvPlayerLayer.stillThere:
        return _promptButton == 0 ? 'continue' : 'exit';
      case TvPlayerLayer.none:
      case TvPlayerLayer.banner:
        return switch (_prompt) {
          TvPlayerPrompt.nextEpisode => _promptButton == 0 ? 'now' : 'cancel',
          TvPlayerPrompt.skipIntro => 'skip_intro',
          TvPlayerPrompt.none => null,
        };
      case TvPlayerLayer.pauseInfo:
      case TvPlayerLayer.dimmed:
        return null;
    }
  }

  TvPanelData? get panel {
    if (_layer != TvPlayerLayer.panel || _panels.isEmpty) return null;
    return _panelData ??= buildTvPanel(_panels.last.kind, this);
  }

  int get panelIndex => _panels.isEmpty ? -1 : _panels.last.index;
  TvPanelKind? get panelKind => _panels.isEmpty ? null : _panels.last.kind;
  TvPlayerPrompt get prompt => _prompt;
  TvPlayerToast? get toast => _toast;
  String get numberEntry => _number;
  bool get sleepAtEnd => _sleepAtEnd;

  /// Hay un salto acumulándose que todavía no se ha aplicado.
  bool get isSeeking => _seek.isActive;
  Duration get seekOffset => _seek.offset;

  /// El salto solo se aplica con OK (vista previa por porcentaje).
  bool get seekNeedsOk => _seekNeedsOk;

  /// Lo que debe pintar la línea de tiempo: destino del salto, posición recién
  /// pedida mientras el motor llega a ella, o posición real.
  Duration get displayPosition =>
      _seek.target ?? _landing ?? delegate.progress.value.position;

  /// Los subtítulos suben para no quedar debajo de las barras.
  bool get raiseSubtitles =>
      _layer == TvPlayerLayer.transport ||
      _layer == TvPlayerLayer.options ||
      _layer == TvPlayerLayer.banner;

  /// ATRÁS tiene algo que cerrar aquí antes de salir del reproductor.
  bool get wantsBack =>
      _layer != TvPlayerLayer.none ||
      _prompt != TvPlayerPrompt.none ||
      _number.isNotEmpty ||
      _seek.isActive;

  /// Canal que muestra el banner: el de destino mientras se hace zapping.
  int get bannerIndex => _pendingChannel ?? _snap.queueIndex;
  List<PlayerProgramme>? programmesOf(int index) => _programmes[index];

  /// Botones del transporte en orden; los no disponibles no reciben foco.
  List<String> get transportButtons => [
        if (_snap.isEpisode) 'prev',
        'back10',
        'play',
        'fwd10',
        if (_snap.isEpisode) 'next',
        'restart',
      ];

  bool isTransportEnabled(String id) => switch (id) {
        'prev' => _snap.hasPreviousEpisode,
        'next' => _snap.hasNextEpisode,
        'back10' || 'fwd10' || 'restart' => _hasDuration,
        _ => true,
      };

  List<String> get optionIds => _snap.isLive
      ? [
          'audio',
          'subs',
          'fit',
          if (_snap.queueLength > 1) 'channels',
          if (_snap.canFavorite) 'favorite',
          'more',
        ]
      : [
          'audio',
          'subs',
          'speed',
          'fit',
          if (_snap.isEpisode && _snap.queueLength > 1) 'episodes',
          'more',
        ];

  bool get _hasDuration => delegate.progress.value.duration > Duration.zero;

  // --- Entrada de teclas ----------------------------------------------------

  KeyEventResult handleKey(KeyEvent event) {
    final key = event.logicalKey;
    if (isBackKey(key)) return _handleBackKey(event);

    if (event is KeyUpEvent) {
      if (key != _holdKey) return KeyEventResult.ignored;
      final binding = _holdBinding;
      final fired = _holdTimer == null;
      _clearHold();
      if (!fired && binding != null) _run(binding.tap);
      return KeyEventResult.handled;
    }

    final repeat = event is KeyRepeatEvent;
    final digit = digitOf(key);
    final isArrow = key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight;
    final binding = (_resolver ?? keyResolver)(
        _snap.isLive ? PlayerKeyContext.live : PlayerKeyContext.vod, key);
    final known = isArrow || isOkKey(key) || digit != null || binding != null ||
        key == LogicalKeyboardKey.backspace;
    // Volumen, silencio y lo que no conocemos siguen su camino.
    if (!known) return KeyEventResult.ignored;

    _lastKeyAt = _now();
    _autoEpisodes = 0;
    // Mantener una tecla que ya disparó su acción larga no hace nada más.
    if (repeat && key == _holdKey) return KeyEventResult.handled;
    if (!repeat) _clearHold();

    // Cualquier tecla quita la pantalla atenuada; OK además reanuda.
    if (_layer == TvPlayerLayer.dimmed || _layer == TvPlayerLayer.pauseInfo) {
      if (repeat) return KeyEventResult.handled;
      if (isOkKey(key)) {
        _resume();
        _showTransport(focus: 'play');
      } else {
        _showTransport(focus: 'play');
        if (binding != null && !isArrow) _run(binding.tap);
      }
      return KeyEventResult.handled;
    }

    if (digit != null) {
      if (!repeat) _onDigit(digit);
      return KeyEventResult.handled;
    }
    if (_number.isNotEmpty) {
      if (isOkKey(key)) {
        if (!repeat) _commitNumber();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.backspace) {
        _number = _number.substring(0, _number.length - 1);
        _armNumber();
        _notify();
        return KeyEventResult.handled;
      }
      _clearNumber();
    }

    switch (_layer) {
      case TvPlayerLayer.stillThere:
        if (isArrow) {
          if (!repeat) _promptButton = 1 - _promptButton;
        } else if (isOkKey(key) && !repeat) {
          _answerStillThere(_promptButton == 0);
        }
        _notify();
        return KeyEventResult.handled;
      case TvPlayerLayer.panel:
        if (isArrow || isOkKey(key)) {
          _panelKey(key, repeat);
          return KeyEventResult.handled;
        }
        if (_panelPageKey(key)) return KeyEventResult.handled;
      case TvPlayerLayer.transport:
        if (isArrow || isOkKey(key)) {
          _transportKey(key, repeat);
          return KeyEventResult.handled;
        }
      case TvPlayerLayer.options:
        if (isArrow || isOkKey(key)) {
          _optionsKey(key, repeat);
          return KeyEventResult.handled;
        }
      case TvPlayerLayer.none:
      case TvPlayerLayer.banner:
        if (_promptKey(key, repeat, isArrow)) return KeyEventResult.handled;
      case TvPlayerLayer.pauseInfo:
      case TvPlayerLayer.dimmed:
        break;
    }

    if (binding == null) return KeyEventResult.handled;
    if (binding.hold != null) {
      if (!repeat) _startHold(key, binding);
      return KeyEventResult.handled;
    }
    _run(binding.tap, repeat: repeat);
    return KeyEventResult.handled;
  }

  void _startHold(LogicalKeyboardKey key, PlayerKeyBinding binding) {
    _holdKey = key;
    _holdBinding = binding;
    _holdTimer = Timer(longPress, () {
      _holdTimer = null; // ya disparada: el soltar no hará la corta
      _run(binding.hold!);
    });
  }

  void _clearHold() {
    _holdTimer?.cancel();
    _holdTimer = null;
    _holdKey = null;
    _holdBinding = null;
  }

  KeyEventResult _handleBackKey(KeyEvent event) {
    if (event is KeyDownEvent) {
      _lastKeyAt = _now();
      _autoEpisodes = 0;
      // Una pulsación nueva: el eco de la anterior ya no puede llegar.
      _lastBackHandled = null;
      if (!handleBack()) return KeyEventResult.ignored;
      _backDown = true;
      _lastBackHandled = _now();
      _backHoldTimer?.cancel();
      _backHoldTimer = Timer(backHoldToExit, () {
        if (_backDown) delegate.exit();
      });
      return KeyEventResult.handled;
    }
    if (!_backDown) return KeyEventResult.ignored;
    if (event is KeyUpEvent) {
      _backDown = false;
      _backHoldTimer?.cancel();
      _lastBackHandled = _now();
    }
    return KeyEventResult.handled;
  }

  /// Algunos sistemas entregan además un «atrás» de ruta por la MISMA pulsación
  /// que ya cerró una capa. Verdadero si el que llega ahora es ese eco.
  bool consumeTrailingPop() {
    final at = _lastBackHandled;
    _lastBackHandled = null;
    return at != null &&
        (_backDown || _now().difference(at) < const Duration(milliseconds: 400));
  }

  /// Contrato de ATRÁS: cierra UNA cosa, la de más arriba. Falso si no hay
  /// ninguna: entonces manda la salida del reproductor.
  bool handleBack() {
    if (_number.isNotEmpty) {
      _clearNumber();
      _notify();
      return true;
    }
    if (_seek.isActive) {
      _cancelSeek();
      _notify();
      return true;
    }
    switch (_layer) {
      case TvPlayerLayer.stillThere:
        delegate.exit();
        return true;
      case TvPlayerLayer.panel:
        _popPanel();
        return true;
      case TvPlayerLayer.pauseInfo:
      case TvPlayerLayer.dimmed:
        _showTransport(focus: 'play');
        return true;
      case TvPlayerLayer.transport:
      case TvPlayerLayer.options:
      case TvPlayerLayer.banner:
        _close();
        return true;
      case TvPlayerLayer.none:
        break;
    }
    if (_prompt != TvPlayerPrompt.none) {
      _dismissPrompt();
      return true;
    }
    return false;
  }

  // --- Acciones ---------------------------------------------------------------

  void _run(PlayerAction action, {bool repeat = false}) {
    // Lo único que tiene sentido repetir al mantener.
    const repeatable = {
      PlayerAction.seekForward,
      PlayerAction.seekBack,
      PlayerAction.seekForwardLarge,
      PlayerAction.seekBackLarge,
      PlayerAction.channelUp,
      PlayerAction.channelDown,
    };
    if (repeat && !repeatable.contains(action)) return;
    switch (action) {
      case PlayerAction.playPause:
        togglePause();
      case PlayerAction.play:
        _resume();
        _reveal();
      case PlayerAction.pause:
        if (!_snap.paused) togglePause();
      case PlayerAction.showTransport:
        _snap.isLive ? _showBanner() : _showTransport(focus: 'play');
      case PlayerAction.showOptions:
        _toggleOptions();
      case PlayerAction.seekForward:
        _seekKey(true, repeat);
      case PlayerAction.seekBack:
        _seekKey(false, repeat);
      case PlayerAction.seekForwardLarge:
        _seekKey(true, repeat, fixed: const Duration(seconds: 30));
      case PlayerAction.seekBackLarge:
        _seekKey(false, repeat, fixed: const Duration(seconds: 30));
      case PlayerAction.nextItem:
        _nextEpisode();
      case PlayerAction.previousItem:
        _previousEpisode();
      case PlayerAction.channelUp:
        _zap(settings.zapInvert ? -1 : 1, repeat);
      case PlayerAction.channelDown:
        _zap(settings.zapInvert ? 1 : -1, repeat);
      case PlayerAction.lastChannel:
        _lastChannel();
      case PlayerAction.channelList:
        openPanel(TvPanelKind.channels);
      case PlayerAction.episodeList:
        openPanel(TvPanelKind.episodes);
      case PlayerAction.audioPicker:
        openPanel(TvPanelKind.audio);
      case PlayerAction.subtitlePicker:
        openPanel(TvPanelKind.subtitles);
      case PlayerAction.toggleSubtitles:
        _toggleSubtitles();
      case PlayerAction.toggleFavorite:
        _toggleFavorite();
      case PlayerAction.streamInfo:
        openPanel(TvPanelKind.info);
      case PlayerAction.exit:
        delegate.exit();
    }
  }

  void togglePause() {
    if (_snap.isLive && _snap.paused) {
      delegate.goLive();
      _showBanner();
      return;
    }
    _settleSeek();
    if (_snap.paused || _snap.completed) {
      _resume();
    } else {
      delegate.pause();
    }
    if (_layer == TvPlayerLayer.none || _layer == TvPlayerLayer.banner) {
      _snap.isLive ? _showBanner() : _showTransport(focus: 'play');
    } else {
      _arm();
      _notify();
    }
  }

  void _resume() {
    if (_snap.completed) delegate.seekTo(Duration.zero);
    delegate.play();
  }

  /// Enseña la barra sin cambiar nada (el móvil dio una orden, se pulsó una
  /// tecla de reproducción).
  void reveal() => _reveal();

  void _reveal() {
    if (_layer != TvPlayerLayer.none) {
      _arm();
      return;
    }
    _snap.isLive ? _showBanner() : _showTransport(focus: 'play');
  }

  void _toggleSubtitles() {
    final real = realTracks(_snap.subtitleTracks);
    if (_snap.subtitleTrackId != PlayerTrack.offId) {
      _lastSubtitle = _snap.subtitleTrackId;
      delegate.selectSubtitle(PlayerTrack.offId);
      showToast(loc.rep_toast_subs_off);
    } else if (real.isEmpty) {
      showToast(loc.rep_no_subs);
    } else {
      final t = activeTrack(real, _lastSubtitle ?? '') ?? real.first;
      delegate.selectSubtitle(t.id);
      showToast(loc.rep_toast_subs(
          trackLabel(t, loc, ordinal: real.indexOf(t) + 1)));
    }
  }

  String? _lastSubtitle;

  void _toggleFavorite() {
    if (!_snap.canFavorite) return;
    showToast(
        _snap.isFavorite ? loc.rep_toast_fav_removed : loc.rep_toast_fav_added,
        kind: TvToastKind.favorite);
    delegate.toggleFavorite();
  }

  void showToast(String text, {TvToastKind kind = TvToastKind.info}) {
    _toast = TvPlayerToast(text, kind: kind);
    _toastTimer?.cancel();
    _toastTimer = Timer(toastDuration, () {
      _toast = null;
      _notify();
    });
    _notify();
  }

  // --- Capas ------------------------------------------------------------------

  void _showTransport({required String focus}) {
    _setLayer(TvPlayerLayer.transport);
    _transportFocus = focus;
    _barEntered = false;
    _arm();
    _notify();
  }

  void _showBanner() {
    if (_layer == TvPlayerLayer.none) _setLayer(TvPlayerLayer.banner);
    _loadProgrammes(bannerIndex, wait: _pendingChannel != null);
    _arm();
    _notify();
  }

  void _toggleOptions() {
    if (_layer == TvPlayerLayer.options || _layer == TvPlayerLayer.panel) {
      _close();
      return;
    }
    _openOptions();
  }

  void _openOptions() {
    _settleSeek();
    _setLayer(TvPlayerLayer.options);
    _optionFocus = 'audio';
    if (_snap.isLive) _loadProgrammes(bannerIndex);
    _arm();
    _notify();
  }

  void _setLayer(TvPlayerLayer next) {
    if (_layer == next) return;
    _layer = next;
    _navigated = false;
    if (next != TvPlayerLayer.panel) {
      _panels.clear();
      _panelData = null;
    }
  }

  void _close() {
    _settleSeek();
    _setLayer(TvPlayerLayer.none);
    _hideTimer?.cancel();
    _armPauseTimers();
    _notify();
  }

  /// Cierra todo sin animación ni efectos (error de reproducción, desmontaje).
  void reset() {
    _seek.clear();
    _seekTimer?.cancel();
    _landing = null;
    _clearNumber();
    _clearHold();
    _prompt = TvPlayerPrompt.none;
    _setLayer(TvPlayerLayer.none);
    _hideTimer?.cancel();
    _pauseInfoTimer?.cancel();
    _dimTimer?.cancel();
    _notify();
  }

  /// Rearma la caducidad de la capa abierta (PLAN §4.5).
  void _arm({Duration? override}) {
    _hideTimer?.cancel();
    _armPauseTimers();
    if (accessible || _seek.isActive) return;
    Duration? d;
    switch (_layer) {
      case TvPlayerLayer.transport:
      case TvPlayerLayer.options:
      case TvPlayerLayer.banner:
        if (_snap.paused || _snap.completed) return;
        d = _navigated
            ? settings.menuDuration.navigating
            : settings.menuDuration.idle;
      case TvPlayerLayer.panel:
        d = override; // sin elegir nada, un selector no caduca nunca
      default:
        return;
    }
    if (d == null) return;
    _hideTimer = Timer(d, _close);
  }

  void _armPauseTimers() {
    _pauseInfoTimer?.cancel();
    _dimTimer?.cancel();
    if (!_snap.paused || _snap.isLive || accessible) return;
    if (_layer == TvPlayerLayer.transport && hasPauseInfo) {
      _pauseInfoTimer = Timer(pauseInfoDelay, () {
        if (_layer != TvPlayerLayer.transport || !_snap.paused) return;
        _setLayer(TvPlayerLayer.pauseInfo);
        _notify();
      });
    }
    _dimTimer = Timer(dimDelay, () {
      if (!_snap.paused || _layer == TvPlayerLayer.stillThere) return;
      _setLayer(TvPlayerLayer.dimmed);
      _notify();
    });
  }

  // --- Transporte ---------------------------------------------------------------

  void _transportKey(LogicalKeyboardKey key, bool repeat) {
    if (isOkKey(key)) {
      if (!repeat) _activateTransport(_transportFocus);
      return;
    }
    final onBar = _transportFocus == 'bar';
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      final forward = key == LogicalKeyboardKey.arrowRight;
      if (onBar) {
        _stepSeek(forward, repeat);
        return;
      }
      if (!_moveAllowed(repeat)) return;
      final ids = [
        for (final id in transportButtons)
          if (isTransportEnabled(id)) id,
      ];
      final i = ids.indexOf(_transportFocus) + (forward ? 1 : -1);
      if (i >= 0 && i < ids.length) _transportFocus = ids[i];
    } else if (repeat) {
      return;
    } else if (key == LogicalKeyboardKey.arrowUp) {
      if (!onBar && _hasDuration) {
        _transportFocus = 'bar';
        _barEntered = true;
      }
    } else if (onBar) {
      _settleSeek();
      _transportFocus = 'play';
    } else {
      _openOptions();
      return;
    }
    _navigated = true;
    _arm();
    _notify();
  }

  void _activateTransport(String id) {
    if (!isTransportEnabled(id)) return;
    switch (id) {
      case 'bar':
        _seek.isActive ? _commitSeek() : togglePause();
      case 'play':
        togglePause();
      case 'back10':
        _stepSeek(false, false);
      case 'fwd10':
        _stepSeek(true, false);
      case 'prev':
        _previousEpisode(force: true);
      case 'next':
        _nextEpisode();
      case 'restart':
        _landAt(Duration.zero);
        delegate.seekTo(Duration.zero);
        if (_snap.completed) delegate.play();
        _arm();
        _notify();
    }
  }

  /// OK o toque sobre un elemento concreto (servicios de accesibilidad, ratón).
  void activate(String id) {
    switch (_layer) {
      case TvPlayerLayer.transport:
        _transportFocus = id;
        _activateTransport(id);
      case TvPlayerLayer.options:
        _optionFocus = id;
        _activateOption(id);
      case TvPlayerLayer.panel:
        final i = panel?.rows.indexWhere((r) => r.id == id) ?? -1;
        if (i < 0) return;
        _panels.last.index = i;
        _activateRow();
      case TvPlayerLayer.stillThere:
        _answerStillThere(id == 'continue');
      default:
        if (id == 'now') {
          _nextEpisode();
        } else if (id == 'cancel') {
          _dismissPrompt();
        } else if (id == 'skip_intro') {
          _skipIntro();
        }
    }
  }

  // --- Salto ----------------------------------------------------------------------

  void _seekKey(bool forward, bool repeat, {Duration? fixed}) {
    if (_snap.isLive) return;
    if (!_hasDuration) {
      if (!repeat) _showTransport(focus: 'play');
      return;
    }
    if (_layer != TvPlayerLayer.transport) {
      _setLayer(TvPlayerLayer.transport);
      _barEntered = false;
    }
    _transportFocus = 'bar';
    _stepSeek(forward, repeat, fixed: fixed);
  }

  void _stepSeek(bool forward, bool repeat, {Duration? fixed}) {
    final p = delegate.progress.value;
    final accepted = _seek.step(
      forward: forward,
      position: _landing ?? p.position,
      duration: p.duration,
      now: _now(),
      repeat: repeat,
      fixedStep: fixed,
    );
    if (!accepted) return;
    _seekNeedsOk = false;
    _hideTimer?.cancel();
    _pauseInfoTimer?.cancel();
    _seekTimer?.cancel();
    _seekTimer = Timer(
        _barEntered && _transportFocus == 'bar'
            ? seekCommitDelayOnBar
            : seekCommitDelay,
        _commitSeek);
    _notify();
  }

  void _commitSeek() {
    final target = _seek.target;
    _seekTimer?.cancel();
    _seek.clear();
    _seekNeedsOk = false;
    if (target != null) {
      _landAt(target);
      delegate.seekTo(target);
    }
    _arm();
    _notify();
  }

  /// Un salto a medias se aplica antes de hacer otra cosa, salvo que fuera una
  /// vista previa pendiente de OK.
  void _settleSeek() {
    if (!_seek.isActive) return;
    _seekNeedsOk ? _cancelSeek() : _commitSeek();
  }

  void _cancelSeek() {
    _seekTimer?.cancel();
    _seek.clear();
    _seekNeedsOk = false;
    _arm();
  }

  /// Pinta el destino hasta que el motor informe de una posición cercana, para
  /// que la barra no vuelva atrás un instante.
  void _landAt(Duration target) {
    _landing = target;
    _landingTimer?.cancel();
    _landingTimer = Timer(const Duration(seconds: 4), () {
      _landing = null;
      _notify();
    });
  }

  // --- Episodios --------------------------------------------------------------------

  void _nextEpisode() {
    if (!_snap.isEpisode) return;
    final next = _snap.nextEntry;
    if (next == null) {
      showToast(loc.rep_toast_last_episode);
      return;
    }
    _playIndex(next.index);
    showToast(loc.rep_toast_playing(_episodeName(next)));
  }

  void _previousEpisode({bool force = false}) {
    if (!_snap.isEpisode) return;
    if (!force &&
        delegate.progress.value.position > const Duration(seconds: 10)) {
      _landAt(Duration.zero);
      delegate.seekTo(Duration.zero);
      showToast(loc.rep_restart);
      _reveal();
      return;
    }
    if (!_snap.hasPreviousEpisode) {
      showToast(loc.rep_toast_first_episode);
      return;
    }
    final e = delegate.queueEntryAt(_snap.queueIndex - 1);
    _playIndex(_snap.queueIndex - 1);
    if (e != null) showToast(loc.rep_toast_playing(_episodeName(e)));
  }

  String _episodeName(PlayerQueueEntry e) {
    final code = episodeCode(e.season, e.episode, loc);
    return [if (code.isNotEmpty) code, if (e.title.isNotEmpty) e.title].join(' · ');
  }

  void _playIndex(int index) {
    _seekTimer?.cancel();
    _seek.clear();
    _landing = null;
    _expectedChange = true;
    _prompt = TvPlayerPrompt.none;
    // El salto a un elemento concreto siempre reproduce, aunque el motor
    // estuviera parado al final del anterior.
    delegate.playQueueIndex(index);
    _arm();
    _notify();
  }

  // --- Directo ------------------------------------------------------------------------

  void _zap(int direction, bool repeat) {
    if (!_snap.isLive) return;
    final n = _snap.queueLength;
    if (n <= 1) {
      _showBanner();
      return;
    }
    if (!_moveAllowed(repeat)) return;
    _goToChannel((bannerIndex + direction) % n, wait: true);
  }

  void _lastChannel() {
    final i = _snap.previousChannelIndex;
    if (i == null || i == _snap.queueIndex) {
      showToast(loc.rep_toast_no_last_channel);
      return;
    }
    _goToChannel(i);
  }

  void _goToChannel(int index, {bool wait = false}) {
    _pendingChannel = index;
    _zapTimer?.cancel();
    void commit() {
      _expectedChange = true;
      if (index != _snap.queueIndex) {
        delegate.playQueueIndex(index);
      } else {
        _pendingChannel = null;
      }
      _loadProgrammes(index);
    }

    if (wait) {
      _zapTimer = Timer(zapDebounce, commit);
    } else {
      commit();
    }
    if (_layer == TvPlayerLayer.none) _setLayer(TvPlayerLayer.banner);
    _arm();
    _notify();
  }

  /// Pide la guía de un canal. Se espera un poco al pasar por la lista o hacer
  /// zapping: los paneles Xtream bloquean a quien pregunta por cada fila.
  void _loadProgrammes(int index, {bool wait = false}) {
    _programmeTimer?.cancel();
    if (!_snap.isLive) return;
    void load() {
      delegate.programmesFor(index).then((list) {
        if (_disposed) return;
        if (_programmes.length > 200) _programmes.clear();
        _programmes[index] = list;
        _panelData = null;
        _notify();
      }, onError: (_) {});
    }

    wait ? _programmeTimer = Timer(const Duration(milliseconds: 450), load) : load();
  }

  // --- Dígitos ----------------------------------------------------------------------------

  void _onDigit(int digit) {
    if (_layer == TvPlayerLayer.panel && panelKind == TvPanelKind.keypad) {
      typeKeypad('$digit');
      return;
    }
    final listOpen = _layer == TvPlayerLayer.panel &&
        (panelKind == TvPanelKind.episodes || panelKind == TvPanelKind.channels);
    if (_snap.isLive || listOpen) {
      if (_snap.queueLength <= 1 || _number.length >= 4) return;
      _number = '$_number$digit';
      _armNumber();
      _notify();
      return;
    }
    if (_layer == TvPlayerLayer.panel || !_hasDuration) return;
    // Películas y series: vista previa «Ir al 50 %», que solo salta con OK.
    final p = delegate.progress.value;
    _seek.jumpTo(p.duration * (digit / 10),
        position: p.position, duration: p.duration);
    _seekNeedsOk = true;
    _setLayer(TvPlayerLayer.transport);
    _transportFocus = 'bar';
    _hideTimer?.cancel();
    _pauseInfoTimer?.cancel();
    _seekTimer?.cancel();
    _seekTimer = Timer(percentTimeout, () {
      _cancelSeek();
      _notify();
    });
    _notify();
  }

  void _armNumber() {
    _numberTimer?.cancel();
    if (_number.isNotEmpty) _numberTimer = Timer(numberTimeout, _commitNumber);
  }

  void _clearNumber() {
    _numberTimer?.cancel();
    _number = '';
  }

  /// Nombre del destino del número que se está escribiendo.
  PlayerQueueEntry? get numberTarget {
    final n = int.tryParse(_number);
    if (n == null || n < 1 || n > _snap.queueLength) return null;
    return delegate.queueEntryAt(n - 1);
  }

  void _commitNumber() {
    final n = int.tryParse(_number) ?? 0;
    _clearNumber();
    goToNumber(n);
  }

  void goToNumber(int n) {
    if (n < 1 || n > _snap.queueLength) {
      showToast(loc.rep_toast_no_channel('$n'));
      return;
    }
    if (_layer == TvPlayerLayer.panel && panelKind != TvPanelKind.keypad) {
      final rows = panel!.rows;
      final i = rows.indexWhere((r) => r.queueIndex == n - 1);
      if (i >= 0) _panels.last.index = i;
      _notify();
      return;
    }
    if (_layer == TvPlayerLayer.panel) _close();
    _goToChannel(n - 1);
  }

  /// Teclado numérico en pantalla («Ir al canal…»).
  String _keypad = '';
  String get keypad => _keypad;

  void typeKeypad(String digit) {
    if (_keypad.length >= 4) return;
    _keypad = '$_keypad$digit';
    _panelData = null;
    _notify();
  }

  void eraseKeypad() {
    if (_keypad.isEmpty) return;
    _keypad = _keypad.substring(0, _keypad.length - 1);
    _panelData = null;
    _notify();
  }

  // --- Opciones -------------------------------------------------------------------------------

  void _optionsKey(LogicalKeyboardKey key, bool repeat) {
    if (isOkKey(key)) {
      if (!repeat) _activateOption(_optionFocus);
      return;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      if (repeat) return;
      if (_snap.isLive) {
        // En directo no hay transporte: ARRIBA vuelve al zapping.
        _close();
        return;
      }
      _setLayer(TvPlayerLayer.transport);
      _transportFocus = 'play';
    } else if (key == LogicalKeyboardKey.arrowDown) {
      return;
    } else {
      if (!_moveAllowed(repeat)) return;
      final ids = optionIds;
      final i = ids.indexOf(_optionFocus) +
          (key == LogicalKeyboardKey.arrowRight ? 1 : -1);
      if (i >= 0 && i < ids.length) _optionFocus = ids[i];
    }
    _navigated = true;
    _arm();
    _notify();
  }

  void _activateOption(String id) {
    switch (id) {
      case 'audio':
        openPanel(TvPanelKind.audio);
      case 'subs':
        openPanel(TvPanelKind.subtitles);
      case 'speed':
        openPanel(TvPanelKind.speed);
      case 'fit':
        openPanel(TvPanelKind.fit);
      case 'episodes':
        openPanel(TvPanelKind.episodes);
      case 'channels':
        openPanel(TvPanelKind.channels);
      case 'favorite':
        _toggleFavorite();
        _navigated = true;
        _arm();
      case 'more':
        openPanel(TvPanelKind.more);
    }
  }

  // --- Selectores -------------------------------------------------------------------------------

  /// Abre un selector. Desde otro selector se apila (ATRÁS vuelve a él); la
  /// misma tecla que lo abrió lo cierra.
  void openPanel(TvPanelKind kind) {
    if ((kind == TvPanelKind.channels || kind == TvPanelKind.episodes) &&
        _snap.queueLength <= 1) {
      _reveal();
      return;
    }
    if (_layer == TvPlayerLayer.panel) {
      if (panelKind == kind) {
        _close();
        return;
      }
    } else {
      _settleSeek();
      _panelParent = _layer == TvPlayerLayer.options
          ? TvPlayerLayer.options
          : TvPlayerLayer.none;
      _setLayer(TvPlayerLayer.panel);
    }
    if (kind == TvPanelKind.keypad) _keypad = '';
    _panels.add(_PanelLevel(kind));
    _panelData = null;
    _panels.last.index = panel!.initialIndex;
    _hideTimer?.cancel();
    _onPanelFocus();
    _notify();
  }

  void _popPanel() {
    _panels.removeLast();
    _panelData = null;
    if (_panels.isNotEmpty) {
      _arm();
      _notify();
      return;
    }
    if (_panelParent == TvPlayerLayer.none) {
      _close();
      return;
    }
    _setLayer(_panelParent);
    _navigated = true;
    _arm();
    _notify();
  }

  void _panelKey(LogicalKeyboardKey key, bool repeat) {
    final p = panel;
    if (p == null) return;
    _hideTimer?.cancel();
    if (isOkKey(key)) {
      if (!repeat) _activateRow();
      return;
    }
    final level = _panels.last;
    final row = level.index >= 0 && level.index < p.rows.length
        ? p.rows[level.index]
        : null;
    final horizontal = key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight;
    final forward = key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.arrowDown;
    if (!_moveAllowed(repeat)) return;

    if (p.columns > 1) {
      final next = level.index + (horizontal ? 1 : p.columns) * (forward ? 1 : -1);
      final sameRow = next ~/ p.columns == level.index ~/ p.columns;
      if (next >= 0 && next < p.rows.length && (!horizontal || sameRow)) {
        level.index = next;
      }
    } else if (horizontal) {
      if (row?.onAdjust != null) {
        row!.onAdjust!(forward ? 1 : -1);
        _panelData = null;
      } else if (!repeat) {
        final sibling = forward ? p.right : p.left;
        if (sibling != null) {
          _panels.last = _PanelLevel(sibling);
          _panelData = null;
          _panels.last.index = panel!.initialIndex;
        } else if (forward && p.startsAtLeft) {
          // La lista de canales sale por la izquierda: DERECHA la recoge.
          _close();
          return;
        }
      }
    } else {
      var step = 1;
      if (repeat && p.rows.length > 30 && _moveRepeats > 12) step = 3;
      level.index = p.move(level.index, forward ? step : -step, wrap: !repeat);
      _onPanelFocus();
    }
    _arm();
    _notify();
  }

  /// CH▲/▼ y Página pasan una pantalla en las listas.
  bool _panelPageKey(LogicalKeyboardKey key) {
    final up = key == LogicalKeyboardKey.channelUp || key == LogicalKeyboardKey.pageUp;
    final down =
        key == LogicalKeyboardKey.channelDown || key == LogicalKeyboardKey.pageDown;
    if (!up && !down) return false;
    final p = panel;
    if (p == null) return true;
    _panels.last.index = p.move(_panels.last.index, up ? -7 : 7, wrap: false);
    _onPanelFocus();
    _notify();
    return true;
  }

  void _onPanelFocus() {
    if (panelKind != TvPanelKind.channels) return;
    final rows = panel!.rows;
    final i = panelIndex;
    if (i < 0 || i >= rows.length) return;
    final q = rows[i].queueIndex;
    if (q != null && !_programmes.containsKey(q)) _loadProgrammes(q, wait: true);
  }

  void _activateRow() {
    final p = panel;
    final i = panelIndex;
    if (p == null || i < 0 || i >= p.rows.length) return;
    final row = p.rows[i];
    if (!row.focusable || row.onOk == null) return;
    row.onOk!();
    if (_layer != TvPlayerLayer.panel) return;
    _panelData = null;
    if (row.kind == TvRowKind.radio) _arm(override: afterChoiceDelay);
    _notify();
  }

  /// Elegir episodio o canal en la lista: reproduce y deja el vídeo a la vista.
  void playFromList(int queueIndex) {
    _close();
    if (_snap.isLive) {
      _goToChannel(queueIndex);
    } else if (queueIndex != _snap.queueIndex) {
      _playIndex(queueIndex);
    }
  }

  void setSleep(Duration? d) {
    _sleepAtEnd = false;
    _applyAutoAdvance();
    delegate.setSleepTimer(d);
    showToast(d == null
        ? loc.rep_toast_sleep_off
        : loc.rep_toast_sleep('${d.inMinutes}'));
  }

  void setSleepAtEnd() {
    delegate.setSleepTimer(null);
    _sleepAtEnd = true;
    _applyAutoAdvance();
    showToast(loc.rep_toast_sleep_end);
  }

  /// Limita la repetición al mantener a 12 movimientos por segundo.
  bool _moveAllowed(bool repeat) {
    final now = _now();
    if (!repeat) {
      _moveRepeats = 0;
      _lastMove = now;
      return true;
    }
    if (_lastMove != null &&
        now.difference(_lastMove!) < const Duration(milliseconds: 80)) {
      return false;
    }
    _moveRepeats++;
    _lastMove = now;
    return true;
  }

  // --- Avisos con botón -----------------------------------------------------------------------------

  bool _promptKey(LogicalKeyboardKey key, bool repeat, bool isArrow) {
    switch (_prompt) {
      case TvPlayerPrompt.none:
        return false;
      case TvPlayerPrompt.nextEpisode:
        if (isOkKey(key)) {
          if (!repeat) _promptButton == 0 ? _nextEpisode() : _dismissPrompt();
          return true;
        }
        if (key == LogicalKeyboardKey.arrowLeft ||
            key == LogicalKeyboardKey.arrowRight) {
          _promptButton = key == LogicalKeyboardKey.arrowRight ? 1 : 0;
          _notify();
          return true;
        }
        return false;
      case TvPlayerPrompt.skipIntro:
        if (!isOkKey(key)) return false;
        if (!repeat) _skipIntro();
        return true;
    }
  }

  void _dismissPrompt() {
    if (_prompt == TvPlayerPrompt.nextEpisode) {
      _nextDismissed = true;
      _applyAutoAdvance();
    } else if (_prompt == TvPlayerPrompt.skipIntro) {
      _skipIntroDone = true;
      _skipIntroTimer?.cancel();
    }
    _prompt = TvPlayerPrompt.none;
    _notify();
  }

  void _skipIntro() {
    final secs = settings.skipIntroBySeries[_snap.seriesId] ?? 0;
    final p = delegate.progress.value;
    final target = SeekAccumulator.clampTarget(
        p.position + Duration(seconds: secs), p.duration);
    _landAt(target);
    delegate.seekTo(target);
    _dismissPrompt();
  }

  /// El siguiente episodio arranca solo al terminar este.
  bool get willAutoAdvance =>
      _snap.isEpisode && settings.autoplayNext && !_sleepAtEnd && !_nextDismissed;

  void _applyAutoAdvance() {
    if (_snap.isLive) return;
    final want = willAutoAdvance;
    if (want == _autoAdvanceApplied) return;
    _autoAdvanceApplied = want;
    delegate.setAutoAdvance(want);
  }

  void _answerStillThere(bool goOn) {
    if (!goOn) {
      delegate.exit();
      return;
    }
    _setLayer(TvPlayerLayer.none);
    delegate.play();
    _notify();
  }

  // --- Cambios que vienen del reproductor -------------------------------------------------------------

  void _onSettings() {
    _applyAutoAdvance();
    _panelData = null;
    _notify();
  }

  void _onProgress() {
    final p = delegate.progress.value;
    final landing = _landing;
    if (landing != null &&
        (p.position - landing).abs() < const Duration(seconds: 3)) {
      _landing = null;
      _landingTimer?.cancel();
    }
    if (_snap.isEpisode && p.duration > Duration.zero) _updatePrompts(p);
  }

  void _updatePrompts(PlayerProgress p) {
    final before = _prompt;
    final cardAt = Duration(seconds: settings.nextCardSeconds);
    final showNext = _snap.hasNextEpisode &&
        !_nextDismissed &&
        !_sleepAtEnd &&
        settings.nextCardSeconds > 0 &&
        // Un episodio más corto que tres veces el aviso no tiene «final».
        p.duration > cardAt * 3 &&
        p.position > Duration.zero &&
        p.remaining <= cardAt &&
        !_snap.completed;
    if (showNext) {
      if (_prompt != TvPlayerPrompt.nextEpisode) _promptButton = 0;
      _prompt = TvPlayerPrompt.nextEpisode;
    } else if (_prompt == TvPlayerPrompt.nextEpisode) {
      _prompt = TvPlayerPrompt.none; // se saltó hacia atrás
    }
    final intro = settings.skipIntroBySeries[_snap.seriesId] ?? 0;
    final introNow = intro > 0 &&
        !_skipIntroDone &&
        p.position > const Duration(seconds: 1) &&
        p.position < skipIntroWindow;
    if (introNow && _prompt == TvPlayerPrompt.none) {
      _prompt = TvPlayerPrompt.skipIntro;
      _skipIntroTimer?.cancel();
      _skipIntroTimer = Timer(skipIntroVisible, () {
        if (_prompt == TvPlayerPrompt.skipIntro) _dismissPrompt();
      });
    } else if (!introNow && _prompt == TvPlayerPrompt.skipIntro) {
      _prompt = TvPlayerPrompt.none;
    }
    if (_prompt != before) _notify();
  }

  void _onSnapshot() {
    final old = _snap;
    _snap = delegate.snapshot.value;
    _panelData = null;
    if (old.itemId != _snap.itemId) _onItemChanged(old);
    if (_pendingChannel != null && _pendingChannel == _snap.queueIndex) {
      _pendingChannel = null;
    }
    if (old.queueLength != _snap.queueLength) _programmes.clear();
    if (_layer == TvPlayerLayer.options && !optionIds.contains(_optionFocus)) {
      _optionFocus = 'audio';
    }
    if (_layer == TvPlayerLayer.transport &&
        _transportFocus != 'bar' &&
        (!transportButtons.contains(_transportFocus) ||
            !isTransportEnabled(_transportFocus))) {
      _transportFocus = 'play';
    }
    if (old.paused != _snap.paused) _onPausedChanged();
    if (!old.completed && _snap.completed) _onCompleted();
    _relocatePanelFocus(old);
    _notify();
  }

  /// La lista cambió bajo el foco (llegaron las pistas): que siga en su fila.
  void _relocatePanelFocus(PlayerSnapshot old) {
    if (_layer != TvPlayerLayer.panel || _panels.isEmpty) return;
    final level = _panels.last;
    final p = panel!;
    if (listEquals(old.audioTracks, _snap.audioTracks) &&
        listEquals(old.subtitleTracks, _snap.subtitleTracks) &&
        level.index < p.rows.length) {
      return;
    }
    level.index = p.initialIndex;
  }

  void _onItemChanged(PlayerSnapshot old) {
    _exitTimer?.cancel();
    _landing = null;
    _seekTimer?.cancel();
    _seek.clear();
    _nextDismissed = false;
    _skipIntroDone = false;
    _prompt = TvPlayerPrompt.none;
    final expected = _expectedChange;
    _expectedChange = false;
    _applyAutoAdvance();
    if (_snap.isEpisode && !expected && old.itemId.isNotEmpty) {
      _autoEpisodes++;
      final last = _lastKeyAt;
      final idle = last != null && _now().difference(last) >= stillThereAfter;
      if (settings.stillThere &&
          (_autoEpisodes >= stillThereAfterEpisodes || idle)) {
        _autoEpisodes = 0;
        _lastKeyAt = _now();
        _promptButton = 0;
        delegate.pause();
        _setLayer(TvPlayerLayer.stillThere);
        _hideTimer?.cancel();
      }
    }
  }

  void _onPausedChanged() {
    if (_snap.paused) {
      // Pausa que no vino de una tecla (temporizador, móvil): que se vea.
      if (_layer == TvPlayerLayer.none) {
        _snap.isLive ? _showBanner() : _showTransport(focus: 'play');
        return;
      }
    } else if (_layer == TvPlayerLayer.pauseInfo ||
        _layer == TvPlayerLayer.dimmed) {
      _showTransport(focus: 'play');
      return;
    }
    if (_layer != TvPlayerLayer.panel) _arm();
  }

  void _onCompleted() {
    if (_snap.isLive) return;
    final p = delegate.progress.value;
    // Un corte de red también se anuncia como «terminado»: solo cuenta el final
    // de verdad.
    final atEnd = p.duration > Duration.zero &&
        p.position.inMilliseconds >= p.duration.inMilliseconds * 0.95;
    final stay = _sleepAtEnd || _snap.hasNextEpisode || !atEnd || !_snap.canExitAtEnd;
    if (_sleepAtEnd) {
      _sleepAtEnd = false;
      showToast(loc.rep_toast_sleep_done);
    }
    if (stay) {
      _setLayer(TvPlayerLayer.transport);
      _transportFocus = _snap.hasNextEpisode ? 'next' : 'play';
      _hideTimer?.cancel();
      return;
    }
    _exitTimer?.cancel();
    _exitTimer = Timer(exitAtEndDelay, delegate.exit);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    delegate.snapshot.removeListener(_onSnapshot);
    delegate.progress.removeListener(_onProgress);
    delegate.settings.removeListener(_onSettings);
    for (final t in [
      _seekTimer, _landingTimer, _skipIntroTimer, _zapTimer, _programmeTimer,
      _numberTimer, _toastTimer, _hideTimer, _pauseInfoTimer, _dimTimer,
      _exitTimer, _holdTimer, _backHoldTimer, //
    ]) {
      t?.cancel();
    }
    super.dispose();
  }
}

class _PanelLevel {
  _PanelLevel(this.kind);
  final TvPanelKind kind;
  int index = 0;
}
