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
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/diagnostics/live_events.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/playback/open/vod_recovery.dart';

import 'player_controls_delegate.dart';
import 'player_links.dart';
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
enum TvPlayerPrompt { none, nextEpisode, skipIntro, backToLive }

@immutable
class TvPlayerToast {
  const TvPlayerToast(this.text, {this.kind = TvToastKind.info});
  final String text;
  final TvToastKind kind;
}

/// [notice]: un aviso de frase entera (no cabe el retroceso, se fue el USB):
/// más ancho, hasta tres líneas y más rato en pantalla.
enum TvToastKind { info, favorite, channel, notice }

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
    delegate.liveShift.addListener(_onShift);
    _applyAutoAdvance();
  }

  /// Punto de enganche del módulo de remapeo: tabla de teclas por contexto.
  static PlayerKeyResolver keyResolver = defaultPlayerKeyResolver;

  static const Duration seekCommitDelay = Duration(milliseconds: 700);
  static const Duration seekCommitDelayOnBar = Duration(milliseconds: 2500);
  static const Duration percentTimeout = Duration(seconds: 3);
  static const Duration numberTimeout = Duration(seconds: 2);
  static const Duration zapDebounce = Duration(milliseconds: 350);
  static const Duration pauseInfoDelay = Duration(seconds: 8);
  static const Duration dimDelay = Duration(minutes: 5);
  static const Duration afterChoiceDelay = Duration(seconds: 4);
  static const Duration backToLiveDelay = Duration(seconds: 30);
  static const Duration exitConfirmWindow = Duration(seconds: 3);
  static const Duration toastDuration = Duration(seconds: 3);
  static const Duration noticeDuration = Duration(seconds: 8);
  static const Duration exitAtEndDelay = Duration(milliseconds: 1200);

  /// Si el motor anuncia el final y no pasa al siguiente en este tiempo, se
  /// enseña la barra en vez de dejar la imagen parada sin explicación.
  static const Duration autoAdvanceGrace = Duration(seconds: 5);
  static const Duration skipIntroWindow = Duration(minutes: 3);
  static const Duration skipIntroVisible = Duration(seconds: 12);
  static const int stillThereAfterEpisodes = 3;
  static const Duration stillThereAfter = Duration(hours: 4);

  final PlayerControlsDelegate delegate;
  final DateTime Function() _now;

  /// El reloj del reproductor, para lo que pinta duraciones.
  DateTime now() => _now();
  final PlayerKeyResolver? _resolver;

  /// Textos del idioma activo; los fija la vista antes de pintar.
  late AppLocalizations loc;

  /// Frases de reloj («acabas a las…») con el idioma y el formato de hora del
  /// aparato; las fija la vista. Null = sin vista todavía: no se dice nada.
  Alma? alma;

  /// El reloj de esta capa (el inyectado en pruebas), para [alma].
  DateTime Function() get wallClock => _now;

  /// [alma] solo si la regla única de cimientos deja enseñar horas
  /// (`alma_detalles`) y no es directo.
  Alma? get clock =>
      !_snap.isLive && Alma.permite(AlmaPieza.hora) ? alma : null;

  /// Hay una hora de fin a la vista con el vídeo en pausa: el único caso en
  /// que la vista monta su temporizador de un minuto.
  bool get pauseClockNeeded =>
      _snap.paused &&
      !_inBackground &&
      clock != null &&
      delegate.phase == PlayerPhase.ready &&
      (raiseSubtitles ||
          (_layer == TvPlayerLayer.panel &&
              (panelKind == TvPanelKind.speed ||
                  panelKind == TvPanelKind.sleep)) ||
          _prompt == TvPlayerPrompt.nextEpisode);

  /// Ha pasado un minuto en pausa: las horas pintadas ya no valen.
  void refreshClock() {
    _panelData = null;
    _notify();
  }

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

  /// Umbral de pulsación larga (PLAN §4.3), también para ATRÁS.
  Duration get longPress => Duration(milliseconds: settings.longPressMs);

  /// Con el velo de carga o la pantalla de error encima no se abre ninguna capa
  /// que el usuario no pueda ver. En un canal caído siguen el banner y la lista.
  bool _canShow(TvPlayerLayer layer) => switch (delegate.phase) {
        PlayerPhase.ready => true,
        PlayerPhase.loading => layer == TvPlayerLayer.none,
        PlayerPhase.error => layer == TvPlayerLayer.none ||
            (_snap.isLive &&
                (layer == TvPlayerLayer.banner || layer == TvPlayerLayer.panel)),
      };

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
  Timer? _backToLiveTimer;
  Timer? _exitConfirmTimer;

  /// El transporte lo abrió el final del elemento, no el usuario.
  bool _openedAtEnd = false;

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
          TvPlayerPrompt.backToLive => 'back_to_live',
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
      _canShow(_layer) &&
      delegate.phase != PlayerPhase.loading &&
      (_layer != TvPlayerLayer.none ||
          _prompt != TvPlayerPrompt.none ||
          _number.isNotEmpty ||
          _seek.isActive ||
          _shiftTarget != null);

  /// En pausa y sin nada encima: la vista pone una marca para que la imagen
  /// parada no parezca un cuelgue.
  bool get showPausedMark =>
      _layer == TvPlayerLayer.none &&
      _snap.paused &&
      delegate.phase == PlayerPhase.ready;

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
          if (_canHold ? !shift!.atLive : _snap.paused || shift?.atLive == false)
            'go_live',
          if (_canHold) 'pause',
          'audio',
          'subs',
          'fit',
          if (_snap.canRecord || _snap.recordBlocked) 'record',
          if (_snap.queueLength > 1) 'channels',
          // Con el retroceso encendido DERECHA ya no es «último canal»: aquí
          // lo tiene cualquier mando.
          if (_snap.queueLength > 1 && shiftEnabled) 'last_channel',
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
            _snap.isLive ? PlayerKeyContext.live : PlayerKeyContext.vod, key) ??
        _liveSeekKey(key);
    final known = isArrow || isOkKey(key) || digit != null || binding != null ||
        key == LogicalKeyboardKey.backspace;
    // Volumen, silencio y lo que no conocemos siguen su camino.
    if (!known) return KeyEventResult.ignored;

    _lastKeyAt = _now();
    _autoEpisodes = 0;
    final blocked = _phaseKey(key, repeat, isArrow, digit != null, binding);
    if (blocked != null) return blocked;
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

    // La pregunta manda sobre todo lo demás, dígitos incluidos.
    if (_layer == TvPlayerLayer.stillThere) {
      if (isArrow) {
        if (!repeat) _promptButton = 1 - _promptButton;
      } else if (isOkKey(key) && !repeat) {
        _answerStillThere(_promptButton == 0);
      } else if (!repeat) {
        switch (binding?.tap) {
          case PlayerAction.play || PlayerAction.playPause:
            _answerStillThere(true);
          case PlayerAction.exit:
            _answerStillThere(false);
          default:
            break;
        }
      }
      _notify();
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
        // Un directo parado solo puede hacer una cosa útil: volver al directo.
        if (_snap.isLive && _snap.paused && isOkKey(key)) {
          if (!repeat) togglePause();
          return KeyEventResult.handled;
        }
        if (_shiftKey(key, binding?.tap, repeat)) return KeyEventResult.handled;
        if (_promptKey(key, repeat, isArrow)) return KeyEventResult.handled;
      case TvPlayerLayer.pauseInfo:
      case TvPlayerLayer.dimmed:
      case TvPlayerLayer.stillThere:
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

  /// Teclas con el velo de carga o la pantalla de error: solo lo que se puede
  /// ver. Null = seguir el camino normal.
  KeyEventResult? _phaseKey(LogicalKeyboardKey key, bool repeat, bool isArrow,
      bool isDigit, PlayerKeyBinding? binding) {
    final phase = delegate.phase;
    if (phase == PlayerPhase.ready) return null;
    if (!_canShow(_layer)) reset(); // lo que hubiera abierto ya no se ve
    // Cambiar de canal sin esperar a que cargue el que se está abriendo, y salir
    // de uno caído, es lo que hace cualquier tele.
    const zapping = {
      PlayerAction.channelUp,
      PlayerAction.channelDown,
      PlayerAction.lastChannel,
    };
    final action = binding?.tap;
    if (action == PlayerAction.exit) return null;
    final error = phase == PlayerPhase.error;
    if (_snap.isLive) {
      if (error && _layer == TvPlayerLayer.panel) return null;
      if (error && (isDigit || _number.isNotEmpty)) return null;
      if (zapping.contains(action)) return null;
      if (error && action == PlayerAction.channelList) return null;
    }
    if (error) return KeyEventResult.ignored; // el botón «Reintentar» tiene el foco
    if (isOkKey(key) && !repeat) delegate.startNow();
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
      _backHoldTimer = Timer(longPress, () {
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
    if (delegate.phase == PlayerPhase.loading || !_canShow(_layer)) {
      reset(); // nada de esto se ve: que no se gaste la pulsación
      return false;
    }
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
    if (_shiftTarget != null) {
      _cancelShift();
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
    // Por detrás del directo, salir perdería lo guardado sin querer: la
    // primera pulsación vuelve al directo (con su indicador); la siguiente sale.
    if (shift?.atLive == false) {
      _backToLive();
      return true;
    }
    return false;
  }

  /// Verdadero si se puede salir ya. Con «Confirmar al salir» la primera
  /// pulsación solo avisa.
  bool confirmExit() {
    if (!settings.confirmExit || (_exitConfirmTimer?.isActive ?? false)) {
      return true;
    }
    _exitConfirmTimer = Timer(exitConfirmWindow, () {});
    showToast(loc.player_exit_press_back_again);
    return false;
  }

  // --- Acciones ---------------------------------------------------------------

  /// Ejecuta una acción pedida sin tecla (mapa del mando, lib/input).
  void run(PlayerAction action) => _run(action);

  /// Cambia al canal de esa posición de la cola (elegido en la guía).
  void goToChannel(int queueIndex) => _goToChannel(queueIndex);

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
        if (_snap.isLive && _snap.paused && !_canHold) {
          _backToLive();
        } else {
          _resume();
          _reveal();
        }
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
        _seekKey(true, repeat, fixed: settings.seekStepLarge);
      case PlayerAction.seekBackLarge:
        _seekKey(false, repeat, fixed: settings.seekStepLarge);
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
      case PlayerAction.goToLive:
        if (!delegate.canGoTo) {
          showToast(loc.rep_toast_not_here);
        } else {
          delegate.goTo(PlayerDestination.lastChannel);
        }
    }
  }

  void togglePause() {
    // Con retroceso, un directo en pausa sigue donde se dejó.
    if (_snap.isLive && _snap.paused && !_canHold) {
      _backToLive();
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

  void _backToLive() {
    _cancelShift();
    delegate.goLive();
    if (_layer == TvPlayerLayer.options) _close();
    _showBanner();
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
    } else if (onlyUnreadableSubtitles) {
      showToast(loc.son_subs_only_unsupported);
    } else {
      final t = activeTrack(real, _lastSubtitle ?? '') ??
          real.firstWhere(delegate.canShowSubtitle);
      delegate.selectSubtitle(t.id);
      showToast(loc.rep_toast_subs(
          trackLabel(t, loc, ordinal: real.indexOf(t) + 1)));
    }
  }

  String? _lastSubtitle;

  /// Hay subtítulos, pero ninguno que el motor sepa leer.
  bool get onlyUnreadableSubtitles {
    final real = realTracks(_snap.subtitleTracks);
    return real.isNotEmpty && !real.any(delegate.canShowSubtitle);
  }

  void _toggleFavorite() {
    if (!_snap.canFavorite) {
      showToast(loc.rep_toast_not_here);
      return;
    }
    showToast(
        _snap.isFavorite ? loc.rep_toast_fav_removed : loc.rep_toast_fav_added,
        kind: TvToastKind.favorite);
    delegate.toggleFavorite();
  }

  void clearToast() {
    _toastTimer?.cancel();
    _toast = null;
    _notify();
  }

  void showToast(String text, {TvToastKind kind = TvToastKind.info}) {
    _toast = TvPlayerToast(text, kind: kind);
    _toastTimer?.cancel();
    _toastTimer = Timer(
        kind == TvToastKind.notice ? noticeDuration : toastDuration, () {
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
    _openedAtEnd = false;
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
    _optionFocus = optionIds.first;
    // Recorrer las fichas lleva su tiempo: el plazo largo, desde que se abren.
    _navigated = true;
    if (_snap.isLive) _loadProgrammes(bannerIndex);
    _arm();
    _notify();
  }

  void _setLayer(TvPlayerLayer next) {
    if (_layer == next || !_canShow(next)) return;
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

  /// Cierra todo sin animación ni efectos (carga, error de reproducción).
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

  /// Rearma la caducidad de la capa abierta (PLAN §4.5). En pausa no caduca
  /// ninguna, tampoco un selector en el que se acaba de elegir.
  void _arm({Duration? override}) {
    _hideTimer?.cancel();
    _armPauseTimers();
    if (accessible || _seek.isActive || _snap.paused) return;
    Duration? d;
    switch (_layer) {
      case TvPlayerLayer.transport:
      case TvPlayerLayer.options:
      case TvPlayerLayer.banner:
        if (_snap.completed) return;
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
    if (_layer == TvPlayerLayer.transport &&
        hasPauseInfo &&
        delegate.phase == PlayerPhase.ready) {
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
        _stepSeek(false, false, base: _buttonStep);
      case 'fwd10':
        _stepSeek(true, false, base: _buttonStep);
      case 'prev':
        _previousEpisode();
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
        } else if (id == 'back_to_live') {
          _backToLive();
        }
    }
  }

  // --- Retroceso en directo -------------------------------------------------------

  /// Lo guardado del canal; null con el ajuste apagado o sin nada aún.
  LiveShift? get shift => _snap.isLive ? delegate.liveShift.value : null;

  /// El ajuste está encendido: IZQUIERDA y DERECHA son del retroceso (la
  /// lista de canales queda en OK › Canales y en la tecla GUÍA).
  bool get shiftEnabled => _snap.isLive && delegate.liveShiftEnabled;

  /// Lo guardado aguanta una pausa: se puede dejar el canal parado y seguir
  /// después. En memoria no (solo hay lo último).
  bool get _canHold => shift?.canPause ?? false;

  Duration? _shiftTarget;
  Timer? _shiftTimer;
  int _shiftRepeats = 0;
  bool? _shiftWasLive;

  /// Cuánto por detrás del directo pinta la barra: el destino del salto en
  /// curso o lo que se está viendo.
  Duration get shiftBehind => _shiftTarget ?? shift?.behind ?? Duration.zero;

  /// Hay un salto dentro del directo que aún no se ha aplicado.
  bool get isShifting => _shiftTarget != null;

  void _onShift() {
    final live = shift?.atLive;
    final changed = live != _shiftWasLive;
    _shiftWasLive = live;
    if (changed &&
        _layer == TvPlayerLayer.options &&
        !optionIds.contains(_optionFocus)) {
      _optionFocus = optionIds.first;
    }
    // Sin nada en pantalla y en directo, el segundero no repinta.
    if (changed || _layer != TvPlayerLayer.none || live == false) _notify();
  }

  /// Rebobinar y avanzar del mando (o el botón al que el usuario le puso
  /// «Retroceder» o «Avanzar») con el retroceso encendido y el vídeo limpio o
  /// el banner, que es donde [_shiftKey] las atiende. Sin retroceso, o con un
  /// panel abierto, en directo siguen sin ser de esta capa.
  PlayerKeyBinding? _liveSeekKey(LogicalKeyboardKey key) {
    if (shift == null && !shiftEnabled) return null;
    if (_layer != TvPlayerLayer.none && _layer != TvPlayerLayer.banner) {
      return null;
    }
    if (key == LogicalKeyboardKey.mediaRewind) {
      return const PlayerKeyBinding(PlayerAction.seekBackLarge);
    }
    if (key == LogicalKeyboardKey.mediaFastForward) {
      return const PlayerKeyBinding(PlayerAction.seekForwardLarge);
    }
    if (key == LogicalKeyboardKey.mediaStepBackward) {
      return const PlayerKeyBinding(PlayerAction.seekBack);
    }
    if (key == LogicalKeyboardKey.mediaStepForward) {
      return const PlayerKeyBinding(PlayerAction.seekForward);
    }
    return null;
  }

  /// IZQUIERDA y DERECHA (y las teclas de rebobinar y avanzar), con el vídeo
  /// limpio o el banner: saltar en lo guardado. Con el retroceso encendido,
  /// la cruceta deja su oficio de fábrica (lista y último canal); si el
  /// usuario le puso OTRA cosa en «Mando», manda lo que eligió.
  bool _shiftKey(LogicalKeyboardKey key, PlayerAction? tap, bool repeat) {
    final s = shift;
    if (s == null && !shiftEnabled) return false;
    const back = {PlayerAction.seekBack, PlayerAction.seekBackLarge};
    const ahead = {PlayerAction.seekForward, PlayerAction.seekForwardLarge};
    final bool forward;
    if (key == LogicalKeyboardKey.arrowLeft &&
        (tap == null || tap == PlayerAction.channelList || back.contains(tap))) {
      forward = false;
    } else if (key == LogicalKeyboardKey.arrowRight &&
        (tap == null || tap == PlayerAction.lastChannel || ahead.contains(tap))) {
      forward = true;
    } else if (back.contains(tap)) {
      forward = false;
    } else if (ahead.contains(tap)) {
      forward = true;
    } else {
      return false;
    }
    if (s == null) {
      // Encendido pero sin nada que enseñar todavía: las teclas siguen siendo
      // del retroceso (que no cambien de oficio según el momento).
      if (!shiftEnabled) return false;
      if (!repeat) showToast(forward ? loc.ret_already_live : loc.ret_nothing_yet);
      return true;
    }
    final from = _shiftTarget ?? s.behind;
    if (forward && from < liveShiftEdge) {
      if (!repeat) showToast(loc.ret_already_live);
      return true;
    }
    if (!forward && s.available < const Duration(seconds: 10)) {
      if (!repeat) showToast(loc.ret_nothing_yet);
      return true;
    }
    _shiftRepeats = repeat ? _shiftRepeats + 1 : 0;
    // Mantener pulsado acelera: 10 s, luego 30 s, luego 1 min por paso.
    final step = _shiftRepeats > 24
        ? const Duration(minutes: 1)
        : _shiftRepeats > 8
            ? const Duration(seconds: 30)
            : settings.seekStep;
    var target = forward ? from - step : from + step;
    if (target < liveShiftEdge) target = Duration.zero;
    if (target > s.available) target = s.available;
    _shiftTarget = target;
    _shiftTimer?.cancel();
    _shiftTimer = Timer(seekCommitDelay, _commitShift);
    _showBanner();
    return true;
  }

  void _commitShift() {
    final target = _shiftTarget;
    _shiftTimer?.cancel();
    _shiftTarget = null;
    if (target == null) return;
    delegate.shiftTo(target);
    _arm();
    _notify();
  }

  void _cancelShift() {
    _shiftTimer?.cancel();
    _shiftTarget = null;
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

  /// Los botones llevan el «10» dibujado: no siguen al paso configurado.
  static const Duration _buttonStep = Duration(seconds: 10);

  void _stepSeek(bool forward, bool repeat, {Duration? fixed, Duration? base}) {
    final p = delegate.progress.value;
    final accepted = _seek.step(
      forward: forward,
      position: _landing ?? p.position,
      duration: p.duration,
      now: _now(),
      repeat: repeat,
      fixedStep: fixed,
      base: base ?? settings.seekStep,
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
    if (!_snap.isEpisode) {
      showToast(loc.rep_toast_no_episodes);
      return;
    }
    final next = _snap.nextEntry;
    if (next == null) {
      showToast(loc.rep_toast_last_episode);
      return;
    }
    _playIndex(next.index);
    showToast(loc.rep_toast_playing(_episodeName(next)));
  }

  /// Siempre el episodio anterior; volver al principio de este tiene su botón.
  void _previousEpisode() {
    if (!_snap.isEpisode) {
      showToast(loc.rep_toast_no_episodes);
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
    // Con el foco en «Siguiente», otro OK saltaría otro episodio más.
    if (_transportFocus == 'next') _transportFocus = 'play';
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
    var next = bannerIndex;
    final wraps = PlayerLinks.zapWraps?.call() ?? true;
    for (var i = 0; i < n; i++) {
      final to = next + direction;
      // Al borde del trozo cargado se espera a que se corra.
      if (!wraps && (to < 0 || to >= n)) return _showBanner();
      next = to % n;
      if (delegate.showsQueueIndex(next)) break;
    }
    _goToChannel(next, wait: true);
  }

  /// El canal al que vuelve «último canal»; null si en esta lista no hay
  /// ninguno visto antes (recién abierto, o el anterior era de otra lista).
  int? get _lastChannelIndex {
    final i = _snap.previousChannelIndex;
    return i == null || i == _snap.queueIndex ? null : i;
  }

  /// Su nombre, para la ficha (recortado: la ficha es estrecha).
  String? get lastChannelTitle {
    final i = _lastChannelIndex;
    final title = i == null ? null : delegate.queueEntryAt(i)?.title;
    if (title == null || title.isEmpty) return null;
    return title.length > 14 ? '${title.substring(0, 13)}…' : title;
  }

  void _lastChannel() {
    final i = _lastChannelIndex;
    if (i == null) {
      showToast(loc.rep_toast_no_last_channel);
      return;
    }
    _goToChannel(i);
  }

  /// El control parental no dejó pasar: se sigue en el canal que había.
  void channelRefused() {
    _zapTimer?.cancel();
    _pendingChannel = null;
    _expectedChange = false;
    _dropProgrammesAfterOpen();
    _notify();
  }

  void _goToChannel(int index, {bool wait = false}) {
    _pendingChannel = index;
    _zapTimer?.cancel();
    // Otro zapeo: la guía del canal que se deja ya no se pide.
    _dropProgrammesAfterOpen();
    _programmeTimer?.cancel();
    void commit() {
      // La cola pudo correrse mientras se esperaba (ver [_onSnapshot]).
      final index = _pendingChannel;
      if (index == null) return;
      _expectedChange = true;
      if (index != _snap.queueIndex) {
        delegate.playQueueIndex(index);
        // Su guía, cuando ya se vea: que no compita con la apertura.
        _loadProgrammesAfterOpen(index);
      } else {
        _pendingChannel = null;
        _loadProgrammes(index);
      }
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
  void _loadProgrammes(int index,
      {bool wait = false, bool Function()? wanted}) {
    _programmeTimer?.cancel();
    if (!_snap.isLive) return;
    // El canal que se está abriendo (o al que se va) la pide él, a su hora.
    if (index == _epgAfterOpen || index == _pendingChannel) return;
    void load() {
      final asked = _now();
      delegate.programmesFor(index, wanted: wanted).then((list) {
        // No llegó a pedirse: no es «sin programación», es «sin preguntar».
        if (wanted?.call() == false) return;
        // Lo que tarda el proveedor en contestar (con guía guardada, nada): si
        // va por segundos, es lo que puede retrasar al canal siguiente.
        final ms = _now().difference(asked).inMilliseconds;
        if (ms >= 300) {
          LiveEvents.instance
              .note('epg respuesta', {'ms': ms, 'entradas': list.length});
        }
        if (_disposed) return;
        if (_programmes.length > 200) _programmes.clear();
        _programmes[index] = list;
        _notify();
      }, onError: (_) {});
    }

    wait ? _programmeTimer = Timer(const Duration(milliseconds: 450), load) : load();
  }

  // --- Guía del canal recién puesto ------------------------------------------
  //
  // Preguntar al proveedor por la programación a la vez que se abre el flujo
  // puede retrasar la apertura: se pide cuando la imagen lleva [epgSettle] en
  // marcha, o pasado [epgOpenGrace] si no llega. Solo la del canal en el que se acaba: zapear
  // otra vez la descarta. Hasta entonces la ficha enseña lo que ya se supiera.

  static const Duration epgOpenGrace = Duration(seconds: 8);

  /// Lo que lleva viéndose el canal nuevo antes de preguntar por su guía. Hay
  /// paneles que atienden a una cuenta de una en una: quien pasa canales (uno
  /// cada pocos segundos) no debe dejar una consulta en curso que retrase la
  /// apertura del siguiente.
  static const Duration epgSettle = Duration(seconds: 3);
  Timer? _epgSettleTimer;

  /// Canal cuya guía espera a su primera imagen.
  int? _epgAfterOpen;
  Timer? _epgAfterOpenTimer;
  DateTime? _epgOpenedAt;

  /// Posición al verse por primera vez el canal nuevo: que avance es la imagen.
  Duration? _epgBaseline;

  void _loadProgrammesAfterOpen(int index) {
    _dropProgrammesAfterOpen();
    _programmeTimer?.cancel();
    if (!_snap.isLive) return;
    _epgAfterOpen = index;
    _epgOpenedAt = _now();
    // Si el reproductor ya dice que está en él, lo que marque ahora es viejo.
    if (_snap.queueIndex == index) _epgBaseline = delegate.progress.value.position;
    _epgAfterOpenTimer = Timer(epgOpenGrace, _askProgrammesAfterOpen);
  }

  void _dropProgrammesAfterOpen() {
    _epgAfterOpenTimer?.cancel();
    _epgAfterOpenTimer = null;
    _epgSettleTimer?.cancel();
    _epgSettleTimer = null;
    _epgAfterOpen = null;
    _epgBaseline = null;
  }

  /// Con cada novedad del reproductor: ¿se ve ya el canal nuevo?
  void _checkProgrammesAfterOpen() {
    final index = _epgAfterOpen;
    if (index == null || _snap.queueIndex != index) return;
    if (_epgAfterOpenTimer == null) {
      // Tardó más que el plazo en ser el canal actual (un PIN, por ejemplo):
      // su apertura empieza ahora, y el plazo con ella.
      _epgOpenedAt = _now();
      _epgAfterOpenTimer = Timer(epgOpenGrace, _askProgrammesAfterOpen);
    }
    final position = delegate.progress.value.position;
    final baseline = _epgBaseline ??= position;
    if (_snap.buffering || delegate.phase != PlayerPhase.ready) return;
    if (position > Duration.zero && position != baseline) {
      // Ya se ve: se pregunta si sigue en él pasado [epgSettle].
      _epgSettleTimer ??= Timer(epgSettle, _askProgrammesAfterOpen);
    }
  }

  void _askProgrammesAfterOpen() {
    final index = _epgAfterOpen;
    final since = _epgOpenedAt;
    if (index != null && !_disposed && _snap.queueIndex != index) {
      // Aún no es el canal actual: la petición no se pierde, espera a que lo
      // sea (ver [_checkProgrammesAfterOpen]).
      _epgAfterOpenTimer = null;
      return;
    }
    _dropProgrammesAfterOpen();
    if (index == null || _disposed || !_snap.isLive) return;
    LiveEvents.instance.note('epg pedida', {
      'ms_desde_apertura':
          since == null ? '?' : _now().difference(since).inMilliseconds,
    });
    // Si al tocarle el turno ya se está en otro canal, no se gasta.
    _loadProgrammes(index,
        wanted: () => !_disposed && _snap.queueIndex == index);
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
      if (_snap.queueLength <= 1 || _number.length >= 5) return;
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
    return entryForNumber(int.tryParse(_number));
  }

  /// Canal con ese número: el del proveedor y, si la lista no trae números, su
  /// posición. En series, el puesto en la cola.
  PlayerQueueEntry? entryForNumber(int? n) {
    if (n == null) return null;
    final i = delegate.queueIndexOfNumber(n);
    return i == null ? null : delegate.queueEntryAt(i);
  }

  void _commitNumber() {
    final n = int.tryParse(_number) ?? 0;
    _clearNumber();
    goToNumber(n);
  }

  bool _loadingNumber = false;

  void goToNumber(int n) {
    final index = delegate.queueIndexOfNumber(n);
    final load = PlayerLinks.loadNumber;
    if (index == null && _snap.isLive && load != null && !_loadingNumber) {
      _loadingNumber = true;
      unawaited(load(n).catchError((_) => false).then((_) {
        if (!_disposed) goToNumber(n);
        _loadingNumber = false;
      }));
      return;
    }
    if (index == null) {
      showToast(loc.rep_toast_no_channel('$n'));
      return;
    }
    if (_layer == TvPlayerLayer.panel && panelKind != TvPanelKind.keypad) {
      final rows = panel!.rows;
      final i = rows.indexWhere((r) => r.queueIndex == index);
      if (i >= 0) _panels.last.index = i;
      _notify();
      return;
    }
    if (_layer == TvPlayerLayer.panel) _close();
    _goToChannel(index);
  }

  /// Teclado numérico en pantalla («Ir al canal…»).
  String _keypad = '';
  String get keypad => _keypad;

  void typeKeypad(String digit) {
    if (_keypad.length >= 5) return;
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
      case 'go_live':
        _backToLive();
      case 'pause':
        togglePause();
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
      case 'last_channel':
        // Sin canal anterior no hay a dónde ir: se dice y las fichas siguen.
        if (_lastChannelIndex == null) {
          showToast(loc.rep_toast_no_last_channel);
          _arm();
        } else {
          _close();
          _lastChannel();
        }
      case 'record':
        if (_snap.recordSaving) {
          // Cerrando la anterior: ni se para otra vez ni se empieza otra.
          showToast(loc.ret_rec_wait_saving);
        } else if (_snap.canRecord) {
          delegate.toggleRecording();
        } else {
          // Apagada: dice por qué, y las fichas siguen.
          showToast(loc.ret_rec_why_format);
        }
        _navigated = true;
        _arm();
      case 'favorite':
        _toggleFavorite();
        _navigated = true;
        _arm();
      case 'more':
        openPanel(TvPanelKind.more);
    }
  }

  // --- Selectores -------------------------------------------------------------------------------

  // Subtítulos en línea: la búsqueda del selector abierto.
  List<OnlineSubtitle>? _onlineResults;
  OnlineSubtitlesError? _onlineError;
  int? _onlineLoading;
  int _onlineSearch = 0;
  List<OnlineSubtitle>? get onlineResults => _onlineResults;
  OnlineSubtitlesError? get onlineError => _onlineError;

  /// Subtítulo que se está descargando.
  int? get onlineLoading => _onlineLoading;

  void openOnlineSubtitles() {
    final online = delegate.onlineSubtitles;
    if (online == null) return;
    _onlineResults = null;
    _onlineError = null;
    _onlineLoading = null;
    final mine = ++_onlineSearch;
    openPanel(TvPanelKind.onlineSubs);
    online.search().then((list) {
      if (!_disposed && mine == _onlineSearch) _onlineDone(results: list);
    }, onError: (Object e) {
      if (_disposed || mine != _onlineSearch) return;
      _onlineDone(error: _onlineErrorOf(e));
    });
  }

  static OnlineSubtitlesError _onlineErrorOf(Object e) =>
      e is OnlineSubtitlesException ? e.error : OnlineSubtitlesError.network;

  void _onlineDone({List<OnlineSubtitle>? results, OnlineSubtitlesError? error}) {
    _onlineResults = results ?? const [];
    _onlineError = error;
    if (panelKind == TvPanelKind.onlineSubs) {
      _panelData = null;
      _panels.last.index = panel!.initialIndex;
    }
    _notify();
  }

  void pickOnlineSubtitle(OnlineSubtitle subtitle) {
    final online = delegate.onlineSubtitles;
    if (online == null || _onlineLoading != null) return;
    final item = _snap.itemId;
    _onlineLoading = subtitle.fileId;
    _panelData = null;
    online.fetch(subtitle).then((text) {
      _onlineLoading = null;
      // El episodio pudo cambiar mientras bajaba: esos subtítulos ya no valen.
      if (_disposed || item != _snap.itemId) return;
      delegate.loadSubtitleData(text);
      if (panelKind == TvPanelKind.onlineSubs) _close();
      final left = online.remaining;
      showToast(left == null || subtitle.saved
          ? loc.rep_toast_subs_loaded
          : '${loc.rep_toast_subs_loaded} · ${loc.rep_online_left(left)}');
    }, onError: (Object e) {
      _onlineLoading = null;
      if (_disposed) return;
      _panelData = null;
      showToast(onlineErrorText(_onlineErrorOf(e)));
    });
  }

  String onlineErrorText(OnlineSubtitlesError e) => switch (e) {
        OnlineSubtitlesError.network => loc.rep_online_error,
        OnlineSubtitlesError.rateLimited => loc.rep_online_busy,
        OnlineSubtitlesError.quota => loc.rep_online_quota,
        OnlineSubtitlesError.badKey => loc.rep_online_bad_key,
      };

  /// «¿El vídeo se ve mal?»: reabre con otra forma de decodificar.
  void tryVideoMode() {
    _close();
    showToast(loc.rep_toast_video_mode);
    delegate.tryNextVideoMode().then((changed) {
      if (!_disposed && !changed) showToast(loc.rep_toast_video_mode_none);
    }, onError: (_) {
      if (!_disposed) showToast(loc.rep_toast_video_mode_none);
    });
  }

  /// Abre un selector. Desde otro selector se apila (ATRÁS vuelve a él); la
  /// misma tecla que lo abrió lo cierra.
  void openPanel(TvPanelKind kind) {
    if ((kind == TvPanelKind.channels || kind == TvPanelKind.episodes) &&
        _snap.queueLength <= 1) {
      _reveal();
      return;
    }
    if (!_canShow(TvPlayerLayer.panel)) return;
    if (kind == TvPanelKind.subtitles && onlyUnreadableSubtitles) {
      showToast(loc.son_subs_only_unsupported);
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
      // Las horas de reloj de estos menús envejecen: al mover el foco se
      // recalculan (sin temporizador).
      if (clock != null &&
          (p.kind == TvPanelKind.speed || p.kind == TvPanelKind.sleep)) {
        _panelData = null;
      }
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
      case TvPlayerPrompt.backToLive:
        return false; // OK ya vuelve al directo antes de llegar aquí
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

  bool _inBackground = false;

  /// Con la app detrás del lanzador el motor no debe encadenar episodios ni la
  /// capa cerrar el vídeo, aunque un título sin audio se dé por terminado.
  set inBackground(bool value) {
    if (value == _inBackground) return;
    final ticking = pauseClockNeeded;
    _inBackground = value;
    _applyAutoAdvance();
    // Detrás del lanzador no hay tic de pausa; al volver, horas nuevas.
    if (ticking || pauseClockNeeded) refreshClock();
  }

  void _applyAutoAdvance() {
    if (_snap.isLive) return;
    final want = willAutoAdvance && !_inBackground;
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

  /// Enseña u oculta «Volver al directo» según lleve parado el canal.
  void _armBackToLive() {
    _backToLiveTimer?.cancel();
    if (_snap.isLive && _snap.paused && !_canHold) {
      _backToLiveTimer = Timer(backToLiveDelay, () {
        if (delegate.phase != PlayerPhase.ready) return;
        _prompt = TvPlayerPrompt.backToLive;
        _notify();
      });
    } else if (_prompt == TvPlayerPrompt.backToLive) {
      _prompt = TvPlayerPrompt.none;
    }
  }

  void _onSettings() {
    _applyAutoAdvance();
    _panelData = null;
    _notify();
  }

  void _onProgress() {
    final p = delegate.progress.value;
    _checkProgrammesAfterOpen();
    final landing = _landing;
    if (landing != null &&
        (p.position - landing).abs() < const Duration(seconds: 3)) {
      _landing = null;
      _landingTimer?.cancel();
    }
    if (_snap.isEpisode && p.duration > Duration.zero) _updatePrompts(p);
  }

  void _updatePrompts(PlayerProgress p) {
    if (delegate.phase != PlayerPhase.ready) return;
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
    final focusedRow = _focusedRowId;
    if (_panelDependsOn(old)) _panelData = null;
    if (old.itemId != _snap.itemId) {
      _onItemChanged(old);
    } else if (old.queueRevision != _snap.queueRevision &&
        old.queueIndex != _snap.queueIndex) {
      // Mismo canal en otro puesto: la cola es otra ventana del mismo grupo.
      final moved = _pendingChannel;
      if (moved != null) {
        final to = moved + _snap.queueIndex - old.queueIndex;
        _pendingChannel = to >= 0 && to < _snap.queueLength ? to : null;
      }
      if (_epgAfterOpen != null) {
        _epgAfterOpen = _pendingChannel ?? _snap.queueIndex;
      }
      _programmes.clear();
    }
    if (_pendingChannel != null && _pendingChannel == _snap.queueIndex) {
      _pendingChannel = null;
    }
    if (old.queueLength != _snap.queueLength) _programmes.clear();
    if (_layer == TvPlayerLayer.options && !optionIds.contains(_optionFocus)) {
      _optionFocus = optionIds.first;
    }
    if (_layer == TvPlayerLayer.transport &&
        _transportFocus != 'bar' &&
        (!transportButtons.contains(_transportFocus) ||
            !isTransportEnabled(_transportFocus))) {
      _transportFocus = 'play';
    }
    if (old.paused != _snap.paused) {
      _armBackToLive();
      _onPausedChanged();
    }
    if (!old.completed && _snap.completed) _onCompleted();
    if (old.completed && !_snap.completed && _layer != TvPlayerLayer.panel) {
      _arm(); // en el final no caduca nada; al seguir, sí
    }
    _relocatePanelFocus(old, focusedRow);
    _checkProgrammesAfterOpen();
    _notify();
  }

  /// Rehacer una lista de miles de canales cada segundo (el temporizador de
  /// apagado cambia el estado a ese ritmo) no sale gratis en una caja de TV.
  bool _panelDependsOn(PlayerSnapshot old) {
    if (panelKind != TvPanelKind.channels && panelKind != TvPanelKind.episodes) {
      return true;
    }
    return old.queueRevision != _snap.queueRevision ||
        old.queueLength != _snap.queueLength ||
        old.queueIndex != _snap.queueIndex ||
        old.itemId != _snap.itemId ||
        old.previousChannelIndex != _snap.previousChannelIndex ||
        old.isFavorite != _snap.isFavorite;
  }

  String? get _focusedRowId {
    final rows = _panelData?.rows;
    if (_layer != TvPlayerLayer.panel || _panels.isEmpty || rows == null) {
      return null;
    }
    final i = _panels.last.index;
    return i >= 0 && i < rows.length ? rows[i].id : null;
  }

  /// La lista cambió bajo el foco: que siga en su fila ([focusedRow]), aunque
  /// ahora tenga otras delante («Último canal» al hacer zapping con la lista
  /// abierta). Si cambiaron las pistas, a la activa.
  void _relocatePanelFocus(PlayerSnapshot old, String? focusedRow) {
    if (_layer != TvPlayerLayer.panel || _panels.isEmpty) return;
    final level = _panels.last;
    final p = panel!;
    if (listEquals(old.audioTracks, _snap.audioTracks) &&
        listEquals(old.subtitleTracks, _snap.subtitleTracks) &&
        level.index < p.rows.length) {
      if (level.index < 0) return; // selector sin filas con foco
      final row = p.rows.indexWhere((r) => r.id == focusedRow);
      if (row >= 0) {
        level.index = row;
        return;
      }
      if (p.rows[level.index].focusable) return;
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
    if (_layer == TvPlayerLayer.transport) {
      // La barra que abrió el final del anterior no pinta nada en este.
      if (_openedAtEnd) _setLayer(TvPlayerLayer.none);
      if (!expected) _transportFocus = 'play';
      _arm();
    }
    _openedAtEnd = false;
    _endDoubtAt = null;
    if (_snap.isEpisode && !expected && old.itemId.isNotEmpty) {
      _autoEpisodes++;
      final last = _lastKeyAt;
      final idle = last != null && _now().difference(last) >= stillThereAfter;
      // Recibiendo de un teléfono lo pregunta el casting, en los dos aparatos.
      if (settings.stillThere &&
          _snap.canExitAtEnd &&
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
    // Con el velo o el error encima el motor también anuncia «parado»: no es una
    // pausa que enseñar.
    if (delegate.phase != PlayerPhase.ready) return;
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

  /// Dónde acabó cerca del final sin llegar a él ([VodEnd.doubtful]).
  Duration? _endDoubtAt;

  void _onCompleted() {
    if (_snap.isLive || _inBackground) return;
    final p = delegate.progress.value;
    // Un corte de red también se anuncia como «terminado»: solo cuenta el final
    // de verdad.
    // Cerca del final sin llegar a él, el reproductor lo comprueba reabriendo
    // en ese punto: mientras, ni se sale ni se abre nada. Si vuelve a acabar
    // ahí, era el final.
    final end = p.duration > Duration.zero
        ? VodRecovery.endOf(p.position, p.duration)
        : VodEnd.cut;
    final before = _endDoubtAt;
    final confirmed = end == VodEnd.doubtful &&
        before != null &&
        (p.position - before).abs() <= const Duration(seconds: 5);
    if (end == VodEnd.doubtful && !confirmed) {
      _endDoubtAt = p.position;
      _exitTimer?.cancel();
      return;
    }
    final atEnd = end == VodEnd.real || confirmed;
    final stay = _sleepAtEnd || _snap.hasNextEpisode || !atEnd || !_snap.canExitAtEnd;
    if (_sleepAtEnd) {
      _sleepAtEnd = false;
      showToast(loc.rep_toast_sleep_done);
    }
    _exitTimer?.cancel();
    if (willAutoAdvance && _snap.hasNextEpisode) {
      // El motor anuncia el final justo antes de pasar al siguiente: abrir aquí
      // la barra la dejaría puesta, con el foco en «Siguiente», sobre el nuevo.
      _exitTimer = Timer(autoAdvanceGrace, () {
        if (_snap.completed) _openAtEnd();
      });
      return;
    }
    if (stay) {
      _openAtEnd();
      return;
    }
    _exitTimer = Timer(exitAtEndDelay, delegate.exit);
  }

  void _openAtEnd() {
    _setLayer(TvPlayerLayer.transport);
    _transportFocus = _snap.hasNextEpisode ? 'next' : 'play';
    _openedAtEnd = true;
    _hideTimer?.cancel();
    _notify();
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
    delegate.liveShift.removeListener(_onShift);
    _shiftTimer?.cancel();
    for (final t in [
      _seekTimer, _landingTimer, _skipIntroTimer, _zapTimer, _programmeTimer,
      _numberTimer, _toastTimer, _hideTimer, _pauseInfoTimer, _dimTimer,
      _exitTimer, _holdTimer, _backHoldTimer, _backToLiveTimer,
      _exitConfirmTimer, _epgAfterOpenTimer, _epgSettleTimer,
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
