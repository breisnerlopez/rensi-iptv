import 'dart:async';
import 'dart:io' show File;
import 'dart:math' as math;
import 'package:rensi_iptv/playback/timeshift/live_shift_host.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift_session.dart';
import 'package:rensi_iptv/playback/live_start.dart';
import 'package:rensi_iptv/playback/live_buffer.dart';
import 'package:rensi_iptv/playback/vod_cache.dart';
import 'package:rensi_iptv/diagnostics/provider_response.dart';
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';
import 'package:rensi_iptv/repositories/prefs/respuesta_prefs.dart';
import 'package:rensi_iptv/repositories/prefs/bufer_prefs.dart';
import 'package:rensi_iptv/playback/live_audio_choice.dart';
import 'package:rensi_iptv/playback/live_audio_rescue.dart';
import 'package:rensi_iptv/diagnostics/live_events.dart';
import 'package:rensi_iptv/diagnostics/live_open_trace.dart';
import 'package:rensi_iptv/qa/qa_mode.dart';
import 'package:rensi_iptv/repositories/prefs/qa_prefs.dart';
import 'package:rensi_iptv/services/playlist_problem.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/channel_number_buffer.dart';
import 'package:rensi_iptv/services/download_service.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/screens/downloads/play_download.dart'
    show offlinePlaylistId;
import 'package:rensi_iptv/services/dvr/recording_gate.dart';
import 'package:rensi_iptv/services/dvr/recording_switch.dart';
import 'package:rensi_iptv/widgets/recording/recording_bridge.dart';
import 'package:rensi_iptv/widgets/recording/recording_switch_dialog.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/pip_service.dart';
import 'package:rensi_iptv/services/sleep_timer_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/repositories/favorites_repository.dart';
import 'package:rensi_iptv/utils/channel_order.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';
import 'package:rensi_iptv/utils/resume_position.dart';
import 'package:rensi_iptv/utils/recording_text.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_recording_mark.dart';
import 'package:rensi_iptv/widgets/player/opening_status.dart';
import 'package:rensi_iptv/widgets/channel_number_overlay.dart';
import 'package:rensi_iptv/input/player_remote_actions.dart';
import 'package:rensi_iptv/widgets/player/controls/media_kit_controls_delegate.dart';
import 'package:rensi_iptv/widgets/player/controls/player_controls_delegate.dart' show PlayerPhase;
import 'package:rensi_iptv/widgets/player/controls/player_links.dart';
import 'package:rensi_iptv/widgets/player/controls/subtitle_lift.dart';
import 'package:rensi_iptv/services/cinema/cinema_session.dart';
import 'package:rensi_iptv/services/cinema/engine_features.dart';
import 'package:rensi_iptv/services/subtitles/subtitle_choice.dart';
import 'package:rensi_iptv/playback/interlaced_copy.dart';
import 'package:rensi_iptv/playback/live_cadence.dart';
import 'package:rensi_iptv/playback/mpv_plane_controller.dart';
import 'package:rensi_iptv/playback/open/open_failure.dart';
import 'package:rensi_iptv/playback/open/vod_recovery.dart';
import 'package:rensi_iptv/playback/open/quick_open.dart';
import 'package:rensi_iptv/playback/plane_fallback.dart';
import 'package:rensi_iptv/playback/plane_hookup.dart';
import 'package:rensi_iptv/playback/software_trial.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart'
    show VideoDecoderMode;
import 'package:rensi_iptv/playback/plane_view.dart';
import 'package:rensi_iptv/playback/unreadable_subtitles.dart';
import 'package:rensi_iptv/playback/video_surface_setting_tile.dart'
    show planeFallbackMessage;
import 'package:rensi_iptv/playback/video_surface_strategy.dart'
    show PlaneEngine, VideoSurfaceMode, loadVideoSurfaceMode;
import 'package:rensi_iptv/widgets/player/controls/tv_panels.dart' show TvPanelKind;
import 'package:rensi_iptv/widgets/player/controls/tv_player_controller.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_player_controls.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_player_parts.dart' show TvKeyText;
import 'package:rensi_iptv/widgets/player/player_category_gate.dart';
import 'package:rensi_iptv/design/components/overlays.dart'
    show RensiToast, showRensiDialog, RensiDialogAction;
import 'package:rensi_iptv/widgets/player/private_content.dart';
import 'package:rensi_iptv/design/rensi_icons.dart';
import 'package:rensi_iptv/design/rensi_tokens.dart';
import 'package:rensi_iptv/design/rensi_typography.dart';
import 'package:rensi_iptv/widgets/player/player_focus_guard.dart';
import 'package:rensi_iptv/widgets/player/player_result.dart';
import 'package:rensi_iptv/widgets/player-buttons/video_info_widget.dart';
import 'package:rensi_iptv/widgets/player-buttons/video_next_episode_widget.dart';
import 'package:rensi_iptv/widgets/player/mobile/touch_chrome.dart';
import 'package:rensi_iptv/widgets/player-buttons/video_settings_widget.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/widgets/tv/focus_highlight.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/controllers/cast_sender_controller.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/services/cast/cast_player_bridge.dart';
import 'package:rensi_iptv/services/cast/cast_protocol.dart';
import 'package:rensi_iptv/services/tmdb_cast_resolver.dart';
import 'package:rensi_iptv/utils/pre_buffer_monitor.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/utils/pre_buffer_verdict.dart';
import 'package:rensi_iptv/services/mpv_properties.dart';
import 'package:rensi_iptv/services/video_decoder_service.dart';
import 'package:rensi_iptv/services/video_decoder_session.dart';
import 'package:rensi_iptv/utils/resume_link.dart';
import 'package:rensi_iptv/widgets/pre_buffer_warning.dart';
import 'package:rensi_iptv/widgets/tv/tv_overlay_actions.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/widgets/cast/cast_flow.dart';
import 'package:rensi_iptv/widgets/cast/cast_mini_controller.dart';
import 'package:rensi_iptv/widgets/cast/pause_info_panel.dart';
import 'package:rensi_iptv/utils/get_playlist_type.dart';
import 'package:rensi_iptv/utils/subtitle_configuration.dart';
import 'package:rensi_iptv/utils/connectivity_helper.dart';
import 'package:rensi_iptv/widgets/video_widget.dart';
import 'package:audio_service/audio_service.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState;
import 'package:media_kit_video/media_kit_video.dart';
import '../../models/content_type.dart';
import 'package:rensi_iptv/services/live/live_recents.dart';
import 'package:rensi_iptv/services/live/live_rules.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';
import '../../services/player_state.dart';
import '../../services/service_locator.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/series_response.dart';
import 'package:rensi_iptv/utils/build_media_url.dart';
import '../../utils/audio_handler.dart';
import '../utils/player_error_handler.dart';
import 'package:rensi_iptv/utils/app_themes.dart';

class PlayerWidget extends StatefulWidget {
  /// El plazo de la pausa del usuario con la app detrás, en las pruebas.
  @visibleForTesting
  static Duration? debugUserPauseGrace;

  final ContentItem contentItem;
  final double? aspectRatio;
  final bool showControls;
  final bool showInfo;
  final VoidCallback? onFullscreen;
  final List<ContentItem>? queue;

  /// Metadatos TMDb (sinopsis + reparto) que el MÓVIL resolvió y envió con el
  /// LOAD de casting. Solo lo rellena el host receptor de la TV
  /// (tv_receiver_host) con lo que llegó en el LOAD; el panel de pausa los
  /// muestra en vez de llamar a TMDb (la TV no tiene clave). Null en la
  /// reproducción normal → comportamiento de siempre.
  final CastMeta? castMeta;

  /// Posición (ms) desde la que empezar el ítem actual, cuando la decide QUIEN
  /// monta el player: 0 es «desde el principio», aunque haya historial. Es
  /// AUTORITATIVO: se usa TAL CUAL, sin compararlo con el historial local.
  /// Null → resume normal (solo historial). Ver _resumeMsFor.
  final int? startPositionMs;

  /// Feature H — providerId (id de playlist Xtream del móvil) para guardar en la
  /// fila de historial cuando este player es el receptor de un cast STANDALONE.
  /// Solo lo rellena tv_receiver_host con el `pid` del LOAD; junto al
  /// `containerExtension` del ContentItem alimenta las columnas homónimas de la
  /// fila `__cast__` que necesita el replay standalone (fase 4). Null en toda
  /// reproducción no-standalone → la fila conserva ambas columnas en null, igual
  /// que siempre.
  final String? standaloneProviderId;

  /// Este reproductor muestra lo que envió un móvil: sin serie ni favoritos
  /// locales, y sin cerrarse solo al acabar. No se deduce de ningún otro campo:
  /// todo montaje del receptor debe pasarlo (tv_receiver_host, tv_receiver_home
  /// y, en casting v2, `defaultCastPlayer` de player_widget_cast_port).
  final bool castReceiver;

  /// No preguntar si se envía a la TV: se acaba de decidir verlo aquí.
  final bool skipCastGate;

  /// Una vez por final: terminó el último de la cola, se cortó o falló, o el
  /// usuario salió. Tras un corte el reproductor sigue abierto; si la
  /// reproducción se recupera, puede volver a llamarse.
  final ValueChanged<PlayerResult>? onFinished;

  const PlayerWidget({
    super.key,
    required this.contentItem,
    this.aspectRatio,
    this.showControls = true,
    this.showInfo = false,
    this.onFullscreen,
    this.queue,
    this.castMeta,
    this.startPositionMs,
    this.standaloneProviderId,
    this.castReceiver = false,
    this.skipCastGate = false,
    this.onFinished,
  });

  @override
  State<PlayerWidget> createState() => _PlayerWidgetState();
}

class _PlayerWidgetState extends State<PlayerWidget>
    with WidgetsBindingObserver {
  late StreamSubscription videoTrackSubscription;
  late StreamSubscription audioTrackSubscription;
  late StreamSubscription subtitleTrackSubscription;
  StreamSubscription? _externalSubUriSubscription;
  StreamSubscription? _externalSubDataSubscription;
  StreamSubscription? _playbackSpeedSubscription;
  StreamSubscription? _castPlayPauseSubscription;
  StreamSubscription<bool>? _pauseSubscription;
  StreamSubscription? _castSetVolumeSubscription;
  StreamSubscription? _castSeekSubscription;
  Duration? _seekPos;
  Duration? _seekDur;
  Timer? _seekHideTimer;
  // Seek acumulado + acelerado (mando de TV). Pulsaciones consecutivas en la
  // misma dirección crecen el paso (15s → 1min → 3min → 5min) y ACUMULAN sobre
  // un objetivo pendiente; el seek real se hace UNA sola vez ~350ms tras la
  // última pulsación (patrón de _changeChannel) para no re-bufferizar en cada
  // paso, y se reanuda con play() para no quedar en el spinner de carga.
  Duration? _pendingSeekTarget;
  Timer? _seekCommitTimer;
  Timer? _seekGraceTimer;
  int _seekStreak = 0; // nivel de escalado del paso (0..._maxSeekLevel)
  // Escalado del paso de seek THROTTLEADO POR TIEMPO: un KeyRepeat rápido no debe
  // disparar la racha a su tope en unas pocas décimas (antes cada evento subía el
  // paso → mantener la flecha saltaba a 5min y se pasaba del final). Se sube como
  // mucho un nivel cada ~750ms de mantener pulsado.
  DateTime? _lastSeekEscalationAt;
  static const int _maxSeekLevel = 2;
  static const Duration _seekEscalateEvery = Duration(milliseconds: 750);
  bool _seekForward = true;
  bool _seekWasPlaying = true;
  bool _seekInProgress = false; // ventana de gracia del re-buffer tras el seek
  DateTime? _lastSeekPressAt;
  // Rich pause panel (TV only): while paused, show title + synopsis + cast.
  bool _showPausePanel = false;
  // "Siguiente episodio" prompt (phone only): shown over the player in the last
  // ~30s of a SERIES episode that has a next in the queue — a Netflix-style
  // early manual skip. media_kit still auto-advances at EOF; this only offers to
  // jump sooner. Reset per episode; [_nextEpisodePromptDismissed] suppresses it
  // for the current episode once the user dismisses (or acts on) it.
  bool _showNextEpisodePrompt = false;
  bool _nextEpisodePromptDismissed = false;
  // Nullable (not `late`): they're assigned inside the async _initializePlayer,
  // so a fast BACK before init finishes must not crash dispose().
  StreamSubscription? contentItemIndexChangedSubscription;
  StreamSubscription? _connectivitySubscription;

  late Player _player;
  VideoController? _videoController;
  VideoDecoderSession? _decoder; // null fuera de Android

  // Plano de vídeo de la TV (lib/playback, desactivado de fábrica). Con [_plane]
  // no hay [_videoController] ni [_decoder]: escriben las mismas propiedades.
  MpvPlaneController? _plane;
  final ValueNotifier<double> _planeSubtitleLift = ValueNotifier(0);
  Future<void> _tuning = Future.value();

  // Al reabrir por subtítulos de imagen, la pista EXACTA que se acababa de
  // elegir: la preferencia guardada solo distingue idiomas.
  ({String content, SubtitleTrack track})? _keepSubtitle;

  /// Título por el que se dejó el plano. Con el siguiente se vuelve a él.
  ({
    String content,
    PlaneLoss loss,
  })? _planeLost;
  String? _imageSubsNoticeFor; // título del que ya se avisó
  late WatchHistoryService watchHistoryService;
  final MyAudioHandler _audioHandler = getIt<MyAudioHandler>();
  final AppDatabase _database = getIt<AppDatabase>();
  List<ContentItem>? _queue;
  late ContentItem contentItem;
  final PlayerErrorHandler _errorHandler = PlayerErrorHandler();

  // Feature A — self-heal a stale container extension. Providers re-encode
  // titles (e.g. mkv→mp4); the cached extension then resolves to an HTML error
  // page and libmpv reports "failed to recognize file format". Try alternate
  // extensions, capped, and persist the winner so the cost is paid once.
  final Set<String> _triedExtensions = {};
  int _extHealAttempts = 0;
  static const int _maxExtHealAttempts = 2;
  String? _pendingHealExtension; // the extension a trial is currently testing
  String? _healContentId; // id whose heal state _tried/_attempts belong to

  bool isLoading = true;
  bool hasError = false;
  String errorMessage = '';

  /// No había red cuando falló.
  bool _offline = false;

  /// Lo que contestó el proveedor en vez del vídeo, si se sabe.
  ProviderResponse? _response;

  /// Ya se preguntó al proveedor por este fallo (una vez basta).
  bool _diagnosed = false;

  void _noteResponse(ProviderResponse? response) {
    if (response == null || !mounted || _playerDisposed) return;
    _response = response;
    setState(() {});
  }

  /// El proveedor ha contestado otra cosa en vez del canal y se sigue
  /// probando: eso es lo que hay que leer, no «Preparando…» ni «El servidor
  /// está tardando», que lo taparían.
  bool get _providerNotice =>
      _response != null &&
      !hasError &&
      contentItem.contentType == ContentType.liveStream;

  /// Hay algo del proveedor que decir (esperando o ya en la pantalla de
  /// error): ningún cartel de apertura se pone delante.
  bool get _providerSpeaks => _response != null && (_providerNotice || hasError);

  void _forgetResponse() {
    final shown = _response != null;
    _response = null;
    _diagnosed = false;
    // Lo que contestó antes ya no vale para lo que se abra ahora.
    ProviderResponses.instance.forget(contentItem.url);
    // El aviso estaba pintado: se quita ya, no cuando toque repintar.
    if (shown && mounted && !_playerDisposed) setState(() {});
  }

  /// La última respuesta apuntada de lo que se está viendo, si es de ahora.
  ProviderResponse? _freshResponse() {
    final r = ProviderResponses.instance.of(contentItem.url) ?? _response;
    if (r == null) return null;
    final age = DateTime.now().difference(r.at);
    return age < const Duration(minutes: 2) ? r : null;
  }

  /// Qué pasa, dicho claro, y lo que dice el proveedor en una o dos líneas.
  String _responseDetail(BuildContext context, ProviderResponse r) {
    final loc = context.loc;
    final String what;
    if (r.status == 401 || r.status == 403) {
      what = loc.res_refused;
    } else if (r.status == 404 || r.status == 410) {
      what = loc.res_missing;
    } else if (r.status >= 500) {
      what = loc.res_server_fails(r.status);
    } else if (r.kind == ResponseKind.empty) {
      what = r.live ? loc.res_empty_live : loc.res_empty;
    } else {
      what = loc.res_not_serving(
          r.status,
          switch (r.kind) {
            ResponseKind.web => loc.res_kind_web,
            ResponseKind.json => loc.res_kind_json,
            ResponseKind.empty => loc.res_kind_empty,
            ResponseKind.text || ResponseKind.list => loc.res_kind_text,
            ResponseKind.binary || ResponseKind.video => loc.res_kind_binary,
          });
    }
    final said = r.kind == ResponseKind.binary || r.kind == ResponseKind.video
        ? ''
        : r.text;
    if (said.isEmpty) return what;
    final short = said.length <= 160 ? said : '${said.substring(0, 159)}…';
    return '$what\n${loc.res_says(short)}';
  }

  /// Con el error ya en pantalla y el motor parado: UNA pregunta al proveedor
  /// para poder decir qué contesta. Si ya se sabe (lo vio el relevo, o ya se
  /// preguntó), ninguna.
  Future<void> _diagnose(String message) async {
    if (_diagnosed) return;
    _diagnosed = true;
    final known = _freshResponse();
    if (known != null) return _noteResponse(known);
    // Ya se le preguntó en esta tanda y no contestó: no se insiste.
    if (_asked) return;
    _asked = true;
    if (!message.contains('Failed to open') &&
        !message.toLowerCase().contains('recognize')) {
      return;
    }
    final key = PlayerLinks.recallKey(contentItem);
    if (_stopping case final stopping?) {
      await stopping.timeout(const Duration(seconds: 3), onTimeout: () {});
    }
    if (!mounted || _playerDisposed || !hasError) return;
    await _askFailure();
    if (!mounted ||
        _playerDisposed ||
        !hasError ||
        PlayerLinks.recallKey(contentItem) != key) {
      return;
    }
    _noteResponse(ProviderResponses.instance.of(contentItem.url));
  }

  /// Un canal que no abre porque el proveedor contesta otra cosa (una página,
  /// un 5xx, nada): no es un rechazo ni un «no existe». Se dice lo que pasa y
  /// se sigue probando, sin que haya que cambiar de canal. Lo demás, a la
  /// pantalla de error de siempre.
  Future<void> _liveFailed(String message) {
    // Otro error mientras se pregunta: es el mismo fallo, una sola respuesta.
    return _liveFailing ??=
        _liveFailedOnce(message).whenComplete(() => _liveFailing = null);
  }

  Future<void>? _liveFailing;

  Future<void> _liveFailedOnce(String message) async {
    final key = PlayerLinks.recallKey(contentItem);
    var r = _freshResponse();
    if (r == null && !_diagnosed) {
      _diagnosed = true;
      await _askFailure();
      r = _freshResponse();
    }
    if (!mounted ||
        _playerDisposed ||
        hasError ||
        _waiting ||
        PlayerLinks.recallKey(contentItem) != key) {
      return;
    }
    if (r != null && r.temporary) {
      _response = r;
      _startWaiting();
      return;
    }
    _showPlaybackError(message);
  }

  /// Lo que se le dice a quien mira. mpv habla en inglés y para programadores;
  /// su frase queda en el registro.
  String _errorDetail(BuildContext context) {
    final loc = context.loc;
    // Los avisos propios se enseñan tal cual.
    if ([
      '',
      loc.dec_blocked,
      loc.son_plane_failed,
      loc.son_texture_blocked,
      loc.vivo_cut_short,
    ].contains(errorMessage)) {
      return errorMessage;
    }
    if (_offline) return loc.dat_offline;
    if (_response case final r?) return _responseDetail(context, r);
    return errorMessage.contains('Failed to open')
        ? loc.dat_play_unreachable
        : loc.dat_play_unreadable;
  }
  bool _wasDisconnected = false;
  bool _isFirstCheck = true;
  int _currentItemIndex = 0;
  bool _showChannelList = false;
  // Stream IDs of favourited channels, so the player's channel list can show
  // favourites first. Refreshed each time the list is opened.
  Set<String> _favoriteChannelIds = {};
  // [PlayerLinks.recallKey] (not raw index) of the channel we were on before
  // the current one, for a quick "last channel" recall. Tracked by identity so
  // a queue/category change can't make it resolve to the wrong channel.
  String? _previousChannelKey;

  /// Un canal que no abre: a los 10 s se vuelve al anterior, una sola vez.
  Timer? _failedChannelTimer;
  bool _wentBack = false;

  /// El último canal que llegó a verse. Si luego se corta (red, proveedor), se
  /// queda en él: no es que no abra.
  String? _watchedChannelKey;
  String? _tickChannelKey;

  /// El de la sesión pasada, para que «último canal» sirva desde el principio.
  Future<void> _recallPreviousChannel() async {
    final playlistId = AppState.currentPlaylist?.id;
    if (playlistId == null) return;
    try {
      final key = await LiveRecents.previous(playlistId,
          current: LiveRules.keyOf(contentItem));
      final item = _queue
          ?.where((i) =>
              LiveRules.keyOf(i) == key &&
              (PlayerLinks.keyOf(i).$1 ?? playlistId) == playlistId)
          .firstOrNull;
      if (!mounted || item == null) return;
      _previousChannelKey ??= PlayerLinks.recallKey(item);
      _tvDelegate?.refresh();
    } catch (_) {
      // Sin canal anterior: se irá sabiendo al cambiar.
    }
  }

  static bool get _appHidden => switch (WidgetsBinding.instance.lifecycleState) {
        AppLifecycleState.paused ||
        AppLifecycleState.hidden ||
        AppLifecycleState.detached =>
          true,
        _ => false,
      };

  void _backFromFailedChannel() {
    _failedChannelTimer?.cancel();
    final failed = PlayerLinks.recallKey(contentItem);
    if (contentItem.contentType != ContentType.liveStream ||
        _previousChannelKey == null ||
        _previousChannelKey == failed ||
        _watchedChannelKey == failed ||
        _wentBack) {
      return;
    }
    if (_tvHidden) return;
    bool waiting() =>
        // Sin nadie delante no se pide otro canal: queda el error.
        !_tvHidden &&
        !_appHidden &&
        mounted &&
        hasError &&
        PlayerLinks.recallKey(contentItem) == failed;
    _failedChannelTimer = Timer(const Duration(seconds: 10), () async {
      // Sin red tampoco abriría el otro. Se mira ahora: pudo irse después.
      if (!waiting() || _offline || await isDeviceOffline()) return;
      if (!waiting()) return;
      final to = (PlayerState.queue ?? _queue)
              ?.indexWhere((i) => PlayerLinks.recallKey(i) == _previousChannelKey) ??
          -1;
      if (to < 0) return;
      _wentBack = true;
      EventBus().emit('player_content_item_index_changed', to);
    });
  }
  Timer? _watchHistoryTimer;
  // PERF: throttle del bookkeeping que ASIGNA (Media + Timer del debounce) en el
  // listener de posición, para no presionar el GC en cada tick (varios Hz).
  DateTime? _lastResumeSync;
  // Safety net for hard kills that never reach didChangeAppLifecycleState at
  // all (some OEM/OOM kills tear the process down without going through the
  // normal Flutter lifecycle callbacks): flush the resume position on a fixed
  // cadence instead of relying solely on _watchHistoryTimer above, which is a
  // pure debounce — during uninterrupted playback every new position tick
  // re-arms it before its 5s elapse, so in practice it only ever fires once
  // ticks stop (pause/stall), never mid-play.
  Timer? _periodicHistoryTimer;
  // Reentrancy guard for _saveWatchHistory: inactive→paused fire back-to-back
  // on a normal backgrounding, and the periodic timer can overlap a
  // lifecycle-triggered flush. _pendingWatchDuration is only nulled out AFTER
  // the DB await completes, so two concurrent calls could both read it
  // non-null before either finishes → double saveWatchHistory +
  // markWatchedAndMaybeDelete + history_changed. This flag stops a second
  // call from ever starting while one is in flight (a later, non-concurrent
  // call still no-ops on its own via the null pendingWatchDuration).
  bool _savingHistory = false;
  Duration? _pendingWatchDuration;
  Duration? _pendingTotalDuration;
  // Última posición REAL observada (>0), NUNCA anulada. _pendingWatchDuration se
  // pone a null tras cada guardado de historial, así que si una caída de red
  // resetea la posición del player a 0 justo después de un guardado, el reopen
  // no tendría ancla y reiniciaría desde el principio. Este campo la conserva
  // como red de seguridad para el resume del reopen.
  Duration? _lastGoodPosition;
  final FocusNode _remoteFocusNode = FocusNode(debugLabel: 'PlayerRemote');
  // Focus target for the "Siguiente episodio" button inside the TV pause panel.
  // The panel normally keeps focus on [_remoteFocusNode] (so OK resumes); D-pad
  // DOWN hands focus here to reveal the ring, and UP/BACK returns it.
  final FocusNode _nextEpisodeFocusNode =
      FocusNode(debugLabel: 'PlayerNextEpisode');
  // OK/center long-press → open player options (audio/subtitles). Short press
  // stays play/pause. This is the universal remote route to those panels.
  Timer? _okHoldTimer;
  bool _okHoldFired = false;
  bool _okDownStarted = false;
  // Transient TV hint teaching the long-press-OK gesture (shown a few times).
  bool _showOkHint = false;
  Timer? _okHintTimer;
  StreamSubscription<int?>? _pipWidthSubscription;
  StreamSubscription<int?>? _pipHeightSubscription;
  int? _lastVideoWidth;
  int? _lastVideoHeight;
  StreamSubscription<void>? _sleepTimerSubscription;
  final ChannelNumberBuffer _channelBuffer = ChannelNumberBuffer();
  StreamSubscription<int>? _channelBufferSubscription;
  // Overlay toggle subscriptions — previously leaked (never cancelled).
  StreamSubscription<bool>? _toggleChannelListSub;
  StreamSubscription<bool>? _toggleVideoInfoSub;
  StreamSubscription<bool>? _toggleVideoSettingsSub;
  // Keep the screen awake while playing.
  StreamSubscription<bool>? _playingSubscription;
  // Live-stream stall watchdog.
  StreamSubscription<bool>? _bufferingSubscription;
  Timer? _stallTimer;
  // Watchdog de AVANCE de posición en vivo (hallazgo de QA). En un corte de red
  // que excede el readahead (~15s), `_player.state.position` NO sigue avanzando:
  // se RESETEA a 0 y ahí se queda con `playing=true`, sin recuperación cuando la
  // red vuelve. El `_stallTimer` de arriba nunca dispara porque lo arma la señal
  // `buffering`, que `cache-pause=no` suprime. Este watchdog es INDEPENDIENTE de
  // esa señal: mira solo si la posición avanza y, si lleva >20s sin avanzar en
  // vivo, reabre el stream (que reabre en el borde en vivo, ya es seguro).
  Timer? _liveWatchdogTimer;
  int _lastLivePosMs = -1;
  DateTime? _lastLiveAdvanceAt;
  // Guarda de reentrada de _reopenCurrent(): todos sus llamadores (stall-timer,
  // error-handler, conectividad, retry y este watchdog) pueden solaparse; sin
  // esto dos `_player.open()` concurrentes compiten sobre el mismo player.
  bool _reopenInProgress = false;

  /// El título no se pudo abrir y nada ha avanzado desde entonces. Si la lista
  /// nativa salta ahora al siguiente, es por el fallo y no por haber terminado.
  bool _openFailed = false;

  /// El usuario pidió cambiar de título: ese salto siempre vale.
  bool _jumpRequested = false;
  StreamSubscription<void>? _jumpRequestedSub;

  /// Título retenido tras ese salto: el motor está parado y sus avisos no
  /// cuentan hasta la próxima apertura (ver [_holdRefused]).
  bool _held = false;
  Duration? _heldStart;

  /// La parada de ese salto, mientras dura. Reabrir antes de que acabe dejaría
  /// que su final parase lo recién abierto.
  Future<void>? _stopping;
  static const _stopLimit = Duration(seconds: 10);

  /// Esperas en curso a que el motor atienda a este reproductor, y cuántas de
  /// ellas han pasado ya de [_closeLimit] (entonces se dice).
  int _engineWaits = 0;
  int _engineLate = 0;

  /// Se pulsó «Reintentar» con el motor sin atender: se dice por qué no pasa
  /// nada (con «Reiniciar la app») y se reintenta en cuanto atienda.
  bool _engineAsked = false;

  /// Lo que ocupaba el motor al avisar era el cierre del reproductor anterior.
  bool _lateIsClose = false;
  static const _closeLimit = Duration(seconds: 10);

  /// Vuelve cuando el motor puede atender a este reproductor. media_kit lleva
  /// una sola cola para todos los del proceso: mientras el anterior no acaba de
  /// cerrarse (mpv puede tardar en soltar la conexión, o no contestar), crear,
  /// abrir o ajustar este se queda esperando detrás, y el plazo de `open()`
  /// vencería sin que el proveedor haya fallado. Aquí se espera en esa misma
  /// cola, sin saltársela; pasado [_closeLimit] se avisa y se sigue esperando.
  /// Falso si entretanto se salió.
  Future<bool> _engineFree() async {
    if (!PlayerState.waitsForEngine || !NativePlayer.lock.locked) return true;
    final clock = Stopwatch()..start();
    // Sin un cierre pendiente, quien ocupa la cola es este mismo (se está
    // creando) u otra orden: ni se dice ni se apunta como cierre.
    var closing = PlayerState.closingPrevious;
    void trace(String state) {
      final what = closing ? 'cierre lento' : 'motor ocupado';
      debugPrint('RENSI_CIERRE $what ms=${clock.elapsedMilliseconds}'
          ' estado=$state');
      LiveEvents.instance.note(what,
          {'ms': clock.elapsedMilliseconds, if (state != 'libre') 'sigue': 1});
    }

    final free = NativePlayer.lock.synchronized(() {});
    _engineWaits++;
    try {
      final inTime = await free
          .then((_) => true)
          .timeout(_closeLimit, onTimeout: () => false);
      if (!inTime) {
        // El anterior pudo empezar a cerrarse con este ya esperando.
        closing = closing || PlayerState.closingPrevious;
        trace('esperando');
        _engineLate++;
        _lateIsClose = closing;
        if (mounted) setState(() {});
        try {
          await free;
        } finally {
          _engineLate--;
          if (mounted) setState(() {});
        }
      }
    } finally {
      _engineWaits--;
      if (_engineWaits == 0 && _engineAsked) {
        // Pidieron reintentar mientras tanto: ahora sí hay a quién pedírselo.
        _engineAsked = false;
        if (mounted && !_playerDisposed && hasError) {
          scheduleMicrotask(() {
            if (mounted && !_playerDisposed && hasError) _retryPlayback();
          });
        }
      }
    }
    if (clock.elapsedMilliseconds >= 1000) trace('libre');
    return mounted && !_playerDisposed;
  }

  // Experimental DVR (record-while-watching): only surfaced on a live channel
  // when the developer flag is on. _recording tracks an in-flight dump.
  bool _dvrEnabled = false;
  bool _recording = false;

  /// Retroceso en directo de este reproductor (lib/playback/timeshift).
  LiveShiftHost? _shift;
  // In-flight guard so a double-tap can't launch two concurrent start/stop
  // calls (which would race the post-await _recording flip and orphan a file).
  bool _dvrBusy = false;
  // Guard against disposing the native player twice (lifecycle + dispose()).
  bool _playerDisposed = false;

  // BACK-para-salir con confirmación (Fix #10a): un primer BACK (sin overlays
  // abiertos) muestra un aviso breve; solo un segundo BACK dentro de ~3s sale de
  // verdad. Evita salidas accidentales de la reproducción con el mando.
  bool _backExitArmed = false;
  Timer? _backExitTimer;

  /// El aviso de la primera pulsación: se va con el reproductor.
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _exitHint;
  // Debounce channel surfing (holding channel up/down) so we reopen the stream
  // once the user stops, not on every key repeat.
  int? _pendingChannelIndex;
  Timer? _channelDebounceTimer;

  // --- Controles de TV (lib/widgets/player/controls) ---
  // Solo existen a 3 m (TV o navegación con cruceta): con ellos, todas las
  // teclas y las barras son de esa capa. Null en móvil → controles táctiles.
  MediaKitControlsDelegate? _tvDelegate;
  TvPlayerController? _tvControls;
  VoidCallback? _detachRemote;
  bool _tvWantsBack = false;
  bool _tvSubtitlesUp = false;
  bool _tvEngineReady = false; // el motor ya admite que se creen los controles
  bool _tvInBackground = false; // INICIO: en TV nada suena detrás del lanzador
  bool _tvResumeOnReturn = false;
  int _tvAwaitingPin = 0; // de vuelta, pero con el PIN de la app por dar
  bool get _tvHidden => _tvInBackground || _tvAwaitingPin > 0;
  bool _tvReopenOnReturn = false; // detrás quedó parado: no basta con `play`

  /// El usuario cargó un subtítulo propio (archivo, dirección o búsqueda): el
  /// aviso de pistas nuevas que provoca no debe volver a la preferencia.
  bool _externalSubtitle = false;

  bool get _isCastReceiver => widget.castReceiver;

  /// Final ya avisado con [PlayerWidget.onFinished]; null mientras se ve.
  PlayerEnd? _end;

  /// Hay una pregunta de control parental abierta por un cambio de canal.
  bool _askingCategory = false;

  PlayerResult _result(PlayerEnd end) => PlayerResult(
        end: end,
        item: contentItem,
        position: _lastGoodPosition ?? Duration.zero,
        duration: _player.state.duration,
      );

  void _finish(PlayerEnd end) {
    if (_end != null) return;
    _end = end;
    widget.onFinished?.call(_result(end));
  }

  void _popPlayer() {
    final nav = Navigator.of(context);
    if (!nav.canPop()) return;
    // Un valor tipado solo cabe en una ruta que lo espere.
    if (ModalRoute.of(context) is Route<PlayerResult>) {
      nav.pop(_result(_end ?? PlayerEnd.closedByUser));
    } else {
      nav.pop();
    }
  }

  // --- Casting (segunda pantalla) ---
  CastSenderController? _cast;
  bool _wasCasting = false;

  // Metadatos TMDb resueltos EN EL MÓVIL para adjuntarlos al LOAD de casting
  // (sinopsis + reparto para el panel de pausa de la TV, que no tiene clave
  // TMDb). Best-effort: si no resuelve a tiempo o no hay coincidencia, el LOAD va
  // sin meta y el panel degrada a solo-título (como hoy). Se resuelve UNA vez por
  // contenido (guardado por id); para series es el meta de la SERIE, que se
  // reutiliza en todos los episodios de la cola (auto-avance).
  CastMeta? _castMeta;
  String? _castMetaForId; // id de contenido al que pertenece _castMeta
  Future<CastMeta?>? _castMetaFuture;

  // Feature H (fix) — seriesId de la SERIE del episodio actual, resuelto por BD
  // para el CAST. Un ContentItem de episodio (Xtream) NO lleva seriesStream (lo
  // construyen series_screen/episode_screen sin él), así que sin esto el
  // `_castMedia.seriesId` viaja null → la fila `__cast__` de la TV queda sin
  // seriesId → el auto-avance standalone NUNCA arranca. Todos los episodios de la
  // cola comparten la misma serie, así que un solo id vale para toda la cola.
  String? _castSeriesId;
  String? _castSeriesIdForId; // id del episodio al que pertenece _castSeriesId

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _releaseOnPop();
    _createTvControls();
    // El provider de casting solo existe en la app real; en tests aislados que
    // montan el player sin él, no hacemos nada.
    try {
      final cast = context.read<CastSenderController>();
      if (!identical(cast, _cast)) {
        _cast?.removeListener(_onCastChanged);
        _cast = cast..addListener(_onCastChanged);
      }
    } catch (_) {/* sin CastSenderController en el árbol */}
  }

  /// Se llama con el motor ya preparado y se repite después: si la app tarda en
  /// saber que está en una TV, los controles aparecen en cuanto lo sabe.
  void _createTvControls() {
    if (!mounted || _tvControls != null || !_tvEngineReady) return;
    if (!ResponsiveHelper.isTenFoot(context)) return;
    if (ResponsiveHelper.isTelevisionDevice && !_isCastReceiver) {
      PlayerState.backgroundPlay = false;
    }
    _player.stream.playing.listen((playing) {
      // La apertura o el velo pueden arrancar cuando ya se pulsó INICIO.
      if (!playing || !_tvInBackground || _planeFailed) return;
      _tvResumeOnReturn = true;
      unawaited(_suspendTv(opening: true));
    });
    final delegate = _tvDelegate = MediaKitControlsDelegate(
      player: _player,
      content: () => contentItem,
      queue: () => PlayerState.queue ?? _queue,
      queueIndex: () => _currentItemIndex,
      previousChannelKey: () => _previousChannelKey,
      isSeeking: () => _seekInProgress || _pendingSeekTarget != null,
      onSeek: (target) {
        _pendingSeekTarget = target;
        _commitSeek(resume: _player.state.playing || _seekInProgress);
      },
      onReopen: _reopenCurrent,
      onExit: () {
        if (!mounted) return;
        // Ya saliendo (o con algo encima), otro `pop` cerraría lo de debajo.
        if (ModalRoute.of(context)?.isCurrent != true) return;
        _popPlayer();
      },
      currentPhase: () => hasError || _waitCard
          ? PlayerPhase.error
          : isLoading || _preBuffering || _stuckBuffering
              ? PlayerPhase.loading
              : PlayerPhase.ready,
      onStartNow: () {
        if (!_preBuffering) return;
        // La misma acción principal que el botón del aviso: reintentar solo si
        // el servidor no respondió.
        if (!_preBufferNoResponse) return _finishPreBuffer();
        _preBuffering = false;
        _retryPlayback();
      },
      onSubtitleStyleChanged: () {
        if (!mounted) return;
        setState(() {});
        // `SubtitleView` guarda el margen inicial: el nuevo hay que dárselo.
        liftSubtitles(context, PlayerState.subtitleConfiguration.padding,
            _tvSubtitlesUp ? 245 : 0);
      },
      canRecord: () => _canRecord,
      recordBlocked: () => _recordBlocked,
      recordSaving: () => DvrService.instance.saving.value,
      isRecording: () => _recording,
      recordingSince: () => DvrService.instance.since.value,
      shift: _shift,
      onToggleRecording: () =>
          _toggleRecording().whenComplete(() => _tvDelegate?.refresh()),
      isCastReceiver: _isCastReceiver,
    );
    _tvControls = TvPlayerController(delegate: delegate)
      ..addListener(_onTvControlsChanged);
    _detachRemote = PlayerRemoteActions.attach(_tvControls!);
  }

  void _onTvControlsChanged() {
    final tv = _tvControls;
    if (tv == null || !mounted) return;
    if (tv.raiseSubtitles != _tvSubtitlesUp) {
      _tvSubtitlesUp = tv.raiseSubtitles;
      liftSubtitles(context, PlayerState.subtitleConfiguration.padding,
          _tvSubtitlesUp ? 245 : 0); // por encima del velo inferior
      _planeSubtitleLift.value = _tvSubtitlesUp ? 245 : 0;
    }
    // Solo `canPop` depende de esto: reconstruir únicamente cuando cambia.
    if (tv.wantsBack != _tvWantsBack) {
      setState(() => _tvWantsBack = tv.wantsBack);
    }
  }

  /// Handoff de conexión: al empezar a castear se libera el stream local (evita
  /// dos conexiones simultáneas contra el proveedor); al terminar, se reabre.
  void _onCastChanged() {
    final now = _cast?.isCasting ?? false;
    if (now == _wasCasting || !mounted) return;
    _wasCasting = now;
    if (now) {
      // Handoff: liberar el stream local (evita dos conexiones al proveedor y
      // que el audio suene en el móvil). El CIERRE de la pantalla lo hace
      // _onGateSendToTv DESPUÉS de que el modal de casting se cierre — si se
      // hiciera aquí (con el modal aún encima) el maybePop cerraría el modal en
      // vez del reproductor, dejando el player montado.
      _player.stop();
    }
    // Reconstruir para que la UI refleje el handoff: mientras la pantalla siga
    // montada (el cierre por maybePop es best-effort y puede correr una carrera
    // o saltarse por `!mounted`), el indicador de carga debe mostrar "en la TV"
    // en vez de un spinner eterno (isLoading se queda en true tras el gate).
    setState(() {});
    // Importante: al TERMINAR el cast NO se reabre la reproducción local. Antes
    // se hacía `_reopenCurrent()`, lo que provocaba que al detener en la TV el
    // móvil empezara a reproducir solo (audio fantasma). Parar es parar; si el
    // usuario quiere ver en el móvil, vuelve a abrir el contenido.
  }

  static String _castType(ContentType t) => switch (t) {
        ContentType.vod => 'vod',
        ContentType.series => 'series',
        ContentType.liveStream => 'live',
      };

  /// Lanza (una vez por contenido) la resolución TMDb del meta a adjuntar al
  /// LOAD. No bloquea nada: guarda el resultado en [_castMeta] cuando llega. Solo
  /// para VOD/serie (el panel de pausa no aplica a vivo). Idempotente por id.
  void _kickoffCastMeta() {
    final item = widget.contentItem;
    if (item.contentType == ContentType.liveStream) return;
    if (_castMetaForId == item.id && (_castMeta != null || _castMetaFuture != null)) {
      return;
    }
    _castMetaForId = item.id;
    _castMeta = null;
    // Leer el locale AQUÍ (sync, con contexto válido); la resolución es async y
    // no debe tocar el BuildContext tras el await.
    final locale = Localizations.localeOf(context);
    final future = _resolveCastMeta(item, locale);
    _castMetaFuture = future;
    future.then((m) {
      // Ignorar si el contenido cambió mientras resolvía (evita pisar el meta del
      // título entrante con el del saliente).
      if (!mounted || _castMetaForId != item.id) return;
      if (m != null) _castMeta = m;
    });
  }

  /// Espera (acotado) a que [_kickoffCastMeta] termine, para que el LOAD que se
  /// va a enviar incluya el meta si ya resolvió. NUNCA retrasa el LOAD más que
  /// este techo corto: si TMDb tarda, se envía sin meta (degrada a solo-título).
  Future<void> _ensureCastMeta() async {
    if (widget.contentItem.contentType == ContentType.liveStream) return;
    if (_castMeta != null && _castMetaForId == widget.contentItem.id) return;
    _kickoffCastMeta();
    final f = _castMetaFuture;
    if (f == null) return;
    final m = await f.timeout(const Duration(milliseconds: 2500),
        onTimeout: () => null);
    if (!mounted) return;
    if (m != null && _castMetaForId == widget.contentItem.id) _castMeta = m;
  }

  /// Feature H (fix) — resuelve (una vez por episodio, acotado) el `seriesId` de
  /// la SERIE del episodio actual para que el LOAD lo lleve. El ContentItem de un
  /// episodio Xtream se construye SIN seriesStream (ver series_screen /
  /// episode_screen), así que `contentItem.seriesStream?.seriesId` es null y el
  /// auto-avance standalone de la TV nunca podía arrancar. Se lee de la BD por la
  /// MISMA vía que [_reliableCastInfo] (`findEpisodesById`), que es local y
  /// rápida. Best-effort: ante cualquier fallo / sin fila / no-Xtream / no-serie
  /// queda null y el LOAD degrada al comportamiento de un solo episodio.
  Future<void> _ensureCastSeriesId() async {
    final item = widget.contentItem;
    if (item.contentType != ContentType.series) return;
    // Si el propio item ya trae el seriesId (algún camino sí lo adjunta), o ya lo
    // resolvimos para este episodio, no repetir.
    if ((item.seriesStream?.seriesId.isNotEmpty ?? false) ||
        (_castSeriesIdForId == item.id && _castSeriesId != null)) {
      return;
    }
    if (!isXtreamCode) return;
    final playlistId = AppState.currentPlaylist?.id;
    if (playlistId == null) return;
    try {
      final ep = await _database
          .findEpisodesById(item.id, playlistId)
          .timeout(const Duration(seconds: 2), onTimeout: () => null);
      final sid = ep?.seriesId;
      if (!mounted) return;
      if (sid != null && sid.isNotEmpty && item.id == widget.contentItem.id) {
        _castSeriesId = sid;
        _castSeriesIdForId = item.id;
      }
    } catch (_) {/* best-effort: sin seriesId → cola de un solo episodio */}
  }

  /// seriesId a usar al armar un CastMedia de serie: el del propio item si lo
  /// trae, si no el resuelto por BD ([_ensureCastSeriesId]).
  String? _castSeriesIdFor(ContentItem it) =>
      it.seriesStream?.seriesId ?? _castSeriesId;

  /// Resuelve el meta TMDb del contenido actual (best-effort). Para SERIE usa el
  /// nombre de la SERIE (no el del episodio) y su tmdbId de serie; para película,
  /// el título de la peli y su tmdbId. Locale del contexto. Devuelve null ante
  /// cualquier fallo (sin clave, sin coincidencia, red…): el LOAD irá sin meta.
  Future<CastMeta?> _resolveCastMeta(ContentItem item, Locale locale) async {
    try {
      final isSeries = item.contentType == ContentType.series;
      // Datos FIABLES por id — lo MISMO que la pantalla de detalle del móvil
      // muestra al usuario (que resuelve por tmdb_id, no por búsqueda de
      // título). Antes el casting hacía una búsqueda por título que falla para
      // algunos títulos (traducción, sin coincidencia, límite) → la TV se
      // quedaba sin sinopsis/reparto NI póster. Resolver el id fiable aquí hace
      // que "lo que ve el móvil = lo que recibe la TV".
      final reliable = await _reliableCastInfo(item, isSeries);
      // Serie → nombre de la SERIE (el episodio no coincide en TMDb); película →
      // título de la peli. Se prefiere el nombre real de la serie que devuelve
      // get_series_info; si no, el del item (episodio) como antes.
      final title = isSeries
          ? (reliable.seriesName?.trim().isNotEmpty ?? false
              ? reliable.seriesName!
              : (item.seriesStream?.name.trim().isNotEmpty ?? false
                  ? item.seriesStream!.name
                  : item.name))
          : item.name;
      final year = isSeries
          ? (reliable.year ?? _yearFrom(item.seriesStream?.releaseDate))
          : null;
      return TmdbCastResolver().resolve(
        title: title,
        mediaType: isSeries ? TmdbMediaType.tv : TmdbMediaType.movie,
        locale: locale,
        year: year,
        // Id fiable si se resolvió; si no, el que trajera el item (bulk).
        tmdbId: reliable.tmdbId ?? item.tmdbId,
      );
    } catch (_) {
      return null;
    }
  }

  /// Resuelve el tmdb_id FIABLE del contenido (y, para series, el nombre/año de
  /// la SERIE) por la MISMA vía autoritativa que usa la pantalla de detalle:
  /// `get_vod_info` (`info.tmdb_id`) para películas y `get_series_info` para
  /// series. El id de la lista bulk suele venir vacío —los paneles solo exponen
  /// el tmdb_id en la ficha de detalle— y por eso el casting caía a una búsqueda
  /// por título fallible. Todo es best-effort: ante cualquier fallo devuelve lo
  /// que ya se supiera del item (degrada como hoy, sin romper el LOAD).
  Future<({int? tmdbId, String? seriesName, int? year})> _reliableCastInfo(
      ContentItem item, bool isSeries) async {
    // Punto de partida: lo que ya trae el item (suele venir sin id en bulk).
    int? id = (item.tmdbId != null && item.tmdbId! > 0) ? item.tmdbId : null;
    String? seriesName;
    int? year;

    // Solo Xtream expone get_vod_info / get_series_info; en M3U no hay de dónde.
    if (!isXtreamCode) {
      return (tmdbId: id, seriesName: seriesName, year: year);
    }
    final repo = AppState.xtreamCodeRepository;
    if (repo == null) {
      return (tmdbId: id, seriesName: seriesName, year: year);
    }

    try {
      if (isSeries) {
        // El episodio no lleva su seriesId en memoria; se resuelve por BD y con
        // él se pide la ficha de la SERIE (tmdb_id a nivel serie + nombre real).
        final playlistId = AppState.currentPlaylist?.id;
        if (playlistId == null) {
          return (tmdbId: id, seriesName: seriesName, year: year);
        }
        final ep = await _database.findEpisodesById(item.id, playlistId);
        final seriesId = ep?.seriesId;
        if (seriesId == null || seriesId.isEmpty) {
          return (tmdbId: id, seriesName: seriesName, year: year);
        }
        final SeriesDetailResponse? info = await repo.getSeriesInfo(seriesId);
        if (info != null) {
          if ((info.tmdbId ?? 0) > 0) id = info.tmdbId;
          final n = info.seriesInfo.name.trim();
          if (n.isNotEmpty) seriesName = n;
          year = _yearFrom(info.seriesInfo.releaseDate);
        }
      } else if (id == null) {
        // Película: item.id ES el vod id. Primero se intenta el tmdb_id ya
        // guardado en BD (la ficha lo persiste al abrirla) para no repetir un
        // get_vod_info por red en el flujo más común (abrir ficha → enviar a TV);
        // solo si sigue ausente se lee de la red y se persiste.
        final playlistId = AppState.currentPlaylist?.id;
        if (playlistId != null) {
          final cached = (await _database.findMovieById(item.id, playlistId))
              ?.tmdbId;
          if (cached != null && cached > 0) id = cached;
        }
        if (id == null) {
          final info = await repo.getVodInfo(item.id);
          final fetched = _tmdbIdFromVodInfo(info);
          if (fetched != null) {
            id = fetched;
            unawaited(repo.persistVodTmdbId(item.id, fetched));
          }
        }
      }
    } catch (_) {/* best-effort: se devuelve lo que se tenga */}
    return (tmdbId: id, seriesName: seriesName, year: year);
  }

  /// Extrae el tmdb_id de la respuesta cruda de `get_vod_info` (vive en
  /// `info.tmdb_id`, con un `tmdb_id` plano de reserva). Espejo del getter
  /// `_tmdbId` de MovieScreen. 0/"" se tratan como ausente.
  static int? _tmdbIdFromVodInfo(Map<String, dynamic>? vodInfo) {
    if (vodInfo == null) return null;
    final info = vodInfo['info'];
    final raw = info is Map ? info['tmdb_id'] : vodInfo['tmdb_id'];
    if (raw is num) {
      final v = raw.toInt();
      return v > 0 ? v : null;
    }
    if (raw is String) {
      final v = int.tryParse(raw.trim());
      return (v != null && v > 0) ? v : null;
    }
    return null;
  }

  static int? _yearFrom(String? date) {
    if (date == null || date.length < 4) return null;
    return int.tryParse(date.substring(0, 4));
  }

  CastMedia get _castMedia => CastMedia(
        channelId: widget.contentItem.id,
        contentType: _castType(widget.contentItem.contentType),
        title: widget.contentItem.name,
        ext: widget.contentItem.containerExtension ?? '',
        imagePath: widget.contentItem.imagePath,
        playlistId: AppState.currentPlaylist?.id ?? '',
        seriesId: _castSeriesIdFor(widget.contentItem),
        // Misma clave de historial que _saveWatchHistory (Xtream: id; M3U:
        // m3uItem.id) para no duplicar "continuar viendo".
        historyId: isXtreamCode
            ? widget.contentItem.id
            : widget.contentItem.m3uItem?.id ?? widget.contentItem.id,
        // Meta TMDb resuelto en el móvil (sinopsis/reparto) para el panel de
        // pausa de la TV. Null si aún no resolvió → LOAD sin meta (como hoy).
        meta: _castMeta,
      );

  /// Catálogo actual mapeado a CastMedia (para el zapping desde el móvil).
  List<CastMedia>? get _castQueue {
    final q = _queue;
    if (q == null || q.length <= 1) return null;
    // Para una serie todos los episodios comparten la misma ficha (la de la
    // serie), así que se adjunta el MISMO _castMeta a cada item: el auto-avance
    // de episodio sigue mostrando el reparto/sinopsis correctos. Para vivo el
    // panel no aplica y _castMeta es null.
    return [
      for (final it in q)
        CastMedia(
          channelId: it.id,
          contentType: _castType(it.contentType),
          title: it.name,
          ext: it.containerExtension ?? '',
          imagePath: it.imagePath,
          playlistId: AppState.currentPlaylist?.id ?? '',
          // Todos los episodios de la cola son de la MISMA serie → el seriesId
          // resuelto por BD para el episodio actual vale para todos.
          seriesId: _castSeriesIdFor(it),
          historyId: isXtreamCode ? it.id : it.m3uItem?.id ?? it.id,
          meta: _castMeta,
        )
    ];
  }

  int get _castIndex {
    final q = _queue;
    if (q == null) return 0;
    final i = q.indexWhere((it) => it.id == widget.contentItem.id);
    return i < 0 ? 0 : i;
  }

  // --- Gate de casting pre-reproducción (solo móvil) ---
  // Antes de cargar el stream en el teléfono, ofrece enviarlo a la TV para NO
  // gastar datos. "Reproducir ahora" o la cuenta atrás siguen a reproducción
  // local. En la TV (receptora) o si ya se está casteando, no aparece.
  Completer<bool>? _castGate;
  bool _castGateActive = false;
  // El usuario pulsó "Enviar a la TV": desde ese momento y mientras el flujo de
  // cast (descubrir/emparejar) sigue en curso, el gate NO debe resolver JAMÁS a
  // reproducción local — ni por la cuenta atrás ni por una carrera del timer.
  // Solo un cancel EXPLÍCITO del modal de cast (startCastFlow retorna sin
  // castear) permite volver a local, y para entonces este flag ya se limpió.
  bool _castCommitted = false;
  Timer? _castGateTimer;
  int _castGateSecs = 8;

  // --- Pre-buffer inteligente (conexiones lentas) ---
  // Abre el stream, PAUSA el video (el demuxer sigue llenando el caché) y
  // reproduce al alcanzar colchón suficiente (o al forzar). Muestra velocidad,
  // buffer y estado (cargando/listo/lento/sin datos). Solo se activa en el open
  // inicial; el zapping/reconexión no pasan por aquí.
  Timer? _preBufferTimer;
  PreBufferMonitor? _preBuffer;
  StartupSpeedMeter _preBufferSpeed = StartupSpeedMeter();
  bool _preBuffering = false;
  // Se pidió reproducir y aún no se ha movido nada: sin esto, «Reproducir ahora»
  // con el servidor todavía callado dejaba la pantalla en negro.
  bool _awaitingPicture = false;
  final Stopwatch _preBufferClock = Stopwatch();
  // Estado TERMINAL del pre-buffer: el vídeo no arranca (lo decide
  // PreBufferJudge) y se muestra PreBufferWarning. Forzar play sobre un player
  // atascado sería peor. Se limpia al reintentar o empezar otro pre-buffer.
  bool _preBufferTooSlow = false;
  // Sin respuesta del servidor, que no es lo mismo que una conexión lenta.
  bool _preBufferNoResponse = false;
  PreBufferJudge _preBufferJudge = PreBufferJudge();
  // FIX-1 (overlay vs. reproducción real): posición y reloj del tick anterior del
  // pre-buffer, para detectar reproducción REAL (la TV ya reproduce por debajo del
  // overlay). Se comparan SIEMPRE entre dos lecturas (nunca contra 0) y se siembran
  // en el primer tick (null = aún sin sembrar) para que un LOAD con reanudación
  // —que pone position>0 de golpe— no se confunda con avance de reproducción.
  Duration? _lastPreBufferPos;
  Duration? _lastPreBufferElapsed;

  // Watchdog de la carga inicial: cuenta el tiempo en "Preparando…" para poder
  // avisar (y ofrecer Reintentar) si la apertura del stream se cuelga sin lanzar
  // error — el caso reportado en algunas cajas de TV.
  Timer? _loadTicker;
  final Stopwatch _loadClock = Stopwatch();
  bool _autoRetried = false; // un solo auto-reintento del primer arranque
  // Fase de la carga (audio/open/ready), para diagnosticar dónde se cuelga.
  String _loadStage = '';
  // Watchdog de "buffering sin arrancar" para VOD/serie: el botón Reintentar
  // vivía SOLO dentro del indicador de carga (gated por isLoading). Cuando la
  // init termina (isLoading=false) pero el stream se queda en buffering sin
  // llegar NUNCA a reproducir (cuelgue silencioso en algunas cajas de TV),
  // desaparecía el Reintentar y quedaba el círculo pelado de media_kit sin
  // salida. Este watchdog repone el Reintentar en ese caso (en vivo ya lo cubre
  // _stallTimer, que reabre solo).
  Timer? _vodStuckTimer;
  bool _stuckBuffering = false; // muestra el overlay de Reintentar
  bool _hasStartedPlaying = false; // ¿alguna vez llegó a reproducir?
  // Re-buffer A MITAD (Fix #5): indicador informativo (no el círculo pelado de
  // media_kit) cuando un stream que YA arrancó se para a rebufferizar. Coexiste
  // con _vodStuckTimer (ese es para el cuelgue "nunca arrancó"; esto es el
  // re-buffer de un stream vivo). Un poll ligero refresca segundos/velocidad.
  bool _midPlayBuffering = false;
  Timer? _midPlayBufferTimer;
  double _midPlayBufferedSecs = 0;
  double _midPlaySpeedBps = 0;
  // Repaint acotado al HUD de buffering (pre-buffer + rebuffer a mitad): en vez
  // de un setState por tick (500/600 ms) que reconstruye TODO el árbol del
  // player —justo cuando el equipo ya está cargado abriendo el stream—, se
  // bombea este notifier y solo el overlay del HUD (envuelto en
  // ValueListenableBuilder) se repinta. Las TRANSICIONES (aparecer / ocultar /
  // terminal) siguen yendo por setState.
  final ValueNotifier<int> _bufferHudTick = ValueNotifier<int>(0);
  // Ancla para detectar AVANCE REAL de posición (frames renderizando de verdad)
  // en el listener de posición y así bajar el pre-buffer/terminal. NO se usa el
  // flag `playing` de mpv, que solo significa "no pausado" (se emite aunque no
  // llegue un byte); un stream muerto tiene playing=true pero posición congelada.
  Duration? _lastAdvancePos;
  DateTime? _lastAdvanceWall;

  void _startPreBuffer() {
    final isLive = widget.contentItem.contentType == ContentType.liveStream;
    final tv = ResponsiveHelper.isTelevisionDevice;
    // INVARIANTE: el target debe ser < demuxer-readahead-secs (ver
    // _tuneForPerformance), o `isReady` (buf ≥ target) es INALCANZABLE porque el
    // demuxer-cache topa en el readahead. VOD readahead=10 → target 7 (colchón
    // razonable y alcanzable); vivo readahead=15 → target 4.
    _preBuffer = PreBufferMonitor(targetSecs: isLive ? 4 : 7);
    _preBufferSpeed = StartupSpeedMeter();
    _preBuffering = true;
    _awaitingPicture = false;
    _preBufferTooSlow = false; // nuevo pre-buffer: limpiar el estado terminal
    _preBufferNoResponse = false;
    _preBufferJudge = PreBufferJudge();
    _lastPreBufferPos = null; // sin sembrar → el primer tick solo siembra
    _lastPreBufferElapsed = null;
    _lastAdvancePos = null; // ancla del dismissal por avance real (listener pos)
    _lastAdvanceWall = null;
    if (tv) {
      // En la TV (receptor de casting) NO retener el vídeo: algunas cajas no
      // llenan/reportan la caché con el vídeo en pausa antes del primer frame,
      // así que retener dejaba las métricas en 0 y el arranque colgado (el
      // usuario veía un círculo eterno). Reproducir y SOLO monitorear: el panel
      // muestra velocidad/buffer reales mientras carga y se oculta al estabilizar.
      unawaited(_unlessDisposed(_player.play));
    } else {
      unawaited(_unlessDisposed(_player.pause)); // móvil: retener el vídeo; el caché sigue llenándose
    }
    _preBufferClock
      ..reset()
      ..start();
    if (mounted) setState(() {});
    _preBufferTimer?.cancel();
    _preBufferTimer =
        Timer.periodic(const Duration(milliseconds: 500), (t) async {
      if (!mounted || !_preBuffering) {
        t.cancel();
        return;
      }
      if (hasError) {
        // La pantalla de error queda DEBAJO de este overlay: dejarla ver.
        t.cancel();
        _preBufferClock.stop();
        setState(() => _preBuffering = false);
        return;
      }
      final elapsed = _preBufferClock.elapsed;
      // null = mpv no pudo dar la métrica (aún abriendo, o lectura colgada: por
      // eso el timeout). No es lo mismo que una caché vacía: ver PreBufferJudge.
      final buf = await _readMpvNumber('demuxer-cache-duration');
      final spd = await _readMpvNumber('cache-speed');
      final held = cachedBytes(await _readMpvText('demuxer-cache-state'));
      if (!mounted || !_preBuffering || _preBufferTooSlow) return;
      _preBufferSpeed.add(
          at: _preBufferClock.elapsed, totalBytes: held, mpvBps: spd);
      if (buf != null) {
        _preBuffer!.add(PreBufferSample(buf, spd ?? 0, elapsed));
      }
      final needed = averageBytesPerSecond(
        await _readMpvNumber('file-size'),
        _player.state.duration.inMilliseconds / 1000,
      );
      if (!mounted || !_preBuffering || _preBufferTooSlow) return;
      // FIX-1: señal AUTORITATIVA de reproducción real. En TV el vídeo ya
      // reproduce por debajo del overlay (`_player.play()` en el open), así que si
      // el player está `playing` y la posición avanza a ~tiempo real, el overlay
      // (cosmético en TV) y el estado terminal "conexión lenta" son un falso
      // positivo. Se mide contra el tick anterior (nunca contra 0) usando el reloj
      // de pared: reproducción real ⇒ Δpos ≈ Δwall; un SEEK (p.ej. reanudación)
      // ⇒ Δpos ≫ Δwall. Comparar contra Δwall (no un techo fijo) tolera ticks
      // retrasados por los getProperty colgados —justo el caso del bug—, donde
      // Δpos y Δwall crecen juntos.
      final pos = _player.state.position;
      bool realPlayback = false;
      if (_lastPreBufferPos != null && _lastPreBufferElapsed != null) {
        realPlayback = isRealPlaybackAdvance(
          playing: _player.state.playing,
          dPos: pos - _lastPreBufferPos!,
          dWall: elapsed - _lastPreBufferElapsed!,
        );
      }
      _lastPreBufferPos = pos;
      _lastPreBufferElapsed = elapsed;
      if (mounted) _bufferHudTick.value++; // repinta SOLO el HUD, no el árbol
      final tv = ResponsiveHelper.isTelevisionDevice;
      // Piso (solo TV): mostrar "preparando" al menos 1.5s tras enviar el
      // contenido; con buena conexión el colchón se llena en 1-2 ticks y no se
      // llegaba a ver el estado. En el móvil se inicia en cuanto hay colchón.
      final minShown = !tv || elapsed >= const Duration(milliseconds: 1500);
      // Sin datos (stalled): no tiene sentido seguir reteniendo — soltar y dejar
      // que el player normal (buffering/stall-watchdog/error) tome el control.
      final stalled = _preBuffer!.phase == BufferPhase.stalled;
      switch (_preBufferJudge.tick(
        elapsed: elapsed,
        bufferedSecs: buf,
        speedBps: spd,
        realPlayback: realPlayback,
        ready: _preBuffer!.isReady,
        stalled: stalled,
        minShown: minShown,
        requiredBps: needed,
      )) {
        case PreBufferOutcome.wait:
          break;
        case PreBufferOutcome.proceed:
          // Si la red muere al instante, el control pasa a _midPlayBuffering /
          // _vodStuckTimer / _stallTimer (red de seguridad).
          _finishPreBuffer(rolling: realPlayback);
        case final verdict: // terminal: aviso con acciones
          // Entre reintentos no: ya se dice, y al agotarse sale el error.
          if (contentItem.contentType != ContentType.liveStream &&
              (_errorHandler.hasPending || _lossTries > 0)) {
            break;
          }
          _preBufferTimer?.cancel();
          _preBufferClock.stop();
          setState(() {
            _preBufferTooSlow = true;
            _preBufferNoResponse = verdict == PreBufferOutcome.noResponse;
          });
      }
    });
  }

  /// Propiedad numérica de mpv, o null si no está disponible.
  Future<double?> _readMpvNumber(String name) async =>
      double.tryParse(await _readMpvText(name));

  /// Propiedad de mpv, o '' si no está disponible.
  Future<String> _readMpvText(String name) async {
    if (_player.platform is! NativePlayer) return '';
    try {
      return await MpvProperties.read(_player, name)
          .timeout(const Duration(seconds: 1), onTimeout: () => '');
    } catch (_) {
      return '';
    }
  }

  bool get _waitingForData => _midPlayBuffering || _awaitingPicture;

  void _pictureArrived() {
    if (!_awaitingPicture) return;
    if (!_midPlayBuffering) _stopMidPlayBufferPoll();
    if (mounted) setState(() => _awaitingPicture = false);
  }

  /// Poll ligero de segundos-en-caché / velocidad mientras el stream rebufferiza
  /// A MITAD (Fix #5), para que el indicador informe sin depender del pre-buffer
  /// (que solo corre en el open inicial). Se detiene al reanudar/soltar.
  void _startMidPlayBufferPoll() {
    _midPlayBufferTimer?.cancel();
    _emptySamples = 0;
    void sample() async {
      if (!mounted || !_waitingForData) return;
      double buf = 0, spd = 0;
      final pf = _player.platform;
      if (pf is NativePlayer) {
        try {
          buf = double.tryParse(
                  await MpvProperties.read(
                      _player, 'demuxer-cache-duration')) ??
              0;
          spd = double.tryParse(
                  await MpvProperties.read(_player, 'cache-speed')) ??
              0;
        } catch (_) {}
      }
      if (!mounted || !_waitingForData) return;
      // Repaint acotado: actualizar los campos y bombear el notifier del HUD en
      // vez de un setState que reconstruye todo el player cada 600 ms.
      _midPlayBufferedSecs = buf;
      _midPlaySpeedBps = spd;
      _emptySamples = buf < 0.5 && spd <= 0 ? _emptySamples + 1 : 0;
      _bufferHudTick.value++;
    }

    sample();
    _midPlayBufferTimer =
        Timer.periodic(const Duration(milliseconds: 600), (_) => sample());
  }

  void _stopMidPlayBufferPoll() {
    _midPlayBufferTimer?.cancel();
    _midPlayBufferTimer = null;
  }

  /// Reproduce: automático al alcanzar la meta de caché, o forzado por el usuario.
  /// [rolling]: el vídeo ya avanza debajo.
  void _finishPreBuffer({bool rolling = false}) {
    _preBufferTimer?.cancel();
    _preBufferClock.stop();
    _preBufferTooSlow = false; // sale del pre-buffer: limpiar el estado terminal
    if (!_preBuffering) return;
    _preBuffering = false;
    if (!rolling && _player.state.buffering) {
      _awaitingPicture = true;
      _startMidPlayBufferPoll();
    }
    // Con la app detrás o el PIN por dar, empieza al volver.
    if (_tvInBackground || _tvAwaitingPin > 0) {
      _tvResumeOnReturn = true;
    } else {
      unawaited(_unlessDisposed(_player.play));
    }
    if (mounted) setState(() {});
    unawaited(_maybeShowOkHint());
  }

  /// Indicador de carga inicial (mientras se abre el stream, antes de que el
  /// pre-buffer tome métricas): "Preparando…" en vez de un círculo mudo, para
  /// que en la TV el usuario sepa que está conectando y no vea solo una rueda.
  Widget _buildLoadingIndicator(BuildContext context) {
    // Null-safe: durante la carga el árbol puede no tener aún los delegados de
    // localización (p. ej. en tests) → fallback.
    final loc = AppLocalizations.of(context);
    // Handoff a la TV: tras enviar el contenido a la TV, `_initializePlayer`
    // retorna sin abrir el stream local, así que `isLoading` se queda en true.
    // El cierre de esta pantalla lo dispara `_onGateSendToTv` con un maybePop
    // best-effort; si ese pop se salta (`!mounted`) o corre una carrera, el
    // player quedaría montado con un SPINNER ETERNO mientras la TV ya
    // reproduce. En ese caso mostramos un estado de casting en vez del spinner.
    if (_cast?.isCasting ?? false) {
      return Container(
        color: Colors.black,
        alignment: Alignment.center,
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cast_connected, color: Color(0xFFD2603A), size: 52),
              const SizedBox(height: 18),
              Text(
                loc?.cast_playing_on ?? 'Reproduciendo en la TV',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: AppThemes.tenFoot(context, 16),
                ),
              ),
            ],
          ),
        ),
      );
    }
    final secs = _loadClock.elapsed.inSeconds;
    // Umbral: si sigue "Preparando…" pasado un tiempo, probablemente la TV no
    // logra abrir el stream (cuelgue silencioso, sin error) → avisar + Reintentar.
    // Esperando al motor no hay nada que reintentar: iría a la misma cola.
    final tooLong = secs >= 12 && _engineWaits == 0;
    return PlayerOpeningStatus(
      message: '${loc?.prebuffer_preparing ?? 'Preparando…'}'
          '${secs > 0 ? '  ·  ${secs}s' : ''}',
      detail: tooLong
          ? 'Está tardando más de lo normal. Puede que la TV no esté '
              'logrando abrir el stream.'
              '${_loadStage.isNotEmpty ? '  (fase: $_loadStage)' : ''}'
          : null,
      actions: tooLong
          ? TvOverlayActions(
              ring: false,
              returnFocusTo: _remoteFocusNode,
              primary: (node) => PlayerOpeningStatus.action(
                  loc?.cast_retry ?? 'Reintentar', _retryPlayback,
                  node: node),
            )
          : null,
    );
  }

  /// El motor no atiende todavía: no hay nada que reintentar aquí. Lo único
  /// que puede hacer quien mira, si no se resuelve solo, es reiniciar.
  Widget _buildEngineLate(BuildContext context) {
    final loc = AppLocalizations.of(context);
    return Semantics(
      container: true,
      liveRegion: true,
      child: PlayerOpeningStatus(
        message: _lateIsClose
            ? loc?.dec_closing_previous ??
                'El vídeo anterior aún se está cerrando'
            : loc?.dec_engine_slow ??
                'El reproductor está tardando en prepararse',
        detail: loc?.dec_engine_slow_help,
        actions: TvOverlayActions(
          ring: false,
          returnFocusTo: _remoteFocusNode,
          primary: (node) => PlayerOpeningStatus.action(
              loc?.dec_restart_app ?? 'Reiniciar la app',
              () => unawaited(_restartApp()),
              node: node),
        ),
      ),
    );
  }

  /// Debajo de los controles de TV: se puede cambiar de canal como siempre.
  Widget _buildWaiting(BuildContext context) => RensiDarkScope(
        child: Builder(builder: (context) {
          final c = RensiColors.of(context);
          return Container(
            color: c.bg,
            alignment: Alignment.center,
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(color: c.accent),
                const SizedBox(height: 18),
                Text(
                  switch (_response?.times ?? 0) {
                    > 1 && final n => context.loc.vivo_conn_lost_n(n),
                    _ => context.loc.vivo_conn_lost,
                  },
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: c.text,
                      fontSize: AppThemes.tenFoot(context, 17),
                      fontWeight: FontWeight.bold),
                ),
                if (_response case final r?) ...[
                  const SizedBox(height: 10),
                  Text(
                    _responseDetail(context, r),
                    textAlign: TextAlign.center,
                    maxLines: 6,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: c.text2,
                        fontSize: AppThemes.tenFoot(context, 14)),
                  ),
                ],
                const SizedBox(height: 22),
                TvOverlayActions(
                  key: const ValueKey('player_waiting'),
                  returnFocusTo: _remoteFocusNode,
                  primary: (node) => FilledButton.icon(
                    focusNode: node,
                    style: FilledButton.styleFrom(
                        backgroundColor: c.accent, foregroundColor: c.onAccent),
                    onPressed: _retryPlayback,
                    icon: const Icon(RensiIcons.refresh),
                    label: Text(context.loc.try_again),
                  ),
                ),
              ],
            ),
          );
        }),
      );

  /// Overlay de "atascado": VOD/serie que se queda en buffering sin arrancar
  /// nunca (cuelgue silencioso). El watchdog `_vodStuckTimer` lo activa tras
  /// ~12s; repone el botón Reintentar (que antes solo vivía dentro del indicador
  /// de carga y desaparecía al terminar la init). Se auto-oculta al reproducir.
  Widget _buildStuckRetry(BuildContext context) {
    final loc = AppLocalizations.of(context);
    return PlayerOpeningStatus(
      message: 'Está tardando más de lo normal. Puede que no se logre abrir el '
          'stream.',
      actions: TvOverlayActions(
        ring: false,
        returnFocusTo: _remoteFocusNode,
        onOtherKey: _handleRemoteKey,
        primary: (node) => PlayerOpeningStatus.action(
          loc?.cast_retry ?? 'Reintentar',
          () {
            setState(() => _stuckBuffering = false);
            _retryPlayback();
          },
          node: node,
        ),
      ),
    );
  }

  static final Set<LogicalKeyboardKey> _arrowKeys = {
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
  };

  Widget _buildPreBuffer(BuildContext context) {
    if (!_preBuffering || _preBuffer == null) return const SizedBox.shrink();
    // Lo que dice el proveedor va delante de cualquier cartel de apertura.
    if (_providerSpeaks) return const SizedBox.shrink();
    final loc = context.loc;
    if (_preBufferTooSlow) {
      return Positioned.fill(
        child: PreBufferWarning(
          noResponse: _preBufferNoResponse,
          onRetry: () {
            setState(() {
              _preBufferTooSlow = false;
              _preBuffering = false;
            });
            _retryPlayback();
          },
          onPlayNow: _finishPreBuffer, // acepta arrancar sin colchón
          returnFocusTo: _remoteFocusNode,
          onOtherKey: _handleRemoteKey,
        ),
      );
    }
    final m = _preBuffer!;
    final retrying = _lossLabel(loc);
    final phase = m.phase == BufferPhase.slow && !_preBufferJudge.looksSlow
        ? BufferPhase.buffering
        : m.phase;
    final (status, color, icon) = switch (phase) {
      BufferPhase.ready => (
          loc.prebuffer_ready,
          (RensiColors c) => c.ok,
          Icons.check_circle
        ),
      BufferPhase.slow => (
          loc.prebuffer_slow,
          (RensiColors c) => c.accentText,
          Icons.warning_amber
        ),
      BufferPhase.stalled => (
          loc.prebuffer_stalled,
          (RensiColors c) => c.errorText,
          Icons.wifi_off
        ),
      _ => (loc.prebuffer_preparing, null, Icons.downloading),
    };
    return Positioned.fill(
      child: PlayerOpeningStatus(
        icon: retrying == null ? icon : null, // reintentando, el aro
        color: retrying == null ? color : null,
        message: retrying ?? status,
        // Cada dato sale cuando se ha medido: ni guiones ni ceros, que se leen
        // como red caída.
        detail: speedLabel(_preBufferSpeed.bytesPerSecond),
        progress: m.bufferedSecs > 0 ? m.progress : null,
        note: switch (bufferedLabel(m.bufferedSecs)) {
          final secs? => '$secs s / ${m.targetSecs.toStringAsFixed(0)} s',
          null => null,
        },
        // Con un solo botón las flechas no llevan a ningún sitio: en directo
        // siguen cambiando de canal.
        actions: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: (node, event) =>
              contentItem.contentType == ContentType.liveStream &&
                      _tvControls != null &&
                      _arrowKeys.contains(event.logicalKey)
                  ? _handleRemoteKey(node, event)
                  : KeyEventResult.ignored,
          child: TvOverlayActions(
            key: const ValueKey('preparing'),
            ring: false,
            returnFocusTo: _remoteFocusNode,
            onOtherKey: _handleRemoteKey,
            primary: (node) => PlayerOpeningStatus.action(
                loc.prebuffer_play_now, _finishPreBuffer,
                node: node),
          ),
        ),
      ),
    );
  }

  bool _needsCastGate() {
    if (ResponsiveHelper.isTelevisionDevice || !mounted) return false;
    if (widget.skipCastGate) return false;
    // Catch-up/timeshift NO es casteable: su URL de archivo (overrideUrl) no
    // viaja por CastMedia, así que la TV reconstruiría una URL VOD desde el id
    // del canal live → contenido equivocado/404; y el historial de cast lo
    // persistiría en "Continuar viendo" (URL que caduca). Se queda en el móvil.
    if (contentItem.isCatchup) return false;
    // Reproducción LOCAL/offline (descargas): su url es una ruta del sistema de
    // archivos, no http/https. No gasta datos y castear un archivo local es una
    // acción explícita aparte, así que el gate pre-reproducción solo es fricción
    // → suprimirlo. Mismo criterio de "archivo local" que usa _recastToTv.
    if (!contentItem.url.startsWith('http')) return false;
    try {
      // Leer el provider directamente (no depender del orden de
      // didChangeDependencies respecto a la init asíncrona).
      final cast = context.read<CastSenderController>();
      _cast ??= cast;
      return !cast.isCasting;
    } catch (_) {
      return false; // sin provider de casting (p. ej. tests aislados del player)
    }
  }

  /// Devuelve el controlador SI ya se está casteando (política "casting manda"):
  /// abrir un título mientras se castea NO debe reproducirlo en el móvil, sino
  /// reenviarlo a la TV. null en la TV receptora, sin provider, o si no castea.
  CastSenderController? _castingController() {
    if (ResponsiveHelper.isTelevisionDevice || !mounted) return null;
    // Catch-up nunca se reenvía a la TV (ver _needsCastGate): la TV no puede
    // reconstruir la URL de archivo. Se reproduce localmente aunque haya sesión.
    if (contentItem.isCatchup) return null;
    try {
      final cast = context.read<CastSenderController>();
      _cast ??= cast;
      return cast.isCasting ? cast : null;
    } catch (_) {
      return null;
    }
  }

  /// Coexistencia móvil↔TV: reenvía el título que se iba a abrir localmente a la
  /// TV (re-LOAD sobre la sesión viva, sin re-emparejar) y vuelve a la
  /// navegación. Evita la doble reproducción y deja el mini-control reflejando
  /// el nuevo contenido. Las descargas OFFLINE (url no http) van por el camino
  /// de archivo local (servidas por la LAN).
  Future<void> _recastToTv(CastSenderController cast) async {
    final url = contentItem.url;
    final isLocalFile = !url.startsWith('http');
    if (!isLocalFile && !await _mayCastWhileRecording()) {
      // «Quedarme aquí»: ni se envía ni se abre; se vuelve a donde se estaba.
      if (!mounted) return;
      _player.stop();
      _popAfterCastHandoff();
      return;
    }
    if (!mounted) return;
    // Solo un stream normal lleva ficha TMDb; el archivo local no. Resolver
    // (acotado) antes del re-LOAD para que el meta viaje si está disponible.
    if (!isLocalFile) {
      await _ensureCastMeta();
      await _ensureCastSeriesId();
    }
    // Serie descargada abierta mientras se castea: arma la cola de episodios
    // hermanos descargados para que el re-LOAD también auto-avance en la TV.
    (List<CastMedia>?, int) localQueue = (null, 0);
    if (isLocalFile) {
      final row = await DownloadService.instance.findByContentId(contentItem.id);
      if (row != null) localQueue = await buildDownloadedSeriesQueue(row);
    }
    bool ok;
    try {
      ok = isLocalFile
          ? await cast.castNextLocalFile(
              filePath: url,
              contentId: contentItem.id,
              title: contentItem.name,
              ext: contentItem.containerExtension ?? '',
              imagePath: contentItem.imagePath,
              queue: localQueue.$1,
              index: localQueue.$2,
            )
          : await cast.castNext(_castMedia, queue: _castQueue, index: _castIndex);
    } catch (_) {
      // El recast nunca debe propagar a _initializePlayer: eso dejaría el player
      // colgado antes del stop/pop (ni local ni TV). Se trata como fallo.
      ok = false;
    }
    if (!mounted) return;
    // Pase lo que pase, NO abrir el player local (política "casting manda"):
    // parar el (aún sin abrir) player y volver a la navegación. El mini-control
    // sigue reflejando lo que la TV reproduce. Si el recast falló (sesión
    // reconectándose), avisar — sin dejar el player atascado.
    _player.stop();
    final messenger = ScaffoldMessenger.maybeOf(context);
    _popAfterCastHandoff();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(ok ? context.loc.cast_sent_to_tv : context.loc.cast_send_failed),
      ),
    );
  }

  void _startCastGateCountdown() {
    _castGateSecs = 8;
    _castGateTimer?.cancel();
    _castGateTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      // Una vez comprometido a la TV, la cuenta atrás queda MUERTA: ni decrementa
      // ni puede disparar reproducción local (cubre la carrera en la que este
      // callback ya estaba encolado cuando el usuario pulsó "Enviar a la TV").
      if (_castCommitted) return t.cancel();
      setState(() => _castGateSecs--);
      if (_castGateSecs <= 0) _resolveCastGate(true);
    });
  }

  void _resolveCastGate(bool playLocal) {
    // Blindaje de la política "casting manda": si el usuario ya comprometió el
    // envío a la TV, NUNCA resolvemos a reproducción local mientras el flujo de
    // cast sigue vivo. El único camino legítimo a local tras comprometer es el
    // cancel explícito del modal, que limpia _castCommitted ANTES de llamar aquí.
    if (playLocal && _castCommitted) return;
    _castGateTimer?.cancel();
    _castGateActive = false;
    if (_castGate?.isCompleted == false) _castGate!.complete(playLocal);
    if (mounted) setState(() {});
  }

  Future<void> _onGateSendToTv() async {
    // Grabando aquí, la tele sería una segunda conexión: se pregunta antes.
    // «Quedarme aquí» deja la elección como estaba (aún se puede ver aquí).
    // Mientras se contesta, la cuenta atrás (que abriría aquí) no corre.
    _castGateTimer?.cancel();
    if (!await _mayCastWhileRecording()) {
      if (mounted && _castGateActive) _startCastGateCountdown();
      return;
    }
    if (!mounted) return;
    // Comprometer el envío a la TV: mata la cuenta atrás y bloquea cualquier
    // resolución a reproducción local mientras se descubre/empareja.
    _castCommitted = true;
    _castGateTimer?.cancel();
    // Matar el watchdog de carga: su auto-reintento a los 8s reabriría el stream
    // LOCAL (doble reproducción móvil+TV) mientras el usuario lee el PIN / elige
    // la TV (el gate mantiene isLoading=true todo el rato, así que el disparo es
    // casi seguro si el flujo tarda >8s). _reopenCurrent además queda blindado.
    _loadTicker?.cancel();
    _loadClock.stop();
    if (mounted) setState(() => _castGateActive = false);
    // Asegurar (acotado) que el meta TMDb esté listo antes de armar el CastMedia,
    // para que el LOAD lo incluya. Ya se lanzó al activar el gate, así que aquí
    // normalmente ya resolvió y no añade espera.
    await _ensureCastMeta();
    // Resolver también el seriesId (BD, rápido) para que el LOAD de una serie
    // lleve el sid → la TV puede auto-avanzar sola por toda la serie.
    await _ensureCastSeriesId();
    if (!mounted) return; // el player pudo cerrarse durante la espera del meta
    var casting = false;
    try {
      await startCastFlow(context, _castMedia, queue: _castQueue, index: _castIndex);
      if (mounted) casting = _cast?.isCasting ?? false;
    } catch (_) {
      // El flujo de cast lanzó. Derivar de isCasting (no forzar false): si la
      // sesión de TV YA quedó viva antes del throw, forzar local abriría el
      // stream en el móvil con la TV reproduciendo (doble-play) — el open
      // inicial no pasa por el blindaje de _reopenCurrent.
      casting = _cast?.isCasting ?? false;
    } finally {
      // Pase lo que pase (incluido que startCastFlow lance), limpiar el
      // compromiso: si no, _resolveCastGate(true) quedaría bloqueado PARA
      // SIEMPRE y el player colgado en "Preparando…". Se limpia ANTES de
      // resolver para que la rama de cancelado sí pueda caer a local.
      if (mounted) _castCommitted = false;
    }
    if (!mounted) return;
    // No abrir el stream local (si casteó) o abrirlo (si canceló/falló).
    _resolveCastGate(!casting);
    if (casting) {
      // El modal de casting ya se cerró (startCastFlow retornó), así que ahora
      // el reproductor ES la ruta superior: cerrarlo devuelve al usuario a la
      // navegación mientras la TV reproduce (el control vive en el mini-control).
      _player.stop();
      _popAfterCastHandoff(showControls: true);
    }
  }

  /// Cierre PROGRAMÁTICO tras ceder la reproducción a la TV (handoff o recast).
  /// DEBE saltarse el guard de "confirmar salida con doble BACK" (el PopScope de
  /// Fix #10a: `canPop = !_anyOverlayOpen && _backExitArmed`): ese guard existe
  /// para el BACK del USUARIO, no para este cierre intencional. Con `maybePop()`
  /// el pop quedaba VETADO (_backExitArmed=false, el usuario nunca pulsó BACK) y
  /// el player se quedaba montado mostrando el fallback "Reproduciendo en" (sin
  /// nombre de TV ni controles), sin poder llegar a la CastingScreen (donde vive
  /// el volumen). `pop()` imperativo ignora `canPop`; `canPop()` del navigator
  /// evita reventar si el player fuese la ruta raíz.
  void _popAfterCastHandoff({bool showControls = false}) {
    if (!mounted) return;
    final nav = Navigator.of(context);
    if (nav.canPop()) nav.pop();
    // Tras devolver a la navegación, abrir el panel de controles de la TV (el
    // mismo del mini-control: volumen, play/pausa, pistas, detener) para que el
    // usuario los tenga a mano justo después de enviar a la TV. Diferido al
    // siguiente frame para que el pop del player asiente antes de la hoja modal;
    // usa el navegador raíz (el context del player ya no sirve tras el pop).
    if (showControls) {
      final c = _cast;
      final ctx = appNavigatorKey.currentContext;
      if (c != null && ctx != null) {
        WidgetsBinding.instance
            .addPostFrameCallback((_) => openCastControls(ctx, c));
      }
    }
  }

  Widget _buildCastGate(BuildContext context) {
    if (!_castGateActive) return const SizedBox.shrink();
    final loc = context.loc;
    return Positioned.fill(
      child: Container(
        color: Colors.black.withValues(alpha: 0.92),
        alignment: Alignment.center,
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cast, color: Color(0xFFD2603A), size: 52),
              const SizedBox(height: 20),
              Text(loc.cast_gate_prompt,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold)),
              const SizedBox(height: 28),
              SizedBox(
                width: 280,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFD2603A),
                      padding: const EdgeInsets.symmetric(vertical: 14)),
                  onPressed: _onGateSendToTv,
                  icon: const Icon(Icons.cast),
                  label: Text(loc.cast_to_tv),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: 280,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white30),
                      padding: const EdgeInsets.symmetric(vertical: 14)),
                  onPressed: () => _resolveCastGate(true),
                  child: Text('${loc.cast_gate_play_now}  ·  ${_castGateSecs}s'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void initState() {
    _open++;
    WidgetsBinding.instance.addObserver(this);
    contentItem = widget.contentItem;
    // Una película va sola: ni «siguiente» ni salto a otra de su categoría al
    // acabar. Solo el receptor puede traer varias: la cola la hizo el usuario.
    _queue = widget.contentItem.contentType == ContentType.vod &&
            !_isCastReceiver &&
            widget.queue != null
        ? [widget.contentItem]
        : widget.queue;
    PlayerCategoryGate.enter(PlayerCategoryGate.categoryOf(widget.contentItem));
    if (contentItem.contentType == ContentType.liveStream) {
      unawaited(_recallPreviousChannel());
    }

    // --- INSERTION 1: INITIAL CONTENT SET ---
    PlayerState.currentContent = widget.contentItem;
    PlayerState.queue = _queue;
    PlayerState.currentIndex = 0;
    // ----------------------------------------

    PlayerState.title = widget.contentItem.name;
    // Fix #10b: start clean so a stale one-shot flag from a previous player can't
    // swallow the first BACK of this one.
    PlayerState.overlayClosedByBack = false;
    // NOTA: en media_kit, PlayerConfiguration.bufferSize fija demuxer-max-bytes
    // /-back-bytes al CONSTRUIR (real.dart:2417-2418); _tuneForPerformance (justo
    // debajo) los sobrescribe con setProperty, que es lo autoritativo en régimen.
    // Este valor solo gobierna la ventana inicial: en VIVO se mantiene grande
    // (2× el default, señal débil en cajas de TV); en VOD se deja en el default
    // (32 MiB) para no reservar de más al abrir.
    final isLiveStream =
        widget.contentItem.contentType == ContentType.liveStream;
    _player = Player(
      configuration: PlayerConfiguration(
        bufferSize: (isLiveStream ? 64 : 32) * 1024 * 1024,
        // En directo, también los avisos: FFmpeg dice ahí cuándo repone la
        // conexión ([LiveMonitor]).
        logLevel: isLiveStream ? MPVLogLevel.warn : MPVLogLevel.error,
      ),
    );
    if (widget.castReceiver) CastPlayerBridge.attach(_player);
    _shift = LiveShiftHost(
      player: _player,
      isLive: isLiveStream,
      onReopen: () => unawaited(_reopenWhenFree()),
      onNotice: _onShiftNotice,
      withRemote: ResponsiveHelper.isTelevisionDevice,
    );
    _cinema = CinemaSession(
      _player,
      isLive: isLiveStream,
      titleKey: () => _decoderTitleKey,
      onSurroundFailed: () {
        if (mounted) _showNotice(context.loc.cin_surround_failed);
      },
      onDialogueFailed: () {
        if (mounted) _showNotice(context.loc.cin_dialogue_failed);
      },
      reopenLive: () => unawaited(_reopenWhenFree()),
      isRecording: () => DvrService.instance.isRecording,
    );
    PlayerState.liveAudioOff.value = false;
    // El retroceso en directo, si está encendido, pone su caché DESPUÉS de los
    // ajustes de siempre y antes de abrir.
    _tuning = _tuneForPerformance().then((_) async => _shift?.prepare());
    unawaited(planeIsDefaultHere().then((v) => _softwareBroken = v));
    watchHistoryService = WatchHistoryService();

    // Grabar: solo en directo; con qué, lo decide [_canRecord] en cada canal.
    _dvrEnabled = RecordingGate.on &&
        isLiveStream &&
        _player.platform is NativePlayer;
    if (RecordingGate.on) {
      DvrService.instance.onStopped = _onRecordingStopped;
      DvrService.instance.saving.addListener(_onSavingChanged);
    }

    super.initState();
    videoTrackSubscription = EventBus()
        .on<VideoTrack>('video_track_changed')
        .listen((VideoTrack data) async {
          _player.setVideoTrack(data);
          await UserPreferences.setVideoTrack(data.id);
        });

    audioTrackSubscription = EventBus()
        .on<AudioTrack>('audio_track_changed')
        .listen((AudioTrack data) async {
          if (contentItem.contentType == ContentType.liveStream) {
            return _chooseLiveAudio(data);
          }
          _player.setAudioTrack(data);
          final wanted =
              audioPreferenceFor(id: data.id, language: data.language);
          if (wanted != null) await UserPreferences.setAudioTrack(wanted);
        });

    subtitleTrackSubscription = EventBus()
        .on<SubtitleTrack>('subtitle_track_changed')
        .listen((SubtitleTrack data) async {
          if (!EngineFeatures.current.canShowSubtitle(data.codec)) {
            _showNotice(_unreadableSubs(context));
            return;
          }
          _externalSubtitle = false;
          // «off» y no «null»: si no, los forzados vuelven con el siguiente
          // `track-list`, que mpv manda en cada cambio de pista.
          final wanted =
              subtitlePreferenceFor(id: data.id, language: data.language);
          if (wanted != null) await UserPreferences.setSubtitleTrack(wanted);
          _player.setSubtitleTrack(data);
        });

    // Cast: cuando este player es el receptor en la TV, el móvil envía
    // play/pausa por el canal de control y aquí se aplica.
    _castPlayPauseSubscription =
        EventBus().on<bool>('cast_play_pause').listen((_) {
      _settleSeekForManualToggle(); // la pausa remota gana a un seek local pendiente
      _player.playOrPause();
      // The phone toggled play/pause: reveal the info bar so the TV viewer sees
      // the title + progress react to the remote press.
      _revealInfoBar();
    });

    // El bloqueo con PIN tapa la app entera: aquí debajo no debe seguir sonando.
    _pauseSubscription = EventBus()
        .on<bool>('player_pause')
        .listen((_) => _player.pause());

    // Cast: el móvil movió el slider de volumen del sheet de control; aplicar
    // en el player receptor (la TV). Escala 0-100 (igual que UserPreferences).
    _castSetVolumeSubscription =
        EventBus().on<double>('cast_set_volume').listen((v) {
      _player.setVolume(v);
    });

    // Cast: el móvil arrastró el slider de scrub del sheet de control; saltar la
    // reproducción del receptor (la TV) a la posición absoluta que envía (ms).
    _castSeekSubscription = EventBus().on<int>('cast_seek').listen((ms) {
      // [GUARD RETADOR — crítico] Excluir vivo AQUÍ, no solo en la UI del emisor:
      // `_player.seek` sobre un stream en vivo lanza el error no-fatal
      // "Cannot seek … --force-seekable=yes". La UI ya oculta el slider en vivo,
      // pero este guard es la defensa real (un emisor viejo/otra ruta podría
      // emitir igual).
      if (widget.contentItem.contentType == ContentType.liveStream) return;
      // Clampa el ms entrante a [0, dur-1s] ANTES de saltar — replica la
      // protección de _seekBy (~:_seekBy): (a) descarta un objetivo fuera de rango
      // (consistente con el clamp de setVolume) y (b) tapa 1s antes del final para
      // NO aterrizar EXACTO en EOF, que carrearía con `completed`/auto-avance de
      // serie. Con duración desconocida (0, aún sin metadatos) solo se garantiza
      // >= 0 (no hay tope superior fiable).
      final durMs = _player.state.duration.inMilliseconds;
      var target = ms < 0 ? 0 : ms;
      if (durMs > 0) {
        final capMs = durMs > 1000 ? durMs - 1000 : durMs;
        if (target > capMs) target = capMs;
      }
      _pendingSeekTarget = Duration(milliseconds: target);
      // Reusar EXACTAMENTE la ruta del seek local: confirmar con `resume` según el
      // estado ACTUAL de reproducción — un scrub NO debe des-pausar la TV (si el
      // usuario la había pausado, sigue pausada tras el salto). Así _commitSeek
      // activa la gracia (`_seekInProgress`) que impide que el re-buffer del salto
      // levante el panel de pausa, hace el seek y reinicia la línea base del
      // watchdog; solo reanuda con play() si ya estaba reproduciendo.
      _commitSeek(resume: _player.state.playing);
    });

    // External subtitle from a URL (.srt/.ass/.vtt).
    _externalSubUriSubscription = EventBus()
        .on<String>('load_external_subtitle_uri')
        .listen((uri) {
          if (uri.trim().isEmpty) return;
          _externalSubtitle = true;
          _player.setSubtitleTrack(SubtitleTrack.uri(uri.trim()));
        });

    // External subtitle from raw file contents.
    _externalSubDataSubscription = EventBus()
        .on<String>('load_external_subtitle_data')
        .listen((data) {
          if (data.isEmpty) return;
          _externalSubtitle = true;
          _player.setSubtitleTrack(SubtitleTrack.data(data));
        });

    // Persist + apply playback speed changes.
    _playbackSpeedSubscription = EventBus()
        .on<double>('playback_speed_changed')
        .listen((rate) async {
          // En directo no hay velocidad que elegir.
          if (contentItem.contentType == ContentType.liveStream) return;
          await _player.setRate(rate);
          await UserPreferences.setPlaybackSpeed(rate);
        });

    // Set only after all synchronous init succeeded: if the Player constructor
    // (or anything above) threw, the State never mounts and dispose never runs,
    // so leaving this false keeps the background refresh from being wedged off
    // for the rest of the session. dispose() always clears it.
    PlayerState.isPlayerActive = true;
    PlayerState.activePlayer = _player;

    _castGate = Completer<bool>();
    _initializePlayer();

    // See the field doc on _periodicHistoryTimer: this is the safety net for
    // abrupt kills that bypass didChangeAppLifecycleState entirely. 20s keeps
    // the DB write cheap (one insertOnConflictUpdate per tick) while bounding
    // how much progress a truly-uncaught kill could lose. Live TV has no
    // meaningful "resume position" (getContinueWatching already excludes it
    // on read — see WatchHistory — this just avoids writing it at all).
    _periodicHistoryTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      // Same min-position guard the lifecycle flush uses: never let the periodic
      // stamp a 0/near-0 position (e.g. a stuck/buffering open that only emitted
      // Duration.zero) over a good "Continuar viendo" resume.
      final pending = _pendingWatchDuration;
      if (contentItem.contentType != ContentType.liveStream &&
          pending != null &&
          pending >= _minMeaningfulPosition) {
        _saveWatchHistory();
      }
    });

    // Watchdog de AVANCE de posición en vivo (hallazgo de QA — ver el campo
    // [_liveWatchdogTimer]). Timer SEPARADO del de historial: cada 5s comprueba
    // si la posición del stream en vivo sigue avanzando. Es basado en POSICIÓN (no
    // en la señal `buffering`) porque un corte que excede el readahead resetea la
    // posición a 0 con `playing=true` y SIN emitir `buffering` (lo suprime
    // `cache-pause=no`), así que el `_stallTimer` clásico nunca lo ve.
    _liveWatchdogTimer =
        Timer.periodic(const Duration(seconds: 5), (_) {
      // Blindaje (auditor cond. 2): el timer puede sobrevivir un instante a la
      // liberación del player (detached / dispose) — nunca leer `_player.state`
      // sobre un player ya liberado ni actuar tras el unmount.
      if (_playerDisposed || !mounted) return;
      final ci = widget.contentItem;
      if (ci.contentType != ContentType.liveStream) return;
      // Estados en que una posición "quieta" es esperada y NO es un cuelgue:
      // pausa, seek en curso, cast comprometido, o un reopen ya en vuelo. Se
      // reinicia la línea base y se espera al próximo tick.
      if (!_player.state.playing ||
          _seekInProgress ||
          _pendingSeekTarget != null ||
          _castCommitted ||
          _reopenInProgress) {
        _liveGoodTicks = 0;
        _resetLiveWatchdogBaseline();
        return;
      }
      final pos = _player.state.position.inMilliseconds;
      final key = PlayerLinks.recallKey(contentItem);
      // Recién cambiado, la posición aún puede ser la del canal de antes.
      final sameChannel = key == _tickChannelKey;
      _tickChannelKey = key;
      if (pos > _lastLivePosMs) {
        // Avanzó: todo bien, mover la línea base.
        _lastLivePosMs = pos;
        _wentBack = false;
        if (sameChannel) _watchedChannelKey = key;
        _lastLiveAdvanceAt = DateTime.now();
        // Medio minuto seguido viéndose: el próximo corte empieza de cero.
        if (++_liveGoodTicks >= 6 && !_errorHandler.hasPending) {
          _errorHandler.reset();
          _resetLiveTries();
        }
        return;
      }
      _liveGoodTicks = 0;
      if (_lastLiveAdvanceAt != null &&
          DateTime.now().difference(_lastLiveAdvanceAt!) >
              const Duration(seconds: 20)) {
        // >20s sin avanzar (incluye el reset-a-0, que NO es > lastPos): reabrir en
        // el borde en vivo.
        _recoverLive(waited: 20);
      }
    });
  }

  @override
  void dispose() {
    _open--;
    PlayerState.isPlayerActive = false;
    if (identical(PlayerState.activePlayer, _player)) {
      PlayerState.activePlayer = null;
    }
    _detachRemote?.call();
    _tvControls?.dispose();
    _tvDelegate?.dispose();
    _failedChannelTimer?.cancel();
    _behindTimer?.cancel();
    _glitchTimer?.cancel();
    _freezeTimer?.cancel();
    _liveTimer?.cancel();
    _cutTimer?.cancel();
    _waitTimer?.cancel();
    // Cancel timer and save watch history one last time before disposing
    WidgetsBinding.instance.removeObserver(this);
    _watchHistoryTimer?.cancel();
    _periodicHistoryTimer?.cancel();
    _liveWatchdogTimer?.cancel();
    _audioRescue.cancel();
    _retimeTimer?.cancel();
    _retimeBack?.cancel();
    _liveBuffer?.dispose();
    _liveStart?.dispose();
    // Solo lo suyo: si otro reproductor ya abrió su canal, ese sigue.
    LiveRelay.closeOwner(_relayOwner);
    _stallTimer?.cancel();
    _channelDebounceTimer?.cancel();
    _okHoldTimer?.cancel();
    _okHintTimer?.cancel();
    unawaited(_quickOpenSubscription?.cancel());
    if (_quietListening) {
      PlayerState.incognito.removeListener(_onIncognito);
      // Lo abierto sigue sin dejar rastro hasta que se cierre; lo siguiente
      // que se abra, según lo que sea. Si ya hay otro reproductor, es cosa suya.
      if (_open == 0) QuickOpen.setPrivate(false);
    }
    if (_pendingWatchDuration != null) {
      // Use unawaited to save without blocking dispose. ignoreMounted lets the
      // final position flush even though the State is already unmounted here.
      _saveWatchHistory(ignoreMounted: true).catchError((e) {
        // Ignore errors during dispose
      });
    }

    unawaited(WakelockPlus.disable());
    CastPlayerBridge.detach(_player);
    PlayerState.closeStarted();
    PlayerState.released = _disposePlayer().whenComplete(PlayerState.closeEnded);
    _audioHandler.setPlayer(null);
    _audioHandler.stop();
    videoTrackSubscription.cancel();
    audioTrackSubscription.cancel();
    subtitleTrackSubscription.cancel();
    _externalSubUriSubscription?.cancel();
    _externalSubDataSubscription?.cancel();
    _playbackSpeedSubscription?.cancel();
    _castPlayPauseSubscription?.cancel();
    _pauseSubscription?.cancel();
    _castSetVolumeSubscription?.cancel();
    _castSeekSubscription?.cancel();
    _seekHideTimer?.cancel();
    _seekCommitTimer?.cancel();
    _seekGraceTimer?.cancel();
    _vodStuckTimer?.cancel();
    _midPlayBufferTimer?.cancel();
    _backExitTimer?.cancel();
    contentItemIndexChangedSubscription?.cancel();
    _jumpRequestedSub?.cancel();
    _connectivitySubscription?.cancel();
    _errorHandler.reset();
    _cast?.removeListener(_onCastChanged);
    _castGateTimer?.cancel();
    _preBufferTimer?.cancel();
    _loadTicker?.cancel();
    _remoteFocusNode.dispose();
    _nextEpisodeFocusNode.dispose();
    _pipWidthSubscription?.cancel();
    _pipHeightSubscription?.cancel();
    PipService.instance.isInPip.removeListener(_onPipModeChanged);
    // Best-effort: disarm auto-PiP when leaving the player so other screens
    // don't trigger it accidentally.
    unawaited(PipService.instance.setAutoEnter(false));
    _sleepTimerSubscription?.cancel();
    // Cancel any pending sleep timer so it doesn't fire while a different
    // screen is active.
    SleepTimerService.instance.cancel();
    _channelBufferSubscription?.cancel();
    _channelBuffer.dispose();
    _bufferHudTick.dispose();
    _toggleChannelListSub?.cancel();
    _toggleVideoInfoSub?.cancel();
    _toggleVideoSettingsSub?.cancel();
    // Tear down any root-overlay player panel that's still open, so its static
    // OverlayEntry isn't left pointing at a now-defunct Overlay (which would
    // make the settings/info panel permanently un-openable). The widgets' own
    // static listeners handle the actual removal; our own listeners above are
    // already cancelled, and they no-op while unmounted anyway.
    EventBus().emit('toggle_video_info', false);
    EventBus().emit('toggle_video_settings', false);
    EventBus().emit('toggle_channel_list', false);
    _playingSubscription?.cancel();
    _bufferingSubscription?.cancel();
    super.dispose();
  }

  bool _watchesPop = false;

  /// Suelta el decodificador en cuanto se sale, sin esperar a que termine la
  /// transición: durante ella Flutter congela la pantalla y deja de consumir
  /// imágenes, y al decodificador se le acaban los búferes.
  void _releaseOnPop() {
    if (_watchesPop) return;
    final route = ModalRoute.of(context);
    if (route == null) return;
    _watchesPop = true;
    unawaited(route.popped.then((_) {
      // Grabando, antes hay que terminar el archivo: lo hace _disposePlayer.
      if (!_playerDisposed && !DvrService.instance.isRecording) {
        unawaited(_decoder?.close());
        unawaited(_plane?.close());
      }
    }));
  }

  /// Dispose the native player exactly once (lifecycle `detached` and the
  /// widget's own dispose() can both fire).
  Future<void> _disposePlayer() async {
    if (_playerDisposed) return;
    _playerDisposed = true;
    _stopRetries();
    _cinema.dispose();
    _softwareTrial?.cancel();
    _decoder?.dispose();
    // Cubre el camino AppLifecycleState.detached (no pasa por State.dispose):
    // un seek diferido no debe dispararse sobre un player ya liberado.
    _seekCommitTimer?.cancel();
    _seekGraceTimer?.cancel();
    // Idem para el watchdog en vivo: sin esto podría hacer un tick contra el
    // player recién liberado (detached libera aquí sin pasar por dispose()).
    _liveWatchdogTimer?.cancel();
    // Finalize any in-flight DVR recording BEFORE freeing the native player:
    // stop() sets stream-record='' (flushing the file) and clears the service's
    // _activePath. Without this, closing the player mid-record would leave the
    // file unfinalized and the singleton stuck, disabling recording for the rest
    // of the process. Best-effort — never let it block teardown.
    unawaited(_shift?.dispose());
    if (DvrService.instance.onStopped == _onRecordingStopped) {
      DvrService.instance.onStopped = null;
    }
    DvrService.instance.saving.removeListener(_onSavingChanged);
    if (DvrService.instance.outlivesPlayer) {
      // La lleva el relevo: sigue sin esta pantalla, por la misma conexión.
      // Se dice (si era lo que se veía), y desde ahora la enseña la marca
      // global de la app.
      final dvr = DvrService.instance;
      final shown = dvr.presenter.value == this;
      dvr.detach(this);
      if (shown) {
        // Después de este fotograma: aquí el árbol se está desmontando y no
        // admite ni un aviso nuevo.
        final locked = dvr.recordingLocked;
        final channel = dvr.recordingChannel;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final where = appNavigatorKey.currentState?.overlay;
          if (where == null || !where.mounted || !dvr.isRecording) return;
          try {
            final l = where.context.loc;
            RensiToast.show(
                where.context,
                l.ret_rec_continues(
                    locked ? l.ret_rec_protected_channel : channel));
          } catch (_) {
            // La app entera se está cerrando: no hay dónde decirlo.
          }
        });
        WidgetsBinding.instance.scheduleFrame();
      }
    } else if (DvrService.instance.isRecording) {
      try {
        // Con límite: si mpv no responde, aún hay que soltar el decodificador.
        // El relevo necesita algo más para escribir lo que tenía en cola.
        final relay = DvrService.instance.engine == DvrEngine.relay;
        final closing = DvrService.instance.activePath;
        final saved = await DvrService.instance
            .stop(_player, why: DvrProblem.channelClosed)
            // Vencido el tope, el archivo se acaba de cerrar por detrás: si
            // ya tiene algo, está guardado (no se dice «falló»).
            .timeout(Duration(seconds: relay ? 3 : 1),
                onTimeout: () => _hasData(closing) ? closing : null);
        _tellRecordingClosed(saved);
      } catch (_) {}
    }
    // Primero el decodificador y la Surface; luego el reproductor.
    // El `stop()` de media_kit espera a mpv sin límite: con él bloqueado, esta
    // línea es lo único que llega a soltar algo.
    await _decoder?.close();
    await _plane?.close();
    await _player.dispose();
  }

  void _jumpToChannel(int oneBasedIndex) {
    // A direct numeric jump overrides any in-flight channel-surf debounce.
    _channelDebounceTimer?.cancel();
    _pendingChannelIndex = null;
    if (_queue == null || _queue!.isEmpty) return;
    // Channels are 1-indexed in the UI but 0-indexed in the queue.
    final clamped = oneBasedIndex.clamp(1, _queue!.length);
    final newIndex = clamped - 1;
    if (newIndex == _currentItemIndex) return;
    EventBus().emit('player_content_item_index_changed', newIndex);
  }

  /// True when the queue has an episode after the current one to skip to.
  /// Never for live (a bare Media with no queue advance), never without a
  /// queue, and never on the last item. Single source of truth shared with the
  /// mobile [VideoNextEpisodeWidget] so both agree on when to show the control.
  bool get _hasNextEpisode => hasNextEpisode(
        contentType: contentItem.contentType,
        queue: _queue,
        currentIndex: _currentItemIndex,
      );

  /// Jump to the next queue item without waiting for the current one's credits.
  ///
  /// Advances through the EXACT same path the in-app episode picker uses: it
  /// emits `player_content_item_index_changed`, which the existing subscription
  /// turns into `_player.jump(index)` for non-live content (see the listener in
  /// initState). That jump drives media_kit's `stream.playlist` — the very same
  /// listener the end-of-file auto-advance fires — so `_currentItemIndex`,
  /// `contentItem`, `PlayerState` and the history save all update through one
  /// consistent code path, and the casting guard on that subscription is
  /// honoured too. No-op when there is no next episode.
  void _skipToNextEpisode() {
    if (!_hasNextEpisode) return;
    // El salto cambia de episodio (el listener de playlist reinicia el prompt);
    // ocultarlo ya evita un frame con el prompt del episodio viejo.
    _showNextEpisodePrompt = false;
    // El seek acumulado (si lo hay) se descarta centralizadamente en la
    // suscripción a 'player_content_item_index_changed' (rama no-live), que cubre
    // este salto y el resto de emisores.
    EventBus()
        .emit('player_content_item_index_changed', _currentItemIndex + 1);
  }

  /// Ventana "últimos segundos" del episodio en la que se ofrece el salto
  /// anticipado al siguiente (prompt tipo Netflix).
  static const Duration _nextEpisodeLeadIn = Duration(seconds: 30);

  /// Muestra u oculta el prompt "Siguiente episodio" según la posición. Solo en
  /// el MÓVIL (nunca en la TV receptora, que auto-avanza + usa el panel de
  /// pausa), solo para una SERIE con un episodio siguiente REAL, una vez que la
  /// reproducción arrancó de verdad y no está re-buffereando, y únicamente en los
  /// últimos [_nextEpisodeLeadIn]. Hace setState SOLO al cruzar el umbral (no por
  /// tick) para no reconstruir el player en cada posición.
  void _maybeUpdateNextEpisodePrompt(Duration position, Duration duration) {
    final eligible = !ResponsiveHelper.isTelevisionDevice &&
        contentItem.contentType == ContentType.series &&
        _hasNextEpisode &&
        _hasStartedPlaying &&
        !_midPlayBuffering &&
        !_nextEpisodePromptDismissed &&
        duration > Duration.zero &&
        position > Duration.zero;
    final remaining = duration - position;
    final show = eligible &&
        remaining > Duration.zero &&
        remaining <= _nextEpisodeLeadIn;
    if (show != _showNextEpisodePrompt && mounted) {
      setState(() => _showNextEpisodePrompt = show);
    }
  }

  /// Acción del prompt "Siguiente episodio". Durante el casting gobierna la TV
  /// (política "casting manda"): reenvía el siguiente episodio a la TV en vez de
  /// saltar el player local. Sin casting, salta el episodio localmente.
  void _onNextEpisodePromptPressed() {
    final casting = _castingController();
    if (casting != null && casting.canCastNextEpisode) {
      unawaited(casting.castNextEpisode());
    } else {
      _skipToNextEpisode();
    }
    _nextEpisodePromptDismissed = true;
    if (mounted) setState(() => _showNextEpisodePrompt = false);
  }

  /// Maps a [LogicalKeyboardKey] to its 0-9 digit value, including the
  /// number row (`digit0`-`digit9`) and numeric keypad (`numpad0`-`numpad9`).
  /// Returns null for any other key.
  int? _digitForKey(LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.digit0 || key == LogicalKeyboardKey.numpad0) return 0;
    if (key == LogicalKeyboardKey.digit1 || key == LogicalKeyboardKey.numpad1) return 1;
    if (key == LogicalKeyboardKey.digit2 || key == LogicalKeyboardKey.numpad2) return 2;
    if (key == LogicalKeyboardKey.digit3 || key == LogicalKeyboardKey.numpad3) return 3;
    if (key == LogicalKeyboardKey.digit4 || key == LogicalKeyboardKey.numpad4) return 4;
    if (key == LogicalKeyboardKey.digit5 || key == LogicalKeyboardKey.numpad5) return 5;
    if (key == LogicalKeyboardKey.digit6 || key == LogicalKeyboardKey.numpad6) return 6;
    if (key == LogicalKeyboardKey.digit7 || key == LogicalKeyboardKey.numpad7) return 7;
    if (key == LogicalKeyboardKey.digit8 || key == LogicalKeyboardKey.numpad8) return 8;
    if (key == LogicalKeyboardKey.digit9 || key == LogicalKeyboardKey.numpad9) return 9;
    return null;
  }

  void _onPipModeChanged() {
    if (!mounted) return;
    // When entering PiP, force-hide overlays. Triggers a rebuild that
    // re-evaluates the conditional widgets in _buildPlayerContent.
    if (PipService.instance.isInPip.value) _tvControls?.reset();
    setState(() {
      if (PipService.instance.isInPip.value) {
        _showChannelList = false;
        PlayerState.showChannelList = false;
        PlayerState.showVideoInfo = false;
        PlayerState.showVideoSettings = false;
      }
    });
  }

  /// Ancla de resume (ms) del ítem actual. Cuando quien monta el player trae un
  /// override [PlayerWidget.startPositionMs] (el receptor de cast, con la posición
  /// REAL del móvil, o una ficha con «Desde el principio»), ese valor es AUTORITATIVO y se
  /// usa TAL CUAL — NO se compara con el historial local de la TV. Si no, un
  /// rewatch o un cast previo que avanzó más dejaría en la TV un historial mayor
  /// para el mismo streamId y arrancaría cerca del final, ignorando el punto que
  /// envió el móvil. En reproducción normal el override es null → se usa el
  /// historial local (comportamiento de siempre). Un cast sin posición llega con
  /// override 0 (no null) → arranca desde el principio, como debe.
  int _resumeMsFor(WatchHistory? history) =>
      widget.startPositionMs ?? _historyStartMs(history);

  /// Donde se quedó según el historial; lo ya visto, desde cero (ver
  /// [resumeStartMs]).
  int _historyStartMs(WatchHistory? history) => resumeStartMs(
        history?.watchDuration?.inMilliseconds ?? 0,
        history?.totalDuration?.inMilliseconds ?? 0,
      );

  /// Al saltar de episodio, guarda por dónde iba el que se deja. No pasa por
  /// [_saveWatchHistory]: tras su espera borraría lo pendiente del nuevo, y un
  /// guardado en curso haría que este se perdiera.
  void _saveOutgoingEpisode(ContentItem next) {
    final item = contentItem;
    if (next.id == item.id) return; // reapertura del mismo, no un salto
    _watchHistoryTimer?.cancel();
    final watched = _lastGoodPosition ?? _pendingWatchDuration;
    final total = _pendingTotalDuration;
    if (watched == null ||
        total == null || // ya guardado y sin avance desde entonces
        watched < _minMeaningfulPosition ||
        AppState.currentPlaylist == null ||
        item.isCatchup ||
        (_tvDelegate?.incognito ?? false)) {
      return;
    }
    unawaited(watchHistoryService
        .saveWatchHistory(_historyRow(item, watched, total))
        .then((_) => EventBus().emit('history_changed', null))
        .catchError((Object e) {
      debugPrint('Error saving watch history: ${scrubCredentials(e)}');
    }));
  }

  WatchHistory _historyRow(ContentItem item, Duration? watched, Duration? total) =>
      WatchHistory(
        playlistId: AppState.currentPlaylist!.id,
        contentType: item.contentType,
        streamId: isXtreamCode ? item.id : item.m3uItem?.id ?? item.id,
        lastWatched: DateTime.now(),
        title: item.name,
        imagePath: item.imagePath,
        totalDuration: total,
        watchDuration: watched,
        // Los episodios del camino local no llevan seriesStream; usan el
        // seriesId propio del ContentItem (poblado desde las pantallas de
        // episodios) para vincular el historial a la serie. El cast standalone
        // sí inyecta seriesStream, que tiene prioridad.
        seriesId: item.seriesStream?.seriesId ?? item.seriesId,
        // Feature H — solo en un cast STANDALONE (widget.standaloneProviderId
        // no-null) se persisten estas dos columnas para el replay de fase 4;
        // en toda otra reproducción quedan null, como siempre.
        providerId: widget.standaloneProviderId,
        containerExtension:
            widget.standaloneProviderId != null ? item.containerExtension : null,
      );

  Future<void> _saveWatchHistory({bool ignoreMounted = false}) async {
    // In dispose the State is already unmounted, so allow an explicit
    // ignoreMounted to still flush the final position.
    if (_pendingWatchDuration == null || (!mounted && !ignoreMounted)) return;
    // Catch-up/timeshift plays as a seekable VOD but is transient: its archive
    // URL expires with the provider's retention window, so never persist it to
    // "Continue watching" (a saved resume would 404 once the window passes).
    if (contentItem.isCatchup) return;
    // Modo incógnito de los controles de TV: esta sesión no deja rastro.
    if (_tvDelegate?.incognito ?? false) return;
    // See the field doc on _savingHistory: a call already in flight wins: a
    // second, CONCURRENT call must not start (it would race the first's
    // still-pending null-out of _pendingWatchDuration below and double-save).
    if (_savingHistory) return;
    _savingHistory = true;

    try {
      await watchHistoryService.saveWatchHistory(
        _historyRow(contentItem, _pendingWatchDuration, _pendingTotalDuration),
      );
      // Borrar-al-ver: si este contenido es una descarga offline y se alcanzó
      // el umbral de "visto" (política conservadora: requiere duración fiable),
      // liberar el archivo. No-op si no hay descarga con este contentId.
      final watched = _pendingWatchDuration;
      final total = _pendingTotalDuration;
      if (watched != null && total != null) {
        await DownloadService.instance
            .markWatchedAndMaybeDelete(contentItem.id, watched, total);
      }
      _pendingWatchDuration = null;
      _pendingTotalDuration = null;
      // Avisar que el historial cambió → "Continuar viendo" se refresca en cuanto
      // ves algo, sin depender de cambiar de pestaña.
      EventBus().emit('history_changed', null);
    } catch (e) {
      // Silently handle database errors to prevent crashes
      // The next save attempt will retry
      debugPrint('Error saving watch history: ${scrubCredentials(e)}');
    } finally {
      _savingHistory = false;
    }
  }

  /// Una descarga de la misma cuenta puede ocupar su única conexión. Nunca
  /// impide abrir el vídeo.
  Future<void> _freeConnection() async {
    final free = PlayerLinks.beforeOpen;
    if (free == null) return;
    try {
      await free(contentItem.url).timeout(const Duration(seconds: 5));
    } catch (e) {
      debugPrint('ceder conexión: ${scrubCredentials(e)}');
    }
  }

  /// En la TV las películas y los episodios se abren por [QuickOpen], también al
  /// reabrir: nunca hay dos conexiones con el proveedor.
  Future<void> _prepareQuickOpen() async {
    if (!ResponsiveHelper.isTelevisionDevice) return;
    // También ante un directo, que no pasa por el intermediario.
    await QuickOpen.stopAhead();
    if (contentItem.contentType == ContentType.liveStream) return;
    await QuickOpen.ready();
    if (!QuickOpen.running) return;
    // Lo que este reproductor escriba es lo que se borra si pasa a incógnito.
    if (!_quietListening) QuickOpen.newSession();
    await _quietQuickOpen();
    if (!_quietListening) {
      _quietListening = true;
      PlayerState.incognito.addListener(_onIncognito);
    }
    await _setQuickTimeout(true);
    _quickOpenSubscription ??= QuickOpen.failures.listen((failure) {
      if (!mounted || _playerDisposed) return;
      final media =
          _player.state.playlist.medias.elementAtOrNull(_currentItemIndex);
      if (QuickOpen.original(media?.uri ?? '') != failure.url) {
        // El siguiente, que mpv abre por adelantado: se reabrirá al llegar a él.
        _failedAhead.add(failure.url);
        return;
      }
      _heldStart ??= _lastGoodPosition ?? media?.start;
      _doubtQuiet = false; // no era el final: no abre
      _doubtBlind = 0;
      _handlePlaybackError('Failed to open ${failure.url}');
    });
  }

  StreamSubscription<QuickOpenFailure>? _quickOpenSubscription;

  bool _quietListening = false;

  /// En incógnito, o con un título de los que no se enseñan sin más, el
  /// intermediario no deja nada en el disco (índices, fechas, notas).
  Future<void> _quietQuickOpen() async {
    final quiet = _incognitoNow || await _isPrivate(contentItem);
    if (_playerDisposed) return;
    QuickOpen.setPrivate(quiet || _incognitoNow);
  }

  void _onIncognito() {
    if (_playerDisposed) return;
    // Al entrar, ya: lo que esta apertura hubiera escrito se borra.
    if (_incognitoNow) return QuickOpen.setPrivate(true);
    unawaited(_quietQuickOpen());
  }

  final Set<String> _failedAhead = {};

  bool _quickTimeout = false;

  /// El intermediario tiene sus propios plazos con el proveedor; directo vale el de
  /// fábrica de media_kit.
  Future<void> _setQuickTimeout(bool quick) async {
    if (_quickTimeout == quick) return;
    _quickTimeout = quick;
    await MpvProperties.write(_player, 'network-timeout', quick ? '20' : '5');
  }

  /// Otro título: el reintento que esperaba era del anterior, y reabriría el nuevo
  /// en la posición de aquel.
  void _forgetRetry() {
    _newTries();
    _lossTries = 0;
    _forgetResponse();
    _relayWaiting = false;
    _cutAt = null;
    _heldStart = null;
    _vodResume = null;
    _doubtAt = null;
    _doubtBlind = 0;
    _doubtHolding = _doubtQuiet = false;
    _reopenOnResume = false;
    _setVodWaiting(false);
  }

  Media _quickMedia(String url, Duration? at, {bool direct = false}) {
    // Un canal va por el relevo, que no deja que se acabe cuando el proveedor
    // cierra la conexión.
    final start = mediaStart(at);
    if (contentItem.contentType == ContentType.liveStream) {
      return Media(LiveRelay.urlFor(url, owner: _relayOwner), start: start);
    }
    return Media(
        ResponsiveHelper.isTelevisionDevice && !direct
            ? QuickOpen.urlFor(url, resume: start != null)
            : url,
        start: start);
  }

  /// [cut]: no es que no abra, se ha cortado lo que se veía.
  void _handlePlaybackError(String error, {bool cut = false}) {
    if (_waiting) {
      unawaited(_onWaitError(error));
      return;
    }
    final live = contentItem.contentType == ContentType.liveStream;
    final first = !_failureSeen;
    if (!live && _lastGoodPosition != null) _vodResume = _lastGoodPosition;
    if (!live && error.contains('Failed to open')) {
      // mpv, el intermediario y una apertura que no vuelve avisan de lo mismo.
      if (!first && (hasError || _errorHandler.hasPending)) return;
      _failureSeen = true;
      if (first && !cut) _failures++;
    }
    _glitchRetry = false;
    final within = _vodWait ?? _errorHandler.nextDelay;
    // Un canal que se veía, se cortó y al recargar contesta algo que no es
    // vídeo (una página, medio paquete): es el mismo corte, no un fallo
    // definitivo. Se reintenta con las esperas y el tope de siempre.
    final badReload = live &&
        _wasPlaying &&
        error.toLowerCase().contains('failed to recognize file format');
    _errorHandler.handleError(
      error,
      // Retry: reopen current content (VOD/series resume from position).
      _autoReopen,
      _giveUp,
      isLive: live,
      retry: badReload,
      maxRetries: live ? null : _vodLimit,
      after: _vodWait,
    );
    if (!live && first && !cut && _errorHandler.hasPending) {
      unawaited(_stopIfDefinitive(error, within));
    }
    if (!live && mounted) _bufferHudTick.value++; // el aviso, ya
    if (!live &&
        _wasPlaying &&
        _errorHandler.hasPending &&
        _lossTries >= VodRecovery.quietTries) {
      _setVodWaiting(true);
    }
  }

  /// En el teléfono, con la app fuera de la vista, cine y series no se
  /// reabren: nadie mira, y sería pedirle al proveedor sin fin. Al volver, sí.
  bool _reopenOnResume = false;

  bool get _phoneAway =>
      !ResponsiveHelper.isTelevisionDevice &&
      contentItem.contentType != ContentType.liveStream &&
      _appHidden &&
      !PipService.instance.isInPip.value;

  /// Cine y series: el corte va para largo. Como en el directo, un aviso
  /// grande con «Intentar de nuevo»; por debajo se sigue reabriendo, y se quita
  /// solo al volver la imagen.
  bool _vodWaiting = false;

  /// El aviso grande de «se perdió la conexión», del directo o del cine.
  bool get _waitCard => _waiting || _vodWaiting;

  void _setVodWaiting(bool on) {
    if (_vodWaiting == on) return;
    _vodWaiting = on;
    if (on) _tvControls?.reset(); // la tarjeta tapa lo que hubiera abierto
    if (!mounted) return;
    setState(() {});
    if (!on) _focusTvRemote();
  }

  /// Una película o un episodio que se estaba viendo se reabre sin tope; lo que
  /// no ha llegado a abrir, unas pocas veces ([VodRecovery]).
  int get _vodLimit =>
      VodRecovery.limit(wasPlaying: _wasPlaying) ?? PlayerErrorHandler.unlimited;

  /// La espera de un corte de cine o series; null, la de siempre.
  Duration? get _vodWait =>
      contentItem.contentType != ContentType.liveStream && _wasPlaying
          // Desde la última vez que avanzó: un corte nuevo empieza de 2 s.
          ? VodRecovery.wait(_lossTries)
          : null;

  /// El relevo del directo lleva rato sin datos del proveedor.
  bool _relayWaiting = false;

  /// Reaperturas automáticas seguidas desde que se cortó, para el aviso.
  int _lossTries = 0;
  Duration _lossPos = Duration.zero;

  /// Medidas seguidas (cada 600 ms) en búfer sin que entre nada.
  int _emptySamples = 0;

  Future<void> _autoReopen() {
    // Un reintento que vence con el reproductor ya cerrado.
    if (!mounted || _playerDisposed) return Future<void>.value();
    _seen = Duration.zero;
    _lossTries++;
    _bufferHudTick.value++;
    return _reopenWhenFree();
  }

  /// Llegó a verse: un fallo ahora es un corte, no que no abra.
  bool get _wasPlaying => contentItem.contentType == ContentType.liveStream
      ? _watchedChannelKey == PlayerLinks.recallKey(contentItem)
      : _lastGoodPosition != null || _vodResume != null;

  /// Hasta dónde se vio la película o el episodio que se ha cortado, mientras
  /// no vuelva a avanzar. [_lastGoodPosition] no basta: al reabrir una cola se
  /// borra, y un corte largo son muchas reaperturas.
  Duration? _vodResume;

  /// Una película o un episodio cortado, a la espera de reabrirse.
  bool get _vodRecovering =>
      contentItem.contentType != ContentType.liveStream &&
      _wasPlaying &&
      _errorHandler.hasPending;

  // Cine y series: la imagen parada sin que entre nada y sin que el motor lo
  // diga. Con la red caída sin más (nadie cierra la conexión) mpv ni pasa a
  // «cargando» ni da error hasta que se rinde, un minuto después o más.
  Timer? _freezeTimer;
  int _frozenSecs = 0;
  Duration _freezePos = Duration.zero;
  String _freezeStream = '';
  bool _freezeReading = false;

  /// Lleva [VodRecovery.freezeNotice] segundos así: se dice.
  bool _vodFrozen = false;

  void _watchFreeze() {
    _freezeTimer?.cancel();
    // Se salió mientras abría: nadie pararía ya este reloj.
    if (!mounted || _playerDisposed) return;
    _freezeTimer = Timer.periodic(
        const Duration(seconds: 1), (_) => unawaited(_freezeTick()));
  }

  void _thaw() {
    _frozenSecs = 0;
    if (!_vodFrozen) return;
    _vodFrozen = false;
    _bufferHudTick.value++;
  }

  Future<void> _freezeTick() async {
    if (!mounted || _playerDisposed || _freezeReading) return;
    final pos = _player.state.position;
    final moved = pos != _freezePos;
    _freezePos = pos;
    // Debería estar avanzando: ni en pausa, ni saltando, ni ya recuperándose.
    final due = !moved &&
        contentItem.contentType != ContentType.liveStream &&
        contentItem.url.startsWith('http') &&
        _lastGoodPosition != null &&
        _player.state.playing &&
        !_phoneAway &&
        !_player.state.completed &&
        !hasError &&
        !isLoading &&
        !_preBuffering &&
        !_held &&
        _stopping == null &&
        !_tvHidden &&
        !_seekInProgress &&
        _pendingSeekTarget == null &&
        !_castCommitted &&
        !_reopenInProgress &&
        !_errorHandler.hasPending &&
        !(_decoder?.isWatching ?? false);
    if (!due) return _thaw();
    var stream = '', cached = '';
    _freezeReading = true;
    try {
      const limit = Duration(milliseconds: 800);
      stream = await MpvProperties.read(_player, 'stream-pos')
          .timeout(limit, onTimeout: () => '');
      cached = await MpvProperties.read(_player, 'demuxer-cache-duration')
          .timeout(limit, onTimeout: () => '');
    } catch (_) {
    } finally {
      _freezeReading = false;
    }
    if (!mounted || _playerDisposed) return;
    final before = _freezeStream;
    _freezeStream = stream;
    final left = double.tryParse(cached);
    // Solo con pruebas de que no entra nada: sin nada guardado por delante y
    // sin que se lea un byte más. Lento pero llegando no es un corte, y con
    // colchón lo que falla no es la red.
    if (stream.isEmpty ||
        stream != before ||
        left == null ||
        left >= 0.5 ||
        _player.state.position != pos ||
        _errorHandler.hasPending ||
        _reopenInProgress) {
      return _thaw();
    }
    _frozenSecs++;
    if (_frozenSecs >= VodRecovery.freezeNotice && !_vodFrozen) {
      _vodFrozen = true;
      _bufferHudTick.value++;
    }
    // «Cargando» puede ser solo una red lenta, y reabrir lo empeoraría: más
    // margen.
    if (_frozenSecs <
        (_player.state.buffering
            ? VodRecovery.freezeReopenBuffering
            : VodRecovery.freezeReopen)) {
      return;
    }
    LiveEvents.instance.note('cine parado', {'s': _frozenSecs});
    _frozenSecs = 0;
    // Como una película que se acaba antes de tiempo: reintentos y mismo punto.
    _handlePlaybackError('Failed to open ${contentItem.url}', cut: true);
    _vodFrozen = false; // desde aquí lo dice el reintento en espera
    _bufferHudTick.value++;
  }

  /// Ya se ha contado el fallo de esta apertura.
  bool _failureSeen = false;

  /// Aperturas fallidas seguidas, y cuántas porque el servidor no deja o no lo
  /// tiene (solo se sabe de todas con el intermediario).
  int _failures = 0;
  bool _asked = false;

  void _newTries() {
    _errorHandler.reset();
    _cutAt = null;
    _cutRepeats = 0;
    _failures = _definitive = 0;
    _failureSeen = _asked = false;
  }

  /// Aperturas pedidas al motor.
  int _opens = 0;

  /// Las preguntas al servidor de antes de este número ya no interesan.
  int _asks = 0;

  void _stopAsking() {
    _asks++;
    PlayerLinks.stopAsking();
  }

  /// Nada más contra el proveedor: se está saliendo.
  void _stopRetries() {
    _errorHandler.cancelPending();
    _freezeTimer?.cancel();
    _liveTimer?.cancel();
    _waitTimer?.cancel();
    _cutTimer?.cancel();
    _glitchTimer?.cancel();
    _stopAsking();
  }

  /// Cine y series: si no deja (o no existe) dos veces seguidas, no se insiste.
  /// El intermediario ya sabe qué le contestaron. Sin él se pregunta una sola
  /// vez, tras el segundo fallo y con el motor ya parado: la conexión se cierra
  /// antes de que toque reabrir.
  Future<void> _stopIfDefinitive(String error, Duration within) async {
    final mine = _asks;
    final clock = Stopwatch()..start();
    final uri =
        _player.state.playlist.medias.elementAtOrNull(_currentItemIndex)?.uri;
    // El aviso del intermediario llega desde otro isolate, quizá después que el
    // de mpv; y mpv puede estar pasando solo al siguiente, que se para.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (mine != _asks || hasError) return;
    if (uri != null && QuickOpen.original(uri) != uri) {
      // Igual que sin él: al abrir, dos aperturas fallidas y que la respuesta
      // sea que no; tras un corte, que lo sea en dos reaperturas seguidas.
      final failure = OpenFailure.of(QuickOpen.statusOf(QuickOpen.original(uri)));
      if (!_wasPlaying && _failures < VodRecovery.failuresToAsk) return;
      if (!_refuses(failure)) return;
    } else {
      if (!VodRecovery.shouldAsk(
          wasPlaying: _wasPlaying,
          failures: _failures,
          asked: _asked,
          confirming: _definitive > 0)) {
        return;
      }
      if (_stopping case final stopping?) {
        await stopping.timeout(within, onTimeout: () {});
      }
      final left = within - clock.elapsed - const Duration(milliseconds: 100);
      if (mine != _asks || _stopping != null || left <= Duration.zero) return;
      _asked = true;
      final status = await _askStatus(within: left);
      if (mine != _asks || hasError) return;
      if (VodRecovery.answersWell(status) && _wasPlaying) {
        // El servidor ya contesta: no hay por qué agotar la espera.
        if (_errorHandler.cancelPending()) unawaited(_autoReopen());
        return;
      }
      if (!_refuses(OpenFailure.of(status))) return;
    }
    if (_errorHandler.cancelPending()) _showPlaybackError(error);
  }

  /// Respuestas definitivas seguidas.
  int _definitive = 0;

  /// Verdadero cuando ya no hay que insistir ([VodRecovery.refusalsToStop]).
  bool _refuses(OpenFailure failure) {
    if (VodRecovery.after(failure) == VodStep.retry) {
      _definitive = 0;
      return false;
    }
    // El corte mismo no cuenta: aún no se ha reabierto ni una vez.
    if (_wasPlaying && _lossTries == 0) return false;
    return ++_definitive >=
        VodRecovery.refusalsToStop(failure, wasPlaying: _wasPlaying);
  }

  /// Una película o un episodio que acaba antes de tiempo: un corte, salvo que
  /// al reabrirlo vuelva a acabar en el mismo sitio.
  Duration? _cutAt;

  int _cutRepeats = 0;

  /// Falso cuando ya no es un corte: reabierto [VodRecovery.sameSpotCuts] veces,
  /// vuelve a acabar en el mismo punto. Una red que va y viene puede cortar dos
  /// veces seguidas sin que llegue a avanzar.
  bool _isNewCut() {
    final at = _lastGoodPosition;
    if (at == null) return false;
    final before = _cutAt;
    _cutAt = at;
    if (before == null || (at - before).abs() > VodRecovery.sameSpot) {
      _cutRepeats = 0;
      return true;
    }
    return ++_cutRepeats < VodRecovery.sameSpotCuts;
  }

  /// Lo que se estaba viendo se ha cortado. Un canal que aún no ha abierto, no.
  String? _lossLabel(AppLocalizations loc) {
    final live = contentItem.contentType == ContentType.liveStream;
    if (!_wasPlaying) {
      return !live && _lossTries > 0 ? loc.vivo_retrying_n(_lossTries) : null;
    }
    if (_waitCard) return null; // lo dice el aviso grande
    if (_doubtQuiet) return null; // comprobando un final: sin alarmar
    // Se ve y queda colchón: lo que pase con la conexión no llega a la imagen.
    if (live && (_liveBuffer?.covers ?? false)) return null;
    if (_lossTries > 0) return loc.vivo_conn_lost_n(_lossTries);
    // Cortado y esperando a la primera reapertura: que se sepa ya.
    if (!live && (_errorHandler.hasPending || _vodFrozen)) {
      return loc.vivo_conn_lost;
    }
    // Parado sin que entre nada unos 5 s: también una película, que mientras
    // tanto insiste por su cuenta el motor.
    return (_midPlayBuffering && _emptySamples >= 8) ||
            (live && (_relayWaiting || (_liveBuffer?.shown ?? false)))
        ? loc.vivo_conn_lost
        : null;
  }

  // Directo que se cuelga o se cierra sin que mpv dé error.
  Timer? _liveTimer;
  int _liveTries = 0;
  int _liveGoodTicks = 0;
  static const _liveWaits = [0, 2, 4, 8, 15, 15, 15, 15, 15, 30, 30, 30];

  /// Segundos de imagen desde la última apertura.
  Duration _seen = Duration.zero;

  void _resetLiveTries() {
    _liveTimer?.cancel();
    _stopWaiting();
    _liveTries = _liveGoodTicks = _lossTries = 0;
    _seen = Duration.zero;
  }

  /// Agotados los intentos rápidos de un canal que se estaba viendo: aviso con
  /// «Intentar de nuevo» y, por debajo, una apertura de vez en cuando. Se quita
  /// solo al volver la imagen.
  bool _waiting = false;
  Timer? _waitTimer;
  int _refusals = 0;
  bool _refusedNow = false;
  static const _waitEvery = Duration(seconds: 45);

  void _startWaiting() {
    if (_waiting) return;
    final key = PlayerLinks.recallKey(contentItem);
    _liveTimer?.cancel();
    _tvControls?.reset();
    _refusals = _gone = _lossTries = 0;
    setState(() => _waiting = true);
    _waitTimer?.cancel();
    _waitTimer = Timer.periodic(_waitEvery, (_) {
      if (!mounted || _playerDisposed || hasError) return _stopWaiting();
      if (PlayerLinks.recallKey(contentItem) != key) return _stopWaiting();
      if (_tvHidden) return; // al volver se reabre
      _refusedNow = false;
      unawaited(_reopenWhenFree());
    });
  }

  void _stopWaiting() {
    _waitTimer?.cancel();
    if (!_waiting) return;
    _waiting = false;
    if (!mounted) return;
    setState(() {});
    _focusTvRemote();
  }

  /// Seguidos, ya esperando: rechazos y «no existe».
  int _gone = 0;

  /// mpv dice «Failed to open» para todo: se le pregunta al servidor. Callado,
  /// caído o con otro error (5xx…) se sigue esperando. Si rechaza, no: se le da
  /// algún margen, porque al arrancar también puede rechazar. Un canal que se
  /// estaba viendo puede faltar (404) mientras el proveedor lo reinicia; tras
  /// unos 11 minutos así, es que ya no está.
  Future<void> _onWaitError(String error) async {
    if (!error.contains('Failed to open') || _refusedNow) return;
    _refusedNow = true;
    final key = PlayerLinks.recallKey(contentItem);
    final failure = await _askFailure();
    if (!mounted ||
        _playerDisposed ||
        !_waiting ||
        PlayerLinks.recallKey(contentItem) != key) {
      return;
    }
    _refusals = failure == OpenFailure.refused ? _refusals + 1 : 0;
    _gone = failure == OpenFailure.missing ? _gone + 1 : 0;
    if (_refusals >= 3 || _gone >= 10) _showPlaybackError(error);
  }

  Future<OpenFailure> _askFailure(
          {Duration within = const Duration(seconds: 5)}) async =>
      OpenFailure.of(await _askStatus(within: within));

  /// El código con el que contesta el servidor; null si calla.
  Future<int?> _askStatus(
      {Duration within = const Duration(seconds: 5)}) async {
    final mine = _asks;
    // Con el nombre de mpv: hay proveedores que contestan según quién pregunta.
    final agent = await MpvProperties.read(_player, 'user-agent')
        .timeout(const Duration(seconds: 1), onTimeout: () => '')
        .catchError((_) => '');
    if (mine != _asks) return null;
    PlayerLinks.askingLive =
        contentItem.contentType == ContentType.liveStream;
    final status = await PlayerLinks.httpStatus(
        contentItem.url, agent.isEmpty ? 'libmpv' : agent, within);
    if (mine == _asks) {
      _noteResponse(ProviderResponses.instance.of(contentItem.url));
    }
    return status;
  }

  /// Reabre el directo con espera creciente, contando los [waited] segundos que
  /// ya lleva parado. Agotada, un canal que se estaba viendo pasa a
  /// [_startWaiting] y uno que no ha llegado a abrir, a la pantalla de error.
  void _recoverLive({int waited = 0}) {
    if (!mounted ||
        _playerDisposed ||
        hasError ||
        _waiting ||
        _errorHandler.hasPending ||
        (_liveTimer?.isActive ?? false)) {
      return;
    }
    final key = PlayerLinks.recallKey(contentItem);
    // Entre corte y corte se ve: no es una caída, solo una emisión que se cierra.
    if (_seen >= const Duration(seconds: 5)) {
      if (_liveTries > 1) _liveTries = 1;
      _errorHandler.reset();
    }
    if (_watchedChannelKey == key && _liveTries >= _liveWaits.length) {
      _startWaiting();
      return;
    }
    if (_watchedChannelKey != key && _liveTries >= 5) {
      unawaited(_liveFailed('Failed to open ${contentItem.url}'));
      return;
    }
    final wait = _liveWaits[_liveTries] - waited;
    final at = _player.state.position;
    void go() {
      if (!mounted ||
          _playerDisposed ||
          hasError ||
          _errorHandler.hasPending ||
          PlayerLinks.recallKey(contentItem) != key ||
          // Volvió sola mientras esperaba.
          (!_player.state.completed && _player.state.position > at)) {
        return;
      }
      _liveTries++;
      unawaited(_autoReopen());
    }

    if (wait <= 0 && waited > 0) return go();
    // Medio segundo al menos: si no abrió, mpv lo dice justo después.
    _liveTimer = Timer(
        wait <= 0 ? const Duration(milliseconds: 500) : Duration(seconds: wait),
        go);
  }

  Timer? _cutTimer;

  /// Una película terminada antes de tiempo. Se espera: quedarse sin salida de
  /// vídeo también la «termina», y de eso se recupera el decodificador.
  void _watchCutShort() {
    final key = PlayerLinks.recallKey(contentItem);
    _cutTimer?.cancel();
    _cutTimer = Timer.periodic(const Duration(seconds: 3), (timer) {
      if (mounted && !_playerDisposed && (_decoder?.isWatching ?? false)) return;
      timer.cancel();
      if (!mounted ||
          _playerDisposed ||
          hasError ||
          _tvHidden ||
          _held ||
          _reopenInProgress ||
          _errorHandler.hasPending ||
          !_player.state.completed ||
          PlayerLinks.recallKey(contentItem) != key) {
        return;
      }
      if (_isNewCut()) {
        // Como un fallo al abrir: espera, reintentos y el mismo punto.
        _handlePlaybackError('Failed to open ${contentItem.url}', cut: true);
        return;
      }
      _announceEnd(); // dos veces en el mismo sitio: el archivo acaba ahí
      _showPlaybackError(context.loc.vivo_cut_short);
    });
  }

  void _announceEnd() {
    if (!ResponsiveHelper.isTelevisionDevice) return;
    EventBus().emit('cast_player_completed', contentItem.id.toString());
  }

  /// Duración del título mientras se veía: al pasar mpv al siguiente ya es otra.
  Duration _goodTotal = Duration.zero;

  /// Se quedó lejos del final. Sin margen de sobra no: la duración de algunos
  /// archivos es aproximada.
  ///
  /// Un archivo que declara bastante más de lo que trae (>5 % y >30 s) nunca
  /// pasa solo al siguiente: se reintenta y se avisa. El motor no dice si el
  /// fin fue del archivo o de la red, y sin eso no hay cómo distinguirlo.
  bool get _endedEarly =>
      _lastGoodPosition != null &&
      VodRecovery.endOf(_lastGoodPosition, _goodTotal) == VodEnd.cut;

  /// Dónde acabó cerca del final sin llegar a él, y se reabrió para comprobar
  /// si era un corte.
  Duration? _doubtAt;

  /// Parado mientras se comprueba.
  bool _doubtHolding = false;

  /// Acabó cerca del final, pero no en él, y aún no se ha comprobado: un corte
  /// ahí también «termina», y pasaría al episodio siguiente.
  bool get _endDoubtful {
    final at = _lastGoodPosition;
    if (VodRecovery.endOf(at, _goodTotal) != VodEnd.doubtful) return false;
    final before = _doubtAt;
    // Reabierto, vuelve a acabar en el mismo sitio: ese era el final.
    return before == null ||
        (at! - before).abs() > const Duration(seconds: 5);
  }

  /// Veces seguidas que la comprobación acaba sin dar ni una posición.
  int _doubtBlind = 0;

  /// Mientras se comprueba no se dice nada: lo normal es que sea el final de
  /// un archivo que declara más de lo que trae. Si la reapertura no abre, sí.
  bool _doubtQuiet = false;

  /// Verdadero si hay que comprobarlo: se apunta dónde, y quien llama reabre.
  bool _doubtEnd() {
    if (!_endDoubtful) return false;
    _doubtAt = _lastGoodPosition;
    _doubtHolding = _doubtQuiet = true;
    return true;
  }

  /// Donde se pidió abrir, mientras no haya imagen.
  Duration? _openingStart;

  /// La apertura retoma en la imagen clave anterior (`qa_vod_resume_key`).
  bool _keyResume = false;
  Duration? _keyTarget;

  /// Con la primera imagen de una apertura en imagen clave, los saltos vuelven
  /// a ser exactos. Mientras salta, mpv da como posición la pedida: esa no cuenta.
  void _exactSeeksAgain(Duration position) {
    if (!_keyResume) return;
    final target = _keyTarget ??= _openingStart ?? Duration.zero;
    if (position.inMilliseconds == target.inMilliseconds) return;
    _keyResume = false;
    unawaited(MpvProperties.write(_player, 'hr-seek', 'yes'));
    debugPrint('RENSI_CINE retomar imagen=${position.inSeconds}');
  }

  /// La apertura no llegó a dar imagen. Si mientras tanto se apagó el
  /// interruptor, los saltos vuelven a ser exactos ya, sin esperar a otro título.
  Future<void> _recheckKeyResume() async {
    if (!_keyResume || await qaVodResumeKey.read() == 1) return;
    if (_playerDisposed) return;
    _keyResume = false;
    await MpvProperties.write(_player, 'hr-seek', 'yes');
  }

  /// Agotados los reintentos. Un canal que se estaba viendo sigue esperando a un
  /// servidor caído; a uno que rechaza, no.
  Future<void> _giveUp(String message) async {
    unawaited(_recheckKeyResume());
    final key = PlayerLinks.recallKey(contentItem);
    if (contentItem.contentType == ContentType.liveStream &&
        message.contains('Failed to open') &&
        _watchedChannelKey == key &&
        !hasError) {
      final failure = await _askFailure();
      if (!mounted ||
          _playerDisposed ||
          hasError ||
          _seen > Duration.zero || // volvió mientras se preguntaba
          PlayerLinks.recallKey(contentItem) != key) {
        return;
      }
      if (failure == OpenFailure.refused) return _showPlaybackError(message);
      if (_liveTries < 4) _liveTries = 4; // ya se esperó al principio
      _recoverLive();
      return;
    }
    if (contentItem.contentType == ContentType.liveStream && !hasError) {
      return _liveFailed(message);
    }
    _showPlaybackError(message);
  }

  /// Vigilancia tras un error suelto de descodificación.
  Timer? _glitchTimer;
  int _glitchStill = 0;
  String? _glitchKey;

  /// El reintento en espera lo pidió esta vigilancia.
  bool _glitchRetry = false;

  // El audio falla sin parar: cuenta segundos, no errores (un trozo dañado de
  // 2 s ya da decenas).
  bool _audioFailed = false;
  int _silentSecs = 0;
  String? _silenceNoticeFor;

  /// Un trozo que no se descodifica no detiene nada: solo si la posición se para
  /// [_glitchLimit] segundos se reabre, con la espera y el tope de «Failed to
  /// open». Un minuto avanzando lo da por superado.
  void _watchGlitch(String error) {
    if (!mounted || _playerDisposed || hasError) return;
    final key = PlayerLinks.recallKey(contentItem);
    if (error.toLowerCase().contains('audio')) _audioFailed = true;
    if (_glitchKey == key && (_glitchTimer?.isActive ?? false)) return;
    _glitchTimer?.cancel();
    _glitchKey = key;
    _silentSecs = 0;
    final isLive = contentItem.contentType == ContentType.liveStream;
    var last = _player.state.position;
    var advanced = 0;
    _glitchStill = 0;
    _glitchTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted ||
          _playerDisposed ||
          hasError ||
          _held ||
          _waiting ||
          PlayerLinks.recallKey(contentItem) != key ||
          (!isLive && _player.state.completed)) {
        timer.cancel();
        return;
      }
      final pos = _player.state.position;
      final moved = pos > last;
      last = pos;
      _silentSecs = moved && _audioFailed ? _silentSecs + 1 : 0;
      _audioFailed = false;
      if (_silentSecs >= 5 && _silenceNoticeFor != key) {
        _silenceNoticeFor = key;
        _showNotice(context.loc.vivo_no_sound);
      }
      if (moved) {
        _glitchStill = 0;
        // Se recuperó sola: reabrir ahora cortaría algo que ya va bien.
        if (_glitchRetry) {
          _glitchRetry = false;
          _errorHandler.cancelPending();
        }
        if (++advanced < 60) return;
        timer.cancel();
        if (!_errorHandler.hasPending) _errorHandler.reset();
        return;
      }
      // Parada a propósito, o ya hay quien la reabra.
      if ((!_player.state.playing && !_player.state.completed) ||
          _tvHidden ||
          _seekInProgress ||
          _pendingSeekTarget != null ||
          _castCommitted ||
          _reopenInProgress ||
          _errorHandler.hasPending) {
        _glitchStill = 0;
        return;
      }
      if (++_glitchStill < _glitchLimit) return;
      _glitchStill = advanced = 0;
      if (_liveTimer?.isActive ?? false) return;
      _glitchRetry = true;
      _errorHandler.handleError(error, () {
        _glitchRetry = false;
        _autoReopen();
      }, _showPlaybackError, isLive: isLive, retry: true);
    });
  }

  static const _glitchLimit = 10;

  /// Pista elegida a mano en este canal: (canal, id).
  (String, String)? _liveAudio;

  /// mpv solo guarda lo que recibe de la pista puesta. En un archivo vuelve atrás
  /// a por la nueva; en un canal no puede, y se queda mudo todo lo que tenga
  /// adelantado (de segundos a un minuto) y después con la imagen parada otro
  /// tanto. Por eso «Sin audio» solo calla, y otra pista reabre el canal.
  Future<void> _chooseLiveAudio(AudioTrack track) async {
    if (track.id == 'no') {
      await _silenceLive(true);
      return _rescueLiveAudio();
    }
    await _silenceLive(false);
    await UserPreferences.setAudioTrack(track.language ?? 'null');
    final now = await MpvProperties.read(_player, 'aid')
        .timeout(const Duration(seconds: 1), onTimeout: () => '');
    if (!mounted || _playerDisposed) return;
    final auto = track.id == 'auto';
    // «Automático» que acaba en la pista que ya suena no cambia nada: reabrir
    // serían dos segundos de negro para oír lo mismo.
    final same = auto
        ? _liveAudio == null || await _autoAudioId() == now
        : track.id == now;
    if (!mounted || _playerDisposed) return;
    _liveAudio = auto ? null : (PlayerLinks.recallKey(contentItem), track.id);
    // Reabrir partiría la grabación en curso.
    if (same || DvrService.instance.isRecording) {
      // Solo si de verdad cambia en caliente: mpv callará lo adelantado.
      if (!same) _cinema.audio.userSwitchedTrackHot();
      await _player.setAudioTrack(track);
      return _rescueLiveAudio();
    }
    LiveEvents.instance.note('pista reabre');
    await _reopenWhenFree();
  }

  /// Ver [autoAudioTrackId]; se pregunta a mpv, que es quien elige.
  Future<String?> _autoAudioId() async {
    Future<String> ask(String name) => MpvProperties.read(_player, name)
        .timeout(const Duration(seconds: 1), onTimeout: () => '');
    final count = int.tryParse(await ask('track-list/count')) ?? 0;
    final audio = <({String id, bool isDefault})>[];
    for (var i = 0; i < count; i++) {
      if (await ask('track-list/$i/type') != 'audio') continue;
      audio.add((
        id: await ask('track-list/$i/id'),
        isDefault: await ask('track-list/$i/default') == 'yes',
      ));
    }
    return autoAudioTrackId(audio);
  }

  Future<void> _silenceLive(bool off) async {
    // Siempre se escribe: el indicador es de toda la app y el motor, de este
    // reproductor; así no pueden quedar distintos.
    if (PlayerState.liveAudioOff.value != off) {
      LiveEvents.instance.note('pista', {'mudo': off ? 'si' : 'no'});
    }
    PlayerState.liveAudioOff.value = off;
    EventBus().emit('player_track_changed', null);
    await MpvProperties.write(_player, 'mute', off ? 'yes' : 'no');
  }

  int _rescueOpens = 0;

  /// Ver [LiveAudioRescue].
  late final _audioRescue = LiveAudioRescue(
    read: () async {
      Future<double?> ask(String name) async => double.tryParse(
          await MpvProperties.read(_player, name)
              .timeout(const Duration(seconds: 1), onTimeout: () => ''));
      if (!mounted || _playerDisposed) return null;
      final sound = await ask('audio-pts');
      final cache = await ask('demuxer-cache-duration');
      if (!mounted || _playerDisposed) return null;
      final s = _player.state;
      return (
        position: s.position,
        audioPts: sound,
        cache: cache ?? 0,
        playing: s.playing,
        buffering: s.buffering,
        reopening: _reopenInProgress || _opens != _rescueOpens,
        hasAudio: s.track.audio.id != 'no' &&
            s.tracks.audio.any((t) => t.id != 'auto' && t.id != 'no'),
      );
    },
    reopen: () {
      debugPrint('RENSI_DIRECTO pista=colgada accion=reabrir');
      LiveEvents.instance.note('pista colgada', {'accion': 'reabrir'});
      unawaited(_reopenWhenFree());
    },
  );

  Future<void> _rescueLiveAudio() {
    _rescueOpens = _opens;
    return _audioRescue.arm();
  }

  /// La pista, antes de abrir un canal: cambiarla después lo deja mudo.
  Future<void> _primeLiveAudio() async {
    final language = await UserPreferences.getAudioTrack();
    if (_liveAudio?.$1 != PlayerLinks.recallKey(contentItem)) _liveAudio = null;
    await MpvProperties.write(_player, 'alang',
        const {'auto', 'null', 'no'}.contains(language) ? '' : language);
    await MpvProperties.write(_player, 'aid', _liveAudio?.$2 ?? 'auto');
    // Justo antes de abrir un canal: el anterior deja ya de pedir al proveedor.
    // Otro canal (o el mismo otra vez): lo que esperaba el relevo era del
    // anterior, y este puede no pasar por él.
    _relayWaiting = false;
    LiveRelay.closeAll();
    // «Empezar cuando haya N s»: se pide antes de cada apertura.
    await _liveStart?.arm();
    await _retimeBeforeOpen();
  }

  late final int _relayOwner = LiveRelay.newOwner();

  /// Lo que hace la vuelta de la red, un vigilante o un reintento tardío.
  @visibleForTesting
  Future<void> debugReopen() => _reopenCurrent();

  /// Como [_reopenCurrent], sin perderse si hay otra apertura en marcha.
  Future<void> _reopenWhenFree() async {
    final opens = _opens;
    while (_reopenInProgress) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      if (!mounted || _playerDisposed) return;
      // La que estaba en marcha no había abierto aún: ya es este reintento.
      if (_opens != opens) return;
      // Entretanto llegó otro aviso: ese reintento vale por este.
      if (_errorHandler.hasPending) return;
    }
    try {
      await _reopenCurrent();
    } catch (e) {
      if (!mounted || _playerDisposed) return;
      _handlePlaybackError('Failed to open: ${scrubCredentials(e)}');
    }
  }

  /// Retries exhausted / non-recoverable: show a real error screen with
  /// a Retry button instead of a transient SnackBar over a black frame.
  void _showPlaybackError(String message) {
    if (!mounted) return;
    _stopWaiting();
    _tvControls?.reset();
    _liveTimer?.cancel();
    _lossTries = 0;
    _relayWaiting = false;
    // Que «Preparando…» no siga delante, con el foco puesto.
    _preBufferTimer?.cancel();
    _preBufferClock.stop();
    setState(() {
      hasError = true;
      _vodWaiting = false;
      _preBuffering = _preBufferTooSlow = _stuckBuffering = false;
      _awaitingPicture = false;
      // Belt-and-braces: PlayerErrorHandler already scrubs, but this
      // string goes straight to a full-screen Text().
      errorMessage = scrubCredentials(message);
      _offline = false;
    });
    debugPrint('PLAYER ERROR -> $errorMessage');
    unawaited(_diagnose(message));
    _backFromFailedChannel();
    unawaited(isDeviceOffline().then((offline) {
      if (offline && mounted && hasError) setState(() => _offline = true);
    }));
    _finish(message.contains('Failed to open')
        ? PlayerEnd.networkError
        : PlayerEnd.playbackError);
  }

  /// mpv pasa solo al siguiente de la lista cuando uno no se abre: un rechazo
  /// del proveedor (límite de conexiones, cuenta) recorría la serie entera. Se
  /// queda en el título pedido, con los reintentos y el error de siempre.
  void _holdRefused(Playlist playlist) {
    final media = playlist.medias.elementAtOrNull(_currentItemIndex);
    final cut = !_openFailed && _lastGoodPosition != null;
    if (cut && !_isNewCut()) {
      // Dos veces en el mismo sitio: el archivo acaba ahí. Se dice, como en
      // una película; pasar al siguiente lo decide quien mira.
      _errorHandler.cancelPending();
      _showPlaybackError(context.loc.vivo_cut_short);
    } else if (!_openFailed || (!_errorHandler.hasPending && !hasError)) {
      // Retenido, sus avisos ya no cuentan: que quede siempre un reintento.
      _handlePlaybackError('Failed to open ${media?.uri}', cut: cut);
    }
    _held = true;
    _heldStart = _lastGoodPosition ?? media?.start;
    late final Future<void> stopping;
    stopping = _player.stop().catchError((Object e) {
      debugPrint('parar tras rechazo: ${scrubCredentials(e)}');
    }).whenComplete(() {
      if (identical(_stopping, stopping)) _stopping = null;
    });
    _stopping = stopping;
  }

  /// Reopen the current content. Live streams restart from the live edge;
  /// VOD/series resume from the last known position. Used by reconnect,
  /// error retry and the stall watchdog.
  Future<void> _reopenCurrent({Duration? startAt}) async {
    if (_playerDisposed || contentItem.url.isEmpty) return;
    // Coexistencia con casting (política "casting manda"): mientras se castea, o
    // el usuario ya se comprometió a enviar a la TV, NUNCA reabrir el stream
    // local. Cierra TODOS los caminos de reopen a la vez (watchdog de carga,
    // handler de conectividad, watchdog de stall, error-handler, ext-heal) →
    // ninguno puede provocar doble reproducción móvil+TV. En la TV receptora
    // _castingController() es null y _castCommitted false, así que su reopen de
    // stall en vivo queda intacto.
    if (_castCommitted || _castingController() != null) return;
    // Guarda de reentrada (hallazgo de QA): varios caminos pueden llamar aquí a
    // la vez (stall-timer, error-handler, conectividad, retry, live-watchdog).
    // Sin esto se solaparían dos `_player.open()` sobre el mismo player. Se pone
    // true SOLO tras pasar las guardas de arriba (si retornáramos antes, el flag
    // quedaría atascado en true y bloquearía todo reopen futuro).
    // Detrás del lanzador no se ocupa la conexión: se reabrirá al volver.
    // Ni bajo el PIN: se reabrirá al darlo.
    if (_tvHidden) {
      _tvResumeOnReturn = _tvReopenOnReturn = true;
      return;
    }
    if (_phoneAway) {
      _reopenOnResume = true;
      return;
    }
    if (_reopenInProgress) return;
    // Quien reabra tras un fallo del plano necesita antes por dónde sacarlo.
    if (_planeFailed) {
      _planeFailed = false;
      _planeRetried = null;
      // Vuelve a haber imagen: que no suene bajo la pantalla de error.
      if (hasError && mounted) setState(() => hasError = false);
      return _remountOutput(startAt);
    }
    // Con la pantalla de error delante nada reproduce ni suena por detrás (la
    // vuelta de la red, un vigilante o un reintento que quedara vivo). Quien
    // reintenta de verdad la quita antes ([_retryPlayback]).
    if (hasError) {
      debugPrint('RENSI_DIRECTO reapertura=descartada motivo=pantalla_de_error');
      LiveEvents.instance.note('reapertura descartada', {'motivo': 'error'});
      return;
    }
    _reopenInProgress = true;
    LiveEvents.instance.note('reapertura', {'n': _opens + 1});
    // Otra apertura: lo que el colchón sabía de la imagen ya no vale.
    _liveBuffer?.controller.reopened();
    _liveTimer?.cancel();
    _errorHandler.cancelPending(); // esta reapertura es ese reintento
    try {
      if (_stopping case final stopping?) {
        var stuck = false;
        await stopping.timeout(_stopLimit, onTimeout: () => stuck = true);
        if (_playerDisposed) return;
        if (stuck) {
          // El motor no atiende: otra apertura se quedaría en la misma cola.
          _errorHandler.reset();
          if (!hasError) _showPlaybackError('Failed to open: stop');
          return;
        }
      }
      // Los 12 s de `open()` cuentan desde que el motor puede atenderlo.
      if (!await _engineFree()) return;
      await _freeConnection();
      if (_playerDisposed) return;
      if (_tvHidden) {
        // Se fue durante la espera.
        _tvResumeOnReturn = _tvReopenOnReturn = true;
        return;
      }
      // Directo solo si el intermediario no está o falla él y no el proveedor: así
      // FFmpeg abre cada conexión antes de cerrar la anterior.
      final direct = contentItem.contentType == ContentType.liveStream ||
          !QuickOpen.running ||
          (_openFailed && !QuickOpen.providerFailed);
      _failedAhead.remove(contentItem.url);
      await _setQuickTimeout(!direct);
      if (_playerDisposed) return;
      // Lo que se haya avisado hasta aquí era de la apertura anterior.
      _errorHandler.cancelPending();
      _failureSeen = _glitchRetry = false;
      _opens++;
      if (contentItem.contentType == ContentType.liveStream) {
        // Una recarga (vigilante, red, salida remontada) también se mide; la
        // de un zapeo ya está en marcha.
        if (!LiveOpenTrace.instance.busy) {
          LiveOpenTrace.instance.begin('reapertura', hold: false);
        }
        LiveOpenTrace.instance.mark('abrir');
      }
      if (contentItem.contentType != ContentType.liveStream) _stopAsking();
      startAt ??= _heldStart;
      _doubtHolding = false;
      if (contentItem.contentType != ContentType.liveStream) {
        startAt ??= _vodResume;
      }
      _heldStart = null;
      _held = false;
      _openFailed = false;
      // Live streams are not seekable: passing start:Duration.zero makes libmpv
      // attempt a seek-to-0 on reopen, which fires the non-fatal
      // "Cannot seek … --force-seekable=yes" error (triggered by the 15s stall
      // watchdog). Omit start entirely for live; VOD/series keep their resume.
      // VOD/series: reanudar desde la posición REAL del player (no
      // _pendingWatchDuration, que se pone a null tras cada guardado de historial
      // → reabría en 0 y "reiniciaba desde el principio"). Live no lleva start.
      final isLive = contentItem.contentType == ContentType.liveStream;
      if (isLive) await _primeLiveAudio();
      if (_playerDisposed) return;
      var late = false;
      final Duration? start = startAt != null && !isLive
          ? startAt
          : computeReopenStart(
              isLive: isLive,
              // Tras un salto el motor conserva la posición del título anterior.
              livePos: _lastGoodPosition == null && !_hasStartedPlaying
                  ? Duration.zero
                  : _player.state.position,
              lastGood: _lastGoodPosition,
              // Sin haber llegado a verse, el 0 del motor no es una posición.
              pending: _openingStart ?? _pendingWatchDuration,
            );
      // Preserve a multi-item VOD queue: reopening a bare Media would collapse
      // the native Playlist to a single item and break jump/next for the rest of
      // the session. The current item's url is read live (it may have been
      // healed).
      if (_queue != null &&
          _queue!.length > 1 &&
          contentItem.contentType != ContentType.liveStream) {
        final medias = [
          for (var i = 0; i < _queue!.length; i++)
            _quickMedia(i == _currentItemIndex ? contentItem.url : _queue![i].url,
                i == _currentItemIndex ? start : null,
                direct: direct),
        ];
        await _player
            .open(Playlist(medias, index: _currentItemIndex), play: true)
            // Timeout defensivo (auditor): un `open()` colgado NO debe dejar
            // `_reopenInProgress=true` atascado bloqueando toda recuperación
            // futura. En el caso normal (open rápido) es transparente.
            .timeout(const Duration(seconds: 12), onTimeout: () => late = true);
      } else {
        await _player
            .open(_quickMedia(contentItem.url, start, direct: direct),
                play: true)
            .timeout(const Duration(seconds: 12), onTimeout: () => late = true);
      }
      // Puede que nadie más avise de una apertura que no vuelve.
      // Con un aviso ya en pantalla (motor bloqueado), manda ese.
      if (late && mounted && !_playerDisposed && !hasError && !_waiting) {
        _handlePlaybackError('Failed to open ${contentItem.url}');
      }
    } finally {
      _reopenInProgress = false;
      // GRACIA tras el reopen: reiniciar la línea base del watchdog en vivo para
      // que espere ~20s frescos antes de poder volver a disparar (el stream nuevo
      // tarda un momento en arrancar y avanzar; sin esto se dispararía en bucle).
      _resetLiveWatchdogBaseline();
    }
  }

  /// Reinicia la línea base del watchdog de avance en vivo: la posición actual
  /// pasa a ser el último avance conocido y el reloj arranca de cero. Se llama al
  /// (re)abrir, al reanudar, al salir de un buffering legítimo, en cada seek y al
  /// cambiar de contenido — cualquier evento tras el cual una posición "quieta"
  /// es esperada y NO debe contar hacia el umbral de reopen.
  void _resetLiveWatchdogBaseline() {
    _lastLiveAdvanceAt = DateTime.now();
    _lastLivePosMs = _player.state.position.inMilliseconds;
    _glitchStill = 0;
  }

  /// If a VOD failed because its cached container extension is stale, reopen
  /// with the next candidate extension. Returns true if a retry was started, so
  /// the normal error handler stands down. Silent and capped
  /// ([_maxExtHealAttempts]); after that the friendly error screen shows.
  Future<bool> _tryHealExtension(String error) async {
    if (_playerDisposed || !mounted) return false;
    if (contentItem.contentType != ContentType.vod || !isXtreamCode) {
      return false;
    }
    // "failed to recognize file format" is what a wrong extension (HTML body)
    // yields; a genuine network failure says "Failed to open" and belongs to
    // the retry/backoff path, not here.
    final e = error.toLowerCase();
    if (!(e.contains('recognize') || e.contains('format'))) return false;
    if (_extHealAttempts >= _maxExtHealAttempts) return false;

    final current = _urlExtension(contentItem.url);
    if (current != null) _triedExtensions.add(current);
    String? next;
    for (final cand in kVodExtensionCandidates) {
      if (!_triedExtensions.contains(cand)) {
        next = cand;
        break;
      }
    }
    if (next == null) return false;

    _triedExtensions.add(next);
    _extHealAttempts++;
    _pendingHealExtension = next;
    final healed = swapUrlExtension(contentItem.url, next);
    contentItem.url = healed;
    // Mirror onto the queue slot: the playlist listener reassigns `contentItem`
    // from `_queue[index]` on every reopen, so the queue entry must carry the
    // healed url too or the fix would be lost on the next reopen.
    if (_queue != null &&
        _currentItemIndex >= 0 &&
        _currentItemIndex < _queue!.length) {
      _queue![_currentItemIndex].url = healed;
    }
    debugPrint('EXT-HEAL -> retrying with .$next (attempt $_extHealAttempts)');
    _errorHandler.reset();
    await _reopenWhenFree();
    return true;
  }

  static String? _urlExtension(String url) {
    final q = url.indexOf('?');
    final base = q >= 0 ? url.substring(0, q) : url;
    final dot = base.lastIndexOf('.');
    final slash = base.lastIndexOf('/');
    return dot > slash ? base.substring(dot + 1).toLowerCase() : null;
  }

  void _resetHealStateIfContentChanged() {
    final id = contentItem.id.toString();
    if (id != _healContentId) {
      _healContentId = id;
      _triedExtensions.clear();
      _extHealAttempts = 0;
      _pendingHealExtension = null;
    }
  }

  /// User-triggered retry from the error screen.
  void _retryPlayback() {
    if ((_decoder?.isDead ?? false) ||
        (_plane?.blocked.value ?? false) ||
        VideoDecoderSession.processStuck) {
      unawaited(_restartApp());
      return;
    }
    // El motor aún no atiende: otro intento se pondría a la misma cola. Que
    // el botón no quede muerto: se dice, y se reintenta al liberarse.
    if (_engineWaits > 0) {
      if (mounted) setState(() => _engineAsked = true);
      return;
    }
    _newTries();
    _forgetResponse();
    _cutAt = null;
    _resetLiveTries();
    _decoder?.restart();
    _preBufferTooSlow = false; // cualquier reintento limpia el estado terminal
    // Reiniciar el watchdog de carga para el nuevo intento.
    _loadClock
      ..reset()
      ..start();
    _loadTicker?.cancel();
    _loadTicker = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted || !isLoading) {
        t.cancel();
        return;
      }
      setState(() {});
    });
    if (mounted) {
      setState(() {
        hasError = false;
        _vodWaiting = false;
        isLoading = true;
      });
    }
    _reopenCurrent().whenComplete(() {
      _loadTicker?.cancel();
      _loadClock.stop();
      if (mounted) setState(() => isLoading = false);
      _focusTvRemote();
    });
  }

  /// El foco estaba en «Reintentar», que desaparece al volver el vídeo: sin
  /// esto el mando se quedaría sin destinatario.
  void _focusTvRemote() {
    if (_tvControls == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _remoteFocusNode.requestFocus();
    });
  }

  /// Último recurso con el decodificador bloqueado. En la TV vuelve al mismo
  /// título, en el punto que guarda el historial.
  Future<void> _restartApp({bool auto = false}) async {
    String? link;
    try {
      await _saveWatchHistory().timeout(const Duration(seconds: 2));
      if (ResponsiveHelper.isTelevisionDevice) {
        link = await resumeLink(
                contentItem, AppState.currentPlaylist, getIt<AppDatabase>())
            .timeout(const Duration(seconds: 2));
      }
    } catch (_) {}
    if (auto && (!mounted || !await _mayRestartAlone(link))) return;
    await VideoDecoderService.restartApp(link: link);
  }

  /// ¿Puede la app reiniciarse sin que nadie lo pida? Solo si no se pierde nada:
  /// ni el título (salvo en la TV receptora, donde quizá no haya nadie con el
  /// mando y el móvil reconecta y lo vuelve a mandar) ni una descarga en curso.
  Future<bool> _mayRestartAlone(String? link) async {
    if (link == null && !_isCastReceiver) return false;
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed) {
      return false; // Android no deja volver a abrirse desde segundo plano
    }
    try {
      final pending = await (_database.select(_database.downloads)
            ..where((d) => d.status.isIn(const ['queued', 'downloading'])))
          .get()
          .timeout(const Duration(seconds: 2));
      return pending.isEmpty && await UserPreferences.claimDecoderRestart();
    } catch (_) {
      return false;
    }
  }

  void _onDecoderDead() {
    // Si mpv está bloqueado, la reapertura en curso no termina nunca.
    _reopenInProgress = false;
    setState(() {
      isLoading = false;
      hasError = true;
      // Que no quede delante el aviso de carga: su "Reintentar" no dice que
      // reinicia la app.
      _preBufferTimer?.cancel();
      _preBuffering = false;
      _preBufferTooSlow = false;
      _awaitingPicture = false;
      errorMessage = context.loc.dec_blocked;
    });
    if (_plane == null) unawaited(_offerAutoOutput());
  }

  /// Bloqueado con «Textura» puesta a mano en una TV donde «Automática» es el
  /// plano: reiniciar a secas volvería a lo mismo.
  bool _canLeaveTexture = false;

  Future<void> _offerAutoOutput() async {
    if (!await planeIsDefaultHere() ||
        await loadVideoSurfaceMode() != VideoSurfaceMode.textura ||
        !mounted ||
        !hasError) {
      return;
    }
    setState(() {
      _canLeaveTexture = true;
      errorMessage = context.loc.son_texture_blocked;
    });
  }

  Future<void> _leaveTexture() async {
    await UserPreferences.setVideoSurface('auto');
    await _restartApp();
  }

  late final CinemaSession _cinema;

  String get _decoderTitleKey => '${AppState.currentPlaylist?.id}/'
      '${contentItem.contentType.name}/${contentItem.id}';

  /// Crea el controlador de vídeo según la preferencia del usuario. En Android
  /// decide [VideoDecoderSession] (reglas en video_decoder_policy.dart).
  Future<VideoController> _createVideoController(String mode) async {
    final started = await startVideoDecoderSession(
      player: _player,
      preference: mode,
      isTelevision: ResponsiveHelper.isTelevisionDevice,
      titleKey: () => _decoderTitleKey,
      isLive: () => contentItem.contentType == ContentType.liveStream,
      reopen: (start) => _reopenCurrent(startAt: start),
      onFallback: () {
        if (!mounted) return;
        // El software ni siquiera llegó a dar imagen: que no se repita.
        if (_softwareTrial != null) {
          _softwareTrial?.cancel();
          unawaited(UserPreferences.setVideoDecoder('auto'));
        }
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
          content: Text(context.loc.dec_switching),
          duration: const Duration(seconds: 2),
        ));
      },
      onExhausted: (error, {required dead}) {
        if (!mounted) return;
        _onDecoderDead();
        if (!dead) {
          _backFromFailedChannel();
          errorMessage = scrubCredentials(error);
          _offline = false;
        } else if (_isCastReceiver) {
          unawaited(_restartApp(auto: true));
        }
      },
    );
    if (started == null) {
      return VideoController(
        _player,
        configuration: VideoControllerConfiguration(
            enableHardwareAcceleration: mode != 'software'),
      );
    }
    _decoder = started.$1;
    return started.$2;
  }

  void _onDolbyVision() {
    if (!mounted || _plane?.dolbyVisionProfile.value != 5) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(context.loc.son_dolby_vision_colors)));
  }

  String? _tooBigToldFor;

  /// «Software» elegido a mano y vídeo de más de 1080p: iría a saltos. Una vez por
  /// título, también si se reabre.
  Future<void> _onTooBigForSoftware() async {
    final id = contentItem.id;
    if (!(_plane?.tooBigForSoftware.value ?? false) || _tooBigToldFor == id) {
      return;
    }
    if (await UserPreferences.getVideoDecoder() != 'software') return;
    if (!mounted || contentItem.id != id || _tooBigToldFor == id) return;
    _tooBigToldFor = id;
    _showNotice(context.loc.son_software_too_big);
  }

  /// Monta la salida de vídeo: el plano si toca, y si no, textura. True si el
  /// reproductor se cerró entre medias y no hay que seguir.
  Future<bool> _mountOutput(String decoderMode, {bool software = false}) async {
    _softwareTrial?.cancel();
    _softwareTrial = null;
    final channel = PlayerLinks.recallKey(contentItem);
    final liveNow = contentItem.contentType == ContentType.liveStream;
    final byFields = !software &&
        await InterlacedCopy.remembered(channel,
            decoder: decoderMode, isLive: liveNow);
    // Directo al plano pierde imágenes con su cadencia (`live_cadence.dart`).
    final byCadence = !software &&
        !byFields &&
        await InterlacedCopy.rememberedCadence(channel,
            decoder: decoderMode, isLive: liveNow);
    final onPlane = await openOnPlane(
      _player,
      decoderMode: decoderMode,
      titleKey: _decoderTitleKey,
      isLive: widget.contentItem.contentType == ContentType.liveStream,
      tuned: _tuning,
      software: software,
      interlaced: !software && (byFields || byCadence),
    );
    if (onPlane.controller?.forInterlaced ?? false) {
      if (byFields) {
        LiveEvents.instance.note('entrelazado', {
          'modo': 'copia',
          'motivo': _fieldsMoved == channel ? 'detectado' : 'recordado',
        });
      } else if (_fieldsMoved != channel &&
          liveCadenceRemedy == LiveCadenceRemedy.copy) {
        // Recién detectado ya lo dijo [_onFields], con su cadencia.
        LiveEvents.instance.note('cadencia', {
          'remedio': LiveCadenceRemedy.copy.label,
          'motivo': 'recordado',
        });
      }
    }
    // Si se cerró entre medias, `_player.dispose()` ya suelta el plano.
    if (!mounted || _playerDisposed || onPlane.closed) return true;
    _planeMissing = onPlane.failed;
    // Reabrir un título que falló no debe dejar en textura a los siguientes.
    if (onPlane.lost case final lost?) {
      _planeLost = (content: contentItem.id, loss: lost);
    }
    _plane = onPlane.controller
      ?..fallback.addListener(_onPlaneFallback)
      ..blocked.addListener(_onPlaneBlocked)
      ..reopenRequests.addListener(_onPlaneReopen)
      ..starved.addListener(_onPlaneStarved)
      ..surfaceLost.addListener(_onSurfaceLost)
      ..refusedSubtitles.addListener(_onImageSubtitlesRefused)
      ..dolbyVisionProfile.addListener(_onDolbyVision)
      ..tooBigForSoftware.addListener(_onTooBigForSoftware);
    if (_plane != null || VideoDecoderSession.processStuck) return false;
    return _mountTexture(decoderMode);
  }

  Future<bool> _mountTexture(String decoderMode) async {
    // media_kit guarda un controlador por reproductor: si este ya pasó por
    // textura y volvió al plano, no repite `vid` ni `hwdec`.
    final again = _hadTexture;
    _hadTexture = true;
    final controller = await _createVideoController(decoderMode);
    if (!mounted || _playerDisposed) {
      unawaited(_decoder?.close());
      return true;
    }
    if (again) await _decoder?.port.applyMode(_decoder!.mode);
    _videoController = controller;
    unawaited(_watchSoftware());
    return !mounted || _playerDisposed;
  }

  bool _hadTexture = false;

  void _onPlaneReopen() {
    if (!mounted || _playerDisposed) return;
    unawaited(_reopenCurrent(startAt: _player.state.position));
  }

  /// Sin datos: el mismo aviso que una espera a mitad, no una pantalla de error.
  void _onPlaneStarved() {
    if (mounted) setState(() {});
  }

  void _onPlaneBlocked() {
    if (!mounted || _playerDisposed) return;
    if (_plane?.blocked.value ?? false) {
      _onDecoderDead();
      if (_isCastReceiver) {
        unawaited(_restartApp(auto: true)); // quizá no haya nadie con el mando
      }
    } else if (hasError && errorMessage == context.loc.dec_blocked) {
      setState(() => hasError = false); // se recuperó solo
      _focusTvRemote();
    }
  }

  /// El motor no trae con qué leer esa pista (PGS en Android).
  String _unreadableSubs(BuildContext context) =>
      hasOnlyUnreadableSubtitles(_player.state.tracks.subtitle)
          ? context.loc.son_subs_only_unsupported
          : context.loc.cin_subs_unsupported;

  void _onImageSubtitlesRefused() => _showNotice(_imageSubsRefusal(context));

  String _imageSubsRefusal(BuildContext context) => _plane?.softwareWorks ?? false
      ? context.loc.son_image_subs_too_big
      : context.loc.son_image_subs_unsupported;

  /// TV donde lo que pinta mpv no se ve en textura (en el plano sí).
  bool _softwareBroken = false;

  /// Por textura y con hardware, mpv tampoco puede pintar subtítulos de imagen:
  /// aquí se quedarían elegidos y sin verse.
  bool get _refusesImageSubs =>
      _softwareBroken &&
      _plane == null &&
      _decoder?.mode != VideoDecoderMode.software;

  SoftwareTrial? _softwareTrial;

  /// Solo en textura, y si lo eligió el usuario: en un respaldo no hay otra cosa que
  /// ofrecer.
  Future<void> _watchSoftware() async {
    _softwareTrial?.cancel();
    _softwareTrial = null;
    if (!await SoftwareTrial.isNeeded(await UserPreferences.getVideoDecoder()) ||
        !mounted ||
        _playerDisposed) {
      return;
    }
    _softwareTrial = SoftwareTrial(
      playing: () => _tvInBackground ||
              hasError ||
              _anyOverlayOpen ||
              !(ModalRoute.of(context)?.isCurrent ?? true) ||
              !_player.state.playing ||
              !_player.state.tracks.video.any((v) =>
                  v.id != 'auto' &&
                  v.id != 'no' &&
                  v.image != true &&
                  v.albumart != true)
          ? null
          : _player.state.position,
      ask: () async => mounted && await askIfPictureIsFine(context),
      revert: _leaveSoftware,
    )..start();
  }

  Future<void> _leaveSoftware() async {
    await UserPreferences.setVideoDecoder('auto');
    if (!mounted || _playerDisposed) return;
    _showNotice(context.loc.son_software_reverted);
    await _remountOutput();
  }

  void _showNotice(String text) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(text)));
  }

  /// Título nuevo tras uno que obligó a dejar el plano: se vuelve a él, salvo que
  /// el motivo siga en pie (otro episodio con el mismo códec).
  Future<void> _returnToPlane() async {
    final was = _planeLost;
    final lost = was?.loss;
    if (was == null ||
        lost == null ||
        was.content == contentItem.id ||
        lost.reason == PlaneFallbackReason.surfaceUnavailable) {
      return;
    }
    final codec = _videoCodec;
    if (codec.isEmpty) return;
    if (lost.reason == PlaneFallbackReason.codecUnsupported &&
        codec == lost.codec &&
        (lost.profile.isEmpty ||
            lost.profile ==
                await MpvProperties.read(
                        _player, 'current-tracks/video/codec-profile')
                    .timeout(const Duration(seconds: 2),
                        onTimeout: () => lost.profile))) {
      return;
    }
    if (_planeLost != was || !mounted || _playerDisposed) return;
    _planeLost = null;
    final list = _player.state.playlist;
    final start =
        list.medias.isEmpty ? null : list.medias[list.index].start;
    await _remountOutput(start ?? Duration.zero);
  }

  /// Vuelve a elegir por dónde sale el vídeo, desde cero, y reabre en [start] (o
  /// donde iba). [software]: sin salir del plano, decodifica el procesador.
  /// Sin [reopen], el flujo abierto sigue: solo cambia quién lo pinta (mpv
  /// vuelve a crear el decodificador de vídeo, como al volver de INICIO), sin
  /// otra conexión con el proveedor y sin cortar el sonido.
  Future<void> _remountOutput(
      [Duration? start, bool software = false, bool reopen = true]) async {
    final decoder = _decoder;
    final plane = _plane;
    _decoder = null;
    // Cambiar de salida reinicia el decodificador, se reabra o no el flujo:
    // nunca con el re-temporizado puesto.
    await _retimeBeforeOpen();
    setState(() => _videoController = _plane = null);
    await plane?.close();
    await decoder?.close();
    if (!mounted || _playerDisposed) return;
    if (VideoDecoderSession.processStuck) return _onDecoderDead();
    if (await _mountOutput(await UserPreferences.getVideoDecoder(),
        software: software)) {
      return;
    }
    if (VideoDecoderSession.processStuck) return _onDecoderDead();
    setState(() {});
    // Sin plano (cayó a textura) el vídeo no vuelve solo: ahí sí se reabre.
    if (!reopen && _plane != null) return;
    await _reopenCurrent(startAt: start);
  }

  String get _videoCodec =>
      _player.state.tracks.video
          .where((t) => t.id != 'auto' && t.id != 'no')
          .firstOrNull
          ?.codec
          ?.toLowerCase() ??
      '';

  /// El plano no puede con este título: seguir donde iba, con textura.
  /// En las TV MediaTek la textura se bloquea con algunos HEVC y solo se sale
  /// reiniciando la app: nunca se cae a ella con ese códec.
  bool get _textureBlocks =>
      _softwareBroken && const {'hevc', 'h265'}.contains(_videoCodec);

  /// Por dónde iba. mpv vuelve a cero al cerrar el archivo, y si no llegó a dar
  /// imagen vale el punto en que se pidió abrir.
  Duration get _resumePoint {
    final at = _player.state.position;
    if (at > Duration.zero) return at;
    final list = _player.state.playlist;
    return _lastGoodPosition ??
        list.medias.elementAtOrNull(list.index)?.start ??
        Duration.zero;
  }

  /// Canal con el que ya se cambió de salida por ser (o dejar de ser)
  /// entrelazado: una vez por canal elegido.
  String? _fieldsMoved;
  int _fieldsTurn = 0;

  /// Canal cuya salida se acaba de cambiar SIN reabrir el flujo: si el plano
  /// nuevo no da imagen, antes de nada se prueba lo mismo reabriendo.
  String? _fieldsInPlace;

  /// El relevo ha leído cómo es el vídeo del canal abierto ([TsFieldProbe]).
  /// Entrelazado con el decodificador directo al plano hace parpadear el panel:
  /// se recuerda el canal y se pasa, una vez, a que pinte mpv. Y al revés si se
  /// abrió por copia y ya no lo es.
  Future<void> _onFields(int owner, String url, bool interlaced,
      Map<String, Object> data) async {
    if (owner != _relayOwner || url != contentItem.url) return;
    // Con la lista: dos listas pueden usar el mismo id para canales distintos.
    final channel = PlayerLinks.recallKey(contentItem);
    LiveEvents.instance.note('campos', {'entrelazado': interlaced ? 1 : 0, ...data});
    final turn = ++_fieldsTurn;
    bool stale() =>
        !mounted ||
        _playerDisposed ||
        turn != _fieldsTurn ||
        PlayerLinks.recallKey(contentItem) != channel;
    // Una apertura en marcha acaba antes (12 s como mucho): remontar en medio
    // la dejaría a medias, y lo que se sabe del canal no debe perderse.
    if (!await _openingDone()) {
      if (!stale() && liveCadenceRemedy == LiveCadenceRemedy.retime) {
        LiveEvents.instance.note('cadencia', {
          'remedio': LiveCadenceRemedy.none.label,
          'motivo': 'apertura_sin_acabar',
        });
      }
      return;
    }
    if (stale()) return;
    // Solo donde se ha medido: en otra TV con el plano forzado no pinta mpv.
    final here = await planeIsDefaultHere();
    final decoder = await UserPreferences.getVideoDecoder();
    final isLive = contentItem.contentType == ContentType.liveStream;
    final allowed = here &&
        await InterlacedCopy.allowedNow(decoder: decoder, isLive: isLive);
    // Progresivo a 29,97/30: directo al plano pierde una imagen de cada
    // cuatro (`live_cadence.dart`). Mismo remedio y mismo único cambio.
    // La cabecera llega antes de que el reproductor tenga la pista de vídeo:
    // su cadencia se espera (sin ella no se puede re-temporizar).
    // (Por el plano directo se espera al final, sin retrasar lo demás; por
    // copia hace falta ya, para decidir el cambio de salida.)
    final waitable =
        here && isLive && decoder == 'auto' && !data.containsKey('codec');
    final container = interlaced
        ? null
        : await _containerFps(
            wait: waitable &&
                liveCadenceRemedy == LiveCadenceRemedy.retime &&
                liveCadenceByCopy,
            stale: stale);
    if (stale()) return;
    final fps = interlaced ? null : _cadenceFps(data, container);
    final cadenceKnown = interlaced || fps != null;
    final remedy = !here
        ? LiveCadenceRemedy.none
        : liveCadenceFor(
            isLive: isLive,
            decoder: decoder,
            interlaced: interlaced,
            fps: fps,
            height: (data['alto'] as num?)?.toInt() ?? 0);
    // Re-temporizar solo vale con la cadencia con la que mpv ya trabaja.
    final retime = remedy == LiveCadenceRemedy.retime &&
        liveRetimeAgrees(fps!, container);
    final cadenceAllowed = here &&
        liveCadenceByCopy &&
        InterlacedCopy.allowed(enabled: true, decoder: decoder, isLive: isLive);
    // Sin cadencia declarada no se deshace lo aprendido.
    final byCadence = cadenceAllowed &&
        (cadenceKnown
            ? remedy == LiveCadenceRemedy.copy || retime
            : await InterlacedCopy.rememberedCadence(channel,
                decoder: decoder, isLive: isLive));
    if (stale()) return;
    final plane = _plane;
    final first = data['primero'] == 1;
    final move = interlacedMove(
      allowed: interlaced ? allowed : byCadence,
      interlaced: interlaced || byCadence,
      onDirect: plane != null && plane.engine == PlaneEngine.direct,
      onCopy: plane?.forInterlaced ?? false,
      first: first,
      moved: _fieldsMoved == channel,
    );
    // Solo se aprende donde sirve (el plano) y con lo que se acaba de abrir.
    if (plane != null && allowed && (interlaced || first)) {
      await InterlacedChannels.note(channel, interlaced: interlaced);
      if (stale()) return;
    }
    if (plane != null && cadenceAllowed && cadenceKnown && (byCadence || first)) {
      await InterlacedChannels.note(channel,
          interlaced: byCadence, tag: InterlacedChannels.cadence);
      if (stale()) return;
    }
    if (plane != null &&
        byCadence &&
        fps != null &&
        remedy == LiveCadenceRemedy.copy) {
      LiveEvents.instance.note('cadencia', {
        'remedio': LiveCadenceRemedy.copy.label,
        'motivo': liveCadenceReason(fps),
      });
    }
    // El otro remedio: mismo plano, más despacio. Y de vuelta a 1,00× en
    // cuanto el canal abierto no es de esos.
    if (cadenceKnown) {
      final slow = plane != null &&
          plane.engine == PlaneEngine.direct &&
          remedy == LiveCadenceRemedy.slow;
      if (slow != (_cadenceSlow == channel)) {
        _cadenceSlow = slow ? channel : null;
        LiveEvents.instance.note('cadencia', {
          'remedio': (slow ? LiveCadenceRemedy.slow : LiveCadenceRemedy.none)
              .label,
          'motivo': slow ? liveCadenceReason(fps!) : 'otra_cadencia',
        });
      }
      if (_player.state.rate != _liveRate) await _player.setRate(_liveRate);
      if (stale()) return;
    }
    // Re-temporizar: se pone con la imagen ya por su camino, y se quita en
    // cuanto el canal abierto deja de ser de esos.
    Future<void> settleRetime() async {
      if (!cadenceKnown && _retimed == channel) return;
      final now = _plane;
      // Sin plano aún (se está montando): el tic espera y mira la salida.
      final onPath = now == null
          ? liveCadencePath == LiveCadencePath.direct
          : (liveCadencePath == LiveCadencePath.copy
              ? now.forInterlaced
              : now.engine == PlaneEngine.direct);
      final height = (data['alto'] as num?)?.toInt() ?? 0;
      var known = container;
      if (known == null && waitable && remedy == LiveCadenceRemedy.retime) {
        known = await _containerFps(wait: true, stale: stale);
        if (stale()) return;
      }
      final why = liveRetimeWhyNot(
              here: here,
              isLive: isLive,
              decoder: decoder,
              interlaced: interlaced,
              fps: fps,
              height: height,
              container: known) ??
          (onPath ? null : 'salida');
      if (why == null && remedy == LiveCadenceRemedy.retime && fps != null) {
        return _applyRetime(channel, fps);
      }
      // Toda negativa deja su motivo, con lo que se leyó.
      if (liveCadenceRemedy == LiveCadenceRemedy.retime) {
        LiveEvents.instance.note('cadencia', {
          'remedio': LiveCadenceRemedy.none.label,
          'motivo': why ?? 'regla',
          if (fps != null) 'fps': fps.toStringAsFixed(2),
          'alto': height,
          'contenedor': known?.toStringAsFixed(3) ?? '-',
          'decodificador': decoder,
        });
      }
      await _clearRetime(why ?? 'regla', false, true);
    }

    if (move == InterlacedMove.none || hasError || _planeFailed) {
      return settleRetime();
    }
    // Cambió a mitad de emisión con el usuario en pausa o viendo lo de antes:
    // remontar le haría perder el sitio. Ya está apuntado para la próxima vez.
    if (!first &&
        (!_player.state.playing ||
            !(_shift?.state.value?.atLive ?? true))) {
      LiveEvents.instance
          .note('entrelazado', {'modo': 'pendiente', 'motivo': 'retroceso'});
      return settleRetime();
    }
    _fieldsMoved = channel;
    if (move == InterlacedMove.toDirect) {
      LiveEvents.instance
          .note('entrelazado', {'modo': 'directo', 'motivo': 'progresivo'});
    }
    // El canal ya está abierto: no se vuelve a pedir al proveedor. Si así no
    // llegara imagen, [_onPlaneFallback] lo reintenta una vez reabriendo.
    _fieldsInPlace = channel;
    await _remountOutput(_resumePoint, false, false);
    if (stale()) return;
    await settleRetime();
  }

  /// Canal que va re-temporizado ([LiveCadenceRemedy.retime]): mpv ignora las
  /// marcas de tiempo del decodificador y reparte las imágenes a la cadencia
  /// con la que lo creó (la del contenedor), contando desde la última marca
  /// real. Por eso se pone SIEMPRE con el canal ya en marcha (`correct-pts=no`
  /// surte efecto en caliente), nunca antes de abrir: abierto así, el ancla
  /// sería la marca del primer paquete, no la de la primera imagen.
  ///
  /// Volver a anclar es conmutar: `yes`, unas imágenes con su marca real, y
  /// `no` otra vez. Sin saltos: no toca la caché ni el audio.
  String? _retimed;

  /// Canal en el que se retiró por pasarse de anclas: hasta el siguiente.
  String? _retimeDropped;

  /// La opción está puesta ahora mismo.
  bool _retimeOn = false;

  /// Se puso alguna vez en este reproductor: antes de abrir se quita.
  bool _retimeEver = false;
  bool _retimeTold = false;
  bool _retimePaused = false;
  double _retimeFps = 0;
  int _retimeSteady = 0, _retimeSince = 0, _retimeSeconds = 0;
  String? _retimePending;
  Duration? _retimeAt, _retimeSplice, _retimeSpliceFrom;
  Timer? _retimeTimer, _retimeBack;

  /// Conmutando: con la opción quitada hasta que pasen los 200 ms.
  bool _retimeWindow = false;
  double? _retimeWindowFrom;
  final _retimeWatch = LiveRetimeWatch();
  final _retimeBudget = LiveRetimeBudget();

  Future<void> _applyRetime(String channel, double fps) async {
    if (_retimed == channel || _retimeDropped == channel) return;
    _retimed = channel;
    _retimeFps = fps;
    _retimeOn = _retimeTold = _retimePaused = false;
    _retimeSteady = _retimeSince = 0;
    _retimePending = 'inicio';
    _retimeWaited = 0;
    _retimeAt = _retimeSplice = _retimeSpliceFrom = null;
    _retimeWatch.reset();
    _retimeBudget.reset();
    _retimeTimer?.cancel();
    _retimeTimer = Timer.periodic(
        const Duration(seconds: 1), (_) => unawaited(_retimeTick()));
  }

  /// Antes de cada apertura: nunca se abre con la opción puesta. Si el canal
  /// sigue siendo de esos, se vuelve a poner con la imagen ya en marcha.
  Future<void> _retimeBeforeOpen() async {
    if (!_retimeEver) return;
    _retimeBack?.cancel();
    _retimeOn = _retimeWindow = false;
    _retimeWindowFrom = null;
    _retimeSteady = 0;
    _retimeAt = _retimeSplice = _retimeSpliceFrom = null;
    if (_retimed != null) _retimePending = 'reapertura';
    await MpvProperties.write(_player, 'correct-pts', 'yes');
  }

  /// Fuera el re-temporizado. [always]: se escribe aunque aquí no conste
  /// puesto (al cambiar de canal no debe quedar pegado por una carrera).
  Future<void> _clearRetime(
      [String why = 'otro_canal', bool always = false, bool quiet = false]) async {
    final had = _retimed != null;
    _retimed = null;
    _retimeOn = _retimeWindow = false;
    _retimeWindowFrom = null;
    _retimePending = null;
    _retimeTimer?.cancel();
    _retimeTimer = null;
    _retimeBack?.cancel();
    _retimeBack = null;
    if (_playerDisposed || !(had || (always && _retimeEver))) return;
    await MpvProperties.write(_player, 'correct-pts', 'yes');
    if (had && !quiet) {
      LiveEvents.instance.note('cadencia',
          {'remedio': LiveCadenceRemedy.none.label, 'motivo': why});
    }
  }

  /// Una vez por segundo con un canal re-temporizado: lo pone cuando la imagen
  /// lleva dos segundos en marcha, y decide cuándo volver a anclar.
  Future<void> _retimeTick() async {
    final channel = _retimed;
    if (channel == null || _playerDisposed) return;
    bool gone() => _retimed != channel || _playerDisposed;
    _retimeSeconds++;
    if (PlayerLinks.recallKey(contentItem) != channel) return _clearRetime();
    final plane = _plane;
    // Remontando la salida: se espera.
    if (plane == null) {
      _retimeSteady = 0;
      return _retimeWaits('sin_plano');
    }
    // Otro decodificador (software, o lo cambió el usuario): fuera.
    final onPath = liveCadencePath == LiveCadencePath.copy
        ? plane.forInterlaced
        : plane.engine == PlaneEngine.direct;
    if (!onPath) return _clearRetime('salida');
    if (!_player.state.playing || _player.state.buffering) {
      _retimeSteady = 0;
      _retimeAt = null;
      _retimePaused = true;
      return _retimeWaits('sin_marcha');
    }
    final pos = _player.state.position;
    final last = _retimeAt;
    _retimeAt = pos;
    _retimeSteady++;
    if (!_retimeOn) {
      // A mitad de una conmutación manda su ventana, no este tic.
      if (_retimeSteady >= 2 && !_retimeWindow) await _retimeSet(channel);
      return;
    }
    _retimeSince++;
    Future<String> read(String name) => MpvProperties.read(_player, name)
        .timeout(const Duration(seconds: 1), onTimeout: () => '');
    final avsync = double.tryParse(await read('avsync'));
    final drops = int.tryParse(await read('decoder-frame-drop-count'));
    if (gone() || !_retimeOn) return;
    final splice = _retimeSplice, from = _retimeSpliceFrom;
    final jumped =
        last != null && ((pos - last).inMilliseconds - 1000).abs() > 1500;
    String? why;
    if (_retimePaused) {
      why = 'reanuda';
    } else if (jumped) {
      why = 'salto';
    } else if (splice != null &&
        (pos >= splice ||
            (from != null && pos < from - const Duration(seconds: 5)))) {
      why = 'empalme';
    } else if (_retimeWatch.dropped(drops)) {
      why = 'descartes';
    } else if (_retimeWatch.add(avsync)) {
      why = 'desfase';
    } else if (_retimeSince >= liveRetimePeriod) {
      why = 'periodo';
    }
    _retimePaused = false;
    if (why == null) return;
    if (why == 'empalme' || jumped) _retimeSplice = _retimeSpliceFrom = null;
    // Pausas y saltos son del usuario: no gastan del tope.
    final free = why == 'reanuda' || why == 'salto';
    if (!free && !_retimeBudget.allow(_retimeSeconds)) {
      _retimeDropped = channel;
      return _clearRetime('reanclajes');
    }
    // Conmutar: unas imágenes con su marca real, y otra vez a repartir.
    _retimeOn = false;
    _retimeWindow = true;
    _retimePending = why;
    _retimeWindowFrom = double.tryParse(await read('time-pos'));
    if (gone()) return;
    await MpvProperties.write(_player, 'correct-pts', 'yes');
    if (gone()) return;
    _retimeBack?.cancel();
    // Los 200 ms cuentan desde que la opción está quitada de verdad.
    _retimeBack = Timer(const Duration(milliseconds: 200), () {
      _retimeWindow = false;
      if (gone()) return;
      // En pausa (del usuario o de la caché) no pasan imágenes: lo pondrá el
      // tic cuando vuelva a haber dos segundos de marcha.
      if (_player.state.playing && !_player.state.buffering) {
        unawaited(_retimeSet(channel));
      }
    });
  }

  /// Elegido pero sin poner: a los 10 s se dice por qué (una vez), y se sigue
  /// esperando.
  void _retimeWaits(String why) {
    if (_retimeTold || _retimeOn || _retimeEver) return;
    if (++_retimeWaited != 10) return;
    LiveEvents.instance.note('cadencia', {
      'remedio': 'espera',
      'motivo': why,
      'playing': _player.state.playing ? 1 : 0,
      'buffering': _player.state.buffering ? 1 : 0,
    });
  }

  int _retimeWaited = 0;

  /// Pone la opción y dice, después, cómo quedó.
  Future<void> _retimeSet(String channel) async {
    if (_retimed != channel || _playerDisposed || _retimeOn) return;
    final why = _retimePending ?? 'inicio';
    final from = _retimeWindowFrom;
    _retimeWindowFrom = null;
    // ¿Pasó al menos una imagen con su marca real mientras estuvo quitada?
    // Al ponerlo por primera vez (o tras abrir) lleva dos segundos en marcha.
    var crossed = from == null;
    if (from != null) {
      final at = double.tryParse(await MpvProperties.read(_player, 'time-pos')
          .timeout(const Duration(seconds: 1), onTimeout: () => ''));
      crossed = at != null && at - from >= 1 / (_retimeFps > 0 ? _retimeFps : 30);
      if (_retimed != channel || _playerDisposed || _retimeOn) return;
    }
    _retimeOn = _retimeEver = true;
    _retimePending = null;
    _retimeSince = 0;
    _retimePaused = false;
    _retimeWatch.reset();
    await MpvProperties.write(_player, 'correct-pts', 'no');
    final now = await MpvProperties.read(_player, 'correct-pts')
        .timeout(const Duration(seconds: 1), onTimeout: () => '');
    if (_playerDisposed) return;
    // Se cambió de canal mientras tanto: que no quede puesta.
    if (_retimed != channel) {
      if (!_retimeOn) await MpvProperties.write(_player, 'correct-pts', 'yes');
      return;
    }
    if (!_retimeTold) {
      _retimeTold = true;
      LiveEvents.instance.note('cadencia', {
        'remedio': LiveCadenceRemedy.retime.label,
        'camino': liveCadencePath.label,
        'fps': _retimeFps.toStringAsFixed(2),
      });
    }
    final result = now.isEmpty
        ? 'sin_lectura'
        : now != 'no'
            ? 'fallo'
            : (crossed ? 'ok' : 'ok_sin_comprobar');
    LiveEvents.instance.note('cadencia', {'reancla': why, 'resultado': result});
    if (result == 'fallo') {
      _retimeDropped = channel;
      await _clearRetime('sin_efecto');
    }
  }

  /// El relevo ha empalmado o ha pasado una discontinuidad: las imágenes que
  /// falten descolocarían el reparto. Se vuelve a anclar cuando ese punto
  /// llega a la pantalla: por posición, así que la pausa y el retroceso lo
  /// retrasan lo que toque.
  Future<void> _retimeSpliced() async {
    final channel = _retimed;
    if (channel == null || _playerDisposed) return;
    final ahead = double.tryParse(await MpvProperties.read(
                _player, 'demuxer-cache-duration')
            .timeout(const Duration(seconds: 1), onTimeout: () => '')) ??
        0;
    if (_retimed != channel || _playerDisposed) return;
    final pos = _player.state.position;
    _retimeSpliceFrom = pos;
    _retimeSplice =
        pos + Duration(milliseconds: (ahead * 1000).round() + 500);
  }

  /// Canal que va a [liveCadenceSlowRate] por su cadencia
  /// ([LiveCadenceRemedy.slow]). Cualquier otro directo, a 1,00×.
  String? _cadenceSlow;

  double get _liveRate =>
      _cadenceSlow != null &&
              _cadenceSlow == PlayerLinks.recallKey(contentItem)
          ? liveCadenceSlowRate
          : 1;

  /// Imágenes por segundo del canal abierto: lo que declara su cabecera y, si
  /// no lo dice, lo que ya sepa el reproductor. `null` si no se sabe (u otro
  /// códec: solo está medido con H.264).
  double? _cadenceFps(Map<String, Object> data, double? container) {
    if (data['fps'] case final num fps) return fps.toDouble();
    if (data.containsKey('codec')) return null;
    return container;
  }

  /// La cadencia con la que el reproductor creó el decodificador, o `null`.
  /// Con [wait], se insiste cada medio segundo, hasta 30 s: la cabecera del
  /// relevo llega antes de que el reproductor tenga la pista de vídeo (1,4 s
  /// antes, medido en la TV), y con un canal lento o precarga, más.
  Future<double?> _containerFps(
      {bool wait = false, bool Function()? stale}) async {
    for (var i = 0;; i++) {
      final read = double.tryParse(await MpvProperties.read(
              _player, 'container-fps')
          .timeout(const Duration(seconds: 1), onTimeout: () => ''));
      if (read != null && read > 0) return read;
      if (!wait || i >= 60 || (stale?.call() ?? false)) return null;
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (!mounted || _playerDisposed) return null;
    }
  }

  /// Espera a que acabe la apertura en marcha. False si no acaba o se cerró.
  Future<bool> _openingDone() async {
    for (var i = 0; _reopenInProgress && i < 150; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (!mounted || _playerDisposed) return false;
    }
    return !_reopenInProgress;
  }

  /// Al elegir [item]: ¿va por un camino distinto del que está montado? El
  /// recordado entrelazado, por copia; cualquier otro, de vuelta al directo.
  Future<bool> _fieldsNeedRemount(ContentItem item) async {
    final plane = _plane;
    if (plane == null) return false;
    final decoder = await UserPreferences.getVideoDecoder();
    final isLive = item.contentType == ContentType.liveStream;
    final channel = PlayerLinks.recallKey(item);
    final byCopy = await planeIsDefaultHere() &&
        (await InterlacedCopy.remembered(channel,
                decoder: decoder, isLive: isLive) ||
            await InterlacedCopy.rememberedCadence(channel,
                decoder: decoder, isLive: isLive));
    return byCopy
        ? plane.engine == PlaneEngine.direct
        : plane.forInterlaced;
  }

  String? _planeRetried; // título con el que ya se insistió
  bool _planeFailed = false; // en pantalla de error por el plano
  bool _planeMissing = false; // se fue a textura porque no se pudo enganchar

  Future<void> _retryPlane(
      MpvPlaneController plane, PlaneFallbackReason reason) async {
    if (plane.reopened || _planeRetried == contentItem.id) {
      return _planeBySoftware(plane, reason);
    }
    _planeRetried = contentItem.id;
    debugPrint('RENSI_DEC reintento salida=plano motivo=${reason.name}');
    await _remountOutput(_resumePoint);
  }

  /// El hardware no puede con este título: mismo plano, con el procesador. Si tampoco,
  /// o si no llega al tamaño (más de 1080p), error.
  Future<void> _planeBySoftware(
      MpvPlaneController plane, PlaneFallbackReason reason) async {
    if (plane.software ||
        !plane.softwareKeepsUp ||
        reason == PlaneFallbackReason.surfaceUnavailable) {
      return _failPlane(reason.name);
    }
    debugPrint('RENSI_DEC respaldo salida=plano modo=software'
        ' motivo=${reason.name}');
    _showNotice(planeFallbackMessage(context, reason));
    _rememberLoss(plane, reason, toSoftware: true);
    await _remountOutput(_resumePoint, true);
  }

  void _rememberLoss(MpvPlaneController plane, PlaneFallbackReason reason,
      {bool toSoftware = false}) {
    final loss =
        (reason: reason, codec: _videoCodec, profile: plane.codecProfile);
    _planeLost = (content: contentItem.id, loss: loss);
    unawaited(planeFailed(loss,
        titleKey: _decoderTitleKey, toSoftware: toSoftware));
    if (reason == PlaneFallbackReason.codecUnsupported &&
        contentItem.contentType != ContentType.liveStream) {
      unawaited(rememberPlaneFailure(
          titleKey: _decoderTitleKey,
          codec: loss.codec,
          profile: loss.profile));
    }
  }

  /// Ni el plano ni nada que ofrecer: se para y se deja «Reintentar».
  Future<void> _failPlane(String reason) async {
    debugPrint('RENSI_DEC agotado salida=plano motivo=$reason');
    forgetPlaneFailure(_decoderTitleKey);
    // Un reintento en espera volvería a empezar toda la cadena contra el proveedor.
    _errorHandler.reset();
    _glitchTimer?.cancel();
    final plane = _plane;
    final decoder = _decoder;
    _decoder = null;
    _tvControls?.reset();
    _preBufferTimer?.cancel();
    _preBufferClock.stop();
    setState(() {
      _plane = null;
      _videoController = null;
      _planeFailed = hasError = true;
      isLoading = _preBuffering = _preBufferTooSlow = _stuckBuffering = false;
      errorMessage = context.loc.son_plane_failed;
      _planeLost = null;
    });
    // Parado del todo, no en pausa: sin salida, lo que se abriera sonaría sin
    // verse. Con el motor retenido, reintentar, zapear o reelegir pasan por
    // [_reopenCurrent], que antes monta el plano.
    _held = true;
    _heldStart = _resumePoint;
    unawaited(_unlessDisposed(_player.stop));
    await plane?.close();
    await decoder?.close();
    if (!mounted || _playerDisposed) return;
    if (VideoDecoderSession.processStuck) _onDecoderDead();
  }

  Future<void> _onPlaneFallback() async {
    final plane = _plane;
    final reason = plane?.fallback.value;
    if (plane == null || reason == null || !mounted || _playerDisposed) return;
    _keepSubtitle =
        (content: contentItem.id, track: _player.state.track.subtitle);
    // Tras cambiar de salida sin reabrir (canal entrelazado) no hay imagen: el
    // mismo camino, reabriendo el flujo, una vez. Solo si también falla sigue
    // el respaldo de siempre (software, con aviso).
    if (_fieldsInPlace != null &&
        _fieldsInPlace == PlayerLinks.recallKey(contentItem) &&
        reason != PlaneFallbackReason.surfaceUnavailable) {
      _fieldsInPlace = null;
      debugPrint('RENSI_DEC reintento salida=plano motivo=${reason.name}'
          ' tras=cambio_sin_reabrir');
      return _remountOutput(_resumePoint);
    }
    if (_textureBlocks && !plane.software) return _retryPlane(plane, reason);
    if (_softwareBroken && reason != PlaneFallbackReason.surfaceUnavailable) {
      return _planeBySoftware(plane, reason);
    }
    _showNotice(planeFallbackMessage(context, reason));
    _rememberLoss(plane, reason);
    setState(() => _plane = null);
    // Primero suelta la superficie; la textura escribe lo mismo.
    await plane.close();
    if (!mounted || _playerDisposed) return;
    if (VideoDecoderSession.processStuck) return _onDecoderDead();
    final mode = reason.needsSoftware
        ? 'software'
        : await UserPreferences.getVideoDecoder();
    if (!mounted || _playerDisposed) return;
    if (await _mountTexture(mode)) return;
    setState(() {});
    await MpvProperties.write(_player, 'deinterlace', 'yes');
    await _reopenCurrent(); // reanuda en la posición actual
  }

  Future<void> _initializePlayer() async {
    if (!mounted) return;
    // Se está grabando otro canal: abrir esto sería una segunda conexión con
    // el proveedor. Antes de abrir nada, se pregunta.
    if (!_recordingGatePassed) {
      if (!await _mayOpenWhileRecording(contentItem)) {
        if (mounted) {
          final nav = Navigator.of(context);
          if (nav.canPop()) nav.pop();
        }
        return;
      }
      _recordingGatePassed = true;
      if (!mounted) return;
    }
    _syncRecording();
    // Se pide turno ya, sin esperarlo: lo de abajo se prepara mientras tanto.
    final engine = _engineFree();
    final live = contentItem.contentType == ContentType.liveStream;
    // Dónde se va el tiempo hasta la imagen, y que la programación no se pida
    // al proveedor mientras tanto ([LiveOpenTrace]).
    if (live) LiveOpenTrace.instance.begin('inicio');

    // Arranca el watchdog de carga: refresca el indicador cada segundo mientras
    // dure "Preparando…", para mostrar el tiempo transcurrido y, pasado un
    // umbral, ofrecer Reintentar si la apertura se cuelga.
    _autoRetried = false;
    _loadClock
      ..reset()
      ..start();
    _loadTicker?.cancel();
    _loadTicker = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted || !isLoading) {
        t.cancel();
        return;
      }
      // Auto-reintento UNA vez: si el PRIMER intento sigue en "Preparando…" tras
      // 8s (típico en algunas cajas de TV donde el primer arranque se atasca), se
      // reintenta solo — como el usuario tenía que pulsar Reintentar a mano, que
      // sí funciona. Luego, si vuelve a colgarse, aparece el botón manual a los 12s.
      // Con el decodificador atascado reintentar es reiniciar la app: eso no.
      // Ni esperando al motor: el reintento se pondría a la misma cola.
      if (!_autoRetried &&
          _engineWaits == 0 &&
          !VideoDecoderSession.processStuck &&
          _loadClock.elapsed >= const Duration(seconds: 8)) {
        _autoRetried = true;
        t.cancel();
        _retryPlayback();
        return;
      }
      setState(() {});
    });

    // Cada await de la preparación va con timeout: en algunas cajas de TV uno
    // de estos se colgaba en el PRIMER intento (sin lanzar error) y dejaba el
    // arranque en "Preparando…" para siempre; el reintento funcionaba porque se
    // los salta. Con timeout, si uno tarda, se usa un valor por defecto y el
    // arranque continúa igual (auto-recuperación del primer intento).
    PlayerState.subtitleConfiguration = await getSubtitleConfiguration()
        .timeout(const Duration(seconds: 6),
            onTimeout: () => const SubtitleViewConfiguration());

    PlayerState.backgroundPlay = await UserPreferences.getBackgroundPlay()
        .timeout(const Duration(seconds: 4), onTimeout: () => true);
    _audioHandler.setPlayer(_player);
    _tvEngineReady = true;
    _createTvControls();
    final decoderMode = await UserPreferences.getVideoDecoder()
        .timeout(const Duration(seconds: 4), onTimeout: () => 'auto');
    if (!mounted || _playerDisposed) return;
    await VideoDecoderSession.previousReleased();
    await MpvPlaneController.previousReleased(); // nada, si no hubo plano
    if (!mounted || _playerDisposed) return;
    // Con el reproductor anterior aún cerrándose, montar la salida y abrir
    // esperarían detrás de él: se espera aquí, y los plazos de la carga (el
    // reintento de los 8 s, el botón de los 12) cuentan desde que hay motor.
    final waitFrom = _loadClock.elapsed;
    if (!await engine) return;
    if (_loadClock.elapsed - waitFrom >= const Duration(seconds: 1)) {
      _loadClock
        ..reset()
        ..start();
    }
    // Atascado no se abre otro encima, pero aún se puede enviar a otra pantalla.
    if (live) LiveOpenTrace.instance.mark('ajustes');
    if (!VideoDecoderSession.processStuck && await _mountOutput(decoderMode)) {
      return;
    }
    if (live) LiveOpenTrace.instance.mark('salida');
    // El intento de enganchar el plano también pudo dejarlo atascado.
    final stuck = VideoDecoderSession.processStuck;

    // Coexistencia móvil↔TV — política "el casting manda": si YA se está
    // casteando, NO reproducir aquí (evita doble reproducción y controles
    // desincronizados). Reenviar el título a la TV reutilizando la sesión y
    // volver a la navegación; el mini-control refleja el nuevo título.
    final castingNow = _castingController();
    if (castingNow != null) {
      // Matar el watchdog de carga antes del await del recast: si no, su
      // auto-reintento a 8s reabriría el stream LOCAL mientras se reenvía a la TV.
      _loadTicker?.cancel();
      _loadClock.stop();
      await _recastToTv(castingNow);
      return;
    }

    // Gate de casting (solo móvil): ofrecer enviar a la TV ANTES de cargar el
    // stream aquí (para no gastar datos). Si se elige enviar, no abrimos local.
    // En DATOS MÓVILES no hay LAN donde pueda vivir un receptor, así que
    // preguntar "¿enviar a la TV?" es pura fricción (el descubrimiento fallaría
    // a los 4s con 'no_devices'): se suprime el prompt y se reproduce local.
    // Conservador: solo se salta cuando la red es EXCLUSIVAMENTE celular (ver
    // ConnectivityHelper), nunca en Wi‑Fi/Ethernet/VPN ni ante ambigüedad.
    final wantCastGate = _needsCastGate();
    final onCellularOnly =
        wantCastGate && await ConnectivityHelper.isCellularOnly();
    if (!mounted) return; // el widget pudo desmontarse durante el await de red
    if (wantCastGate && !onCellularOnly) {
      _castGateActive = true;
      setState(() {});
      // Resolver el meta TMDb en paralelo mientras el usuario decide/empareja:
      // así, si elige "Enviar a la TV", el LOAD ya lo lleva sin añadir latencia.
      _kickoffCastMeta();
      _startCastGateCountdown();
      if (!await _castGate!.future) return;
    }

    if (stuck) {
      if (!mounted) return;
      _loadTicker?.cancel();
      _loadClock.stop();
      _onDecoderDead();
      unawaited(_restartApp(auto: true));
      return;
    }
    // Hay ajustes de sonido y subtítulos que mpv solo lee al abrir.
    await _cinema.prepare();
    if (!mounted || _playerDisposed) return;

    // Picture-in-Picture: arm auto-enter on user-leave-hint and keep the
    // native side in sync with the video aspect ratio.
    unawaited(_setupPip());
    PipService.instance.isInPip.addListener(_onPipModeChanged);

    // Sleep timer: pause playback when the countdown reaches zero.
    _sleepTimerSubscription =
        SleepTimerService.instance.onFire.listen((_) {
      if (_player.state.playing) _player.pause();
    });

    // Channel-number entry (TV remote): jump to channel queue[N-1] on commit.
    _channelBufferSubscription = _channelBuffer.onCommit.listen(_jumpToChannel);

    var watchHistory = await watchHistoryService
        .getWatchHistory(
          AppState.currentPlaylist!.id,
          isXtreamCode
              ? contentItem.id
              : contentItem.m3uItem?.id ?? contentItem.id,
        )
        .timeout(const Duration(seconds: 4), onTimeout: () => null);

    List<MediaItem> mediaItems = [];
    var currentItemIndex = 0;

    if (_queue != null) {
      for (int i = 0; i < _queue!.length; i++) {
        final item = _queue![i];
        // Un directo no se reanuda: con 1.000 canales eran 1.000 consultas.
        final itemWatchHistory = item.contentType == ContentType.liveStream
            ? null
            : await watchHistoryService
                .getWatchHistory(
                  AppState.currentPlaylist!.id,
                  isXtreamCode ? item.id : item.m3uItem?.id ?? item.id,
                )
                .timeout(const Duration(seconds: 4), onTimeout: () => null);

        mediaItems.add(
          MediaItem(
            id: item.id.toString(),
            title: item.name,
            artist: _getContentTypeDisplayName(),
            album: AppState.currentPlaylist?.name ?? '',
            artUri: item.imagePath.isNotEmpty
                ? Uri.tryParse(item.imagePath)
                : null,
            playable: true,
            extras: {
              'url': item.url,
              // Resume del ítem actual: el override AUTORITATIVO si viene (hoy el
              // receptor de cast, que recibe la posición del móvil en el LOAD),
              // si no el historial local. Para el resto de la cola, solo historial.
              'startPosition': PlayerLinks.same(item, contentItem)
                  ? _resumeMsFor(itemWatchHistory)
                  : _historyStartMs(itemWatchHistory),
            },
          ),
        );

        if (PlayerLinks.same(item, contentItem)) {
          currentItemIndex = i;
          _currentItemIndex = i;

          if (contentItem.contentType == ContentType.liveStream) {
            currentItemIndex = 0;
            _currentItemIndex = 0;
            contentItem = item;

            mediaItems.add(
              MediaItem(
                id: item.id.toString(),
                title: item.name,
                artist: _getContentTypeDisplayName(),
                album: AppState.currentPlaylist?.name ?? '',
                artUri: item.imagePath.isNotEmpty
                    ? Uri.tryParse(item.imagePath)
                    : null,
                playable: true,
                extras: {'url': item.url, 'startPosition': 0},
              ),
            );

            EventBus().emit('player_content_item', item);
            EventBus().emit('player_content_item_index', i);
          }
        }
      }

      _loadStage = 'audio';
      if (live) LiveOpenTrace.instance.mark('cola');
      await _audioHandler
          .setQueue(mediaItems, initialIndex: currentItemIndex)
          .timeout(const Duration(seconds: 8), onTimeout: () {});
      if (live) LiveOpenTrace.instance.mark('sonido');

      _loadStage = 'open';
      await _prepareQuickOpen();
      await _freeConnection();
      if (_playerDisposed) return;
      if (contentItem.contentType != ContentType.liveStream) {
        _openingStart = Duration(
            milliseconds: mediaItems
                    .elementAtOrNull(currentItemIndex)
                    ?.extras!['startPosition'] as int? ??
                0);
        var playlist = mediaItems.map((mediaItem) {
          final url = mediaItem.extras!['url'] as String;
          final startMs = mediaItem.extras!['startPosition'] as int;
          return _quickMedia(url, Duration(milliseconds: startMs));
        }).toList();

        await _player.open(
          Playlist(playlist, index: currentItemIndex),
          play: true,
        );
      } else {
        // También aquí (un canal dentro de su lista, lo habitual): con la pista
        // puesta después, mpv calla lo adelantado y puede quedarse colgado.
        await _primeLiveAudio();
        if (_playerDisposed) return;
        LiveOpenTrace.instance.mark('abrir');
        await _player.open(Media(LiveRelay.urlFor(contentItem.url, owner: _relayOwner)));
      }
      _loadStage = 'ready';
    } else {
      final mediaItem = MediaItem(
        id: contentItem.id.toString(),
        title: contentItem.name,
        artist: _getContentTypeDisplayName(),
        artUri: contentItem.imagePath.isNotEmpty
            ? Uri.tryParse(contentItem.imagePath)
            : null,
        extras: {
          'url': contentItem.url,
          'startPosition': _resumeMsFor(watchHistory),
        },
      );

      // if (contentItem.contentType == ContentType.liveStream) {
      //   liveStreamContentItem = contentItem;
      // }

      _loadStage = 'audio';
      if (live) LiveOpenTrace.instance.mark('cola');
      await _audioHandler
          .setQueue([mediaItem]).timeout(const Duration(seconds: 8),
              onTimeout: () {});
      if (live) LiveOpenTrace.instance.mark('sonido');

      _loadStage = 'open';
      await _prepareQuickOpen();
      await _freeConnection();
      if (_playerDisposed) return;
      _openingStart =
          live ? null : Duration(milliseconds: _resumeMsFor(watchHistory));
      if (live) await _primeLiveAudio();
      if (_playerDisposed) return;
      if (live) LiveOpenTrace.instance.mark('abrir');
      await _player.open(
        Playlist([
          // Un directo ni tiene posición ni pasa por el intermediario, aunque su
          // dirección acabe como la de una película.
          _quickMedia(
              contentItem.url,
              live
                  ? null
                  : Duration(milliseconds: _resumeMsFor(watchHistory)),
              direct: live),
        ]),
        play: true,
      );
      _loadStage = 'ready';
    }

    // Pre-buffer: pausa el video y llena caché; muestra velocidad/buffer/estado
    // y reproduce al haber colchón suficiente (o al forzar). Cubre además el
    // caso de cargas infinitas / errores de conexión con estado visible.
    _startPreBuffer();

    _connectivitySubscription = Connectivity().onConnectivityChanged.listen((
      List<ConnectivityResult> results,
    ) async {
      bool hasConnection = results.any(
        (connectivity) =>
            connectivity == ConnectivityResult.mobile ||
            connectivity == ConnectivityResult.wifi ||
            connectivity == ConnectivityResult.ethernet,
      );

      if (_isFirstCheck) {
        // Connectivity is auxiliary (reconnect UX). Some platforms — observed on
        // the Android TV emulator image — can make checkConnectivity() throw a
        // plugin cast error; that must never abort player init, so on failure we
        // assume connected and carry on.
        try {
          final currentConnectivity = await Connectivity().checkConnectivity();
          hasConnection = currentConnectivity.any(
            (connectivity) =>
                connectivity == ConnectivityResult.mobile ||
                connectivity == ConnectivityResult.wifi ||
                connectivity == ConnectivityResult.ethernet,
          );
        } catch (e) {
          debugPrint('checkConnectivity failed, assuming online: ${scrubCredentials(e)}');
          hasConnection = true;
        }
        _isFirstCheck = false;
      }

      if (hasConnection) {
        if (_wasDisconnected && contentItem.url.isNotEmpty) {
          try {
            if (!mounted) return;
            ScaffoldMessenger.of(context).clearSnackBars();
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text("Online", style: TextStyle(color: Colors.white)),
                backgroundColor: Colors.green,
              ),
            );

            // Reabrir SOLO si la reproducción se rompió de verdad (parada o
            // atascada en buffering): un blip breve de red que no cortó el
            // stream no debe forzar un reopen (rebuffer/reinicio sin motivo).
            if ((hasError && _offline) || _waiting) {
              _retryPlayback(); // el error era la falta de red
            } else if (hasError) {
              // Un error que no era de red (401, 403…) no lo arregla que
              // vuelva: se queda parado, con su pantalla.
            } else if (!_player.state.playing || _player.state.buffering) {
              // Live vuelve al borde; VOD/series reanudan en su posición real.
              // Cine y series, en el acto: sin esperar al reintento que tocara
              // ni perderse si hay una apertura a medias.
              if (contentItem.contentType == ContentType.liveStream) {
                await _reopenCurrent();
              } else {
                await _reopenWhenFree();
              }
            }
          } catch (e) {
            debugPrint('Error reopening media after reconnect: ${scrubCredentials(e)}');
          }
        }
        _wasDisconnected = false;
      } else {
        _wasDisconnected = true;
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              "No Connection",
              style: TextStyle(color: Colors.white),
            ),
            backgroundColor: Colors.red,
          ),
        );
      }
    });

    _player.stream.tracks.listen((event) => _unlessDisposed(() async {
      if (!mounted) return;

      PlayerState.videos = event.video;
      PlayerState.audios = event.audio;
      PlayerState.subtitles = event.subtitle;

      EventBus().emit('player_tracks', event);
      unawaited(_returnToPlane());
      if (_planeMissing && _textureBlocks) {
        _planeMissing = false;
        return _failPlane('enganche');
      }

      await _player.setVideoTrack(
        VideoTrack(await UserPreferences.getVideoTrack(), null, null),
      );

      var selectedAudioLanguage = await UserPreferences.getAudioTrack();
      var possibleAudioTrack = event.audio.firstWhere(
        (x) => langMatchesPref(x.language, x.title, selectedAudioLanguage),
        orElse: AudioTrack.auto,
      );

      if (contentItem.contentType == ContentType.liveStream) {
        final chosen = event.audio
            .where((t) => t.id == _liveAudio?.$2)
            .firstOrNull;
        if (chosen != null) possibleAudioTrack = chosen;
      }
      await _player.setAudioTrack(possibleAudioTrack);

      // Subtítulos APAGADOS por defecto: solo se enciende una pista si el usuario
      // eligió una explícitamente (ver chooseSubtitle). Antes, sin
      // preferencia caía a SubtitleTrack.auto → subtítulos encendidos.
      if (!_externalSubtitle) {
        final keep = _keepSubtitle;
        final kept = keep != null && keep.content == contentItem.id
            ? event.subtitle.where((s) => s.id == keep.track.id).firstOrNull
            : null;
        if (kept != null) _keepSubtitle = null;
        // En el plano, una pista de imagen pasaría la película a software: solo
        // si la pide el usuario, nunca por el idioma guardado.
        final plane = _plane;
        final initial = await _cinema.initialSubtitle(event.subtitle,
            canShow: plane == null && !_refusesImageSubs
                ? null
                : (s) => !isImageSubtitleCodec(s.codec));
        if (kept == null &&
            initial == SubtitleTrack.no() &&
            _imageSubsNoticeFor != contentItem.id) {
          // La que habría tocado de poder mostrarse: hay que decir por qué no.
          final wanted = await _cinema.initialSubtitle(event.subtitle,
              evenUnreadable: true);
          if (!mounted) return;
          if (wanted != SubtitleTrack.no()) {
            _imageSubsNoticeFor = contentItem.id;
            _showNotice(!EngineFeatures.current.canShowSubtitle(wanted.codec)
                ? _unreadableSubs(context)
                : plane?.canShowImageSubtitles ?? false
                    ? context.loc.son_image_subs_skipped
                    : _imageSubsRefusal(context));
          }
        }
        await _player.setSubtitleTrack(kept ?? initial);
      }

      // La velocidad recordada es de cine y series. Un canal en directo va
      // SIEMPRE a 1,00× (ni tiene menú de velocidad).
      if (contentItem.contentType != ContentType.liveStream) {
        final rate = await UserPreferences.getPlaybackSpeed();
        if (rate > 0) await _player.setRate(rate);
      } else if (_player.state.rate != _liveRate) {
        await _player.setRate(_liveRate);
      }
    }));

    _player.stream.track.listen((event) => _unlessDisposed(() async {
      if (!mounted) return;

      PlayerState.selectedVideo = _player.state.track.video;
      PlayerState.selectedAudio = _player.state.track.audio;
      PlayerState.selectedSubtitle = _player.state.track.subtitle;

      final sub = _player.state.track.subtitle.codec;
      final unreadable = !EngineFeatures.current.canShowSubtitle(sub);
      if (unreadable || _refusesImageSubs && isImageSubtitleCodec(sub)) {
        unreadable
            ? _showNotice(_unreadableSubs(context))
            : _onImageSubtitlesRefused();
        await _player.setSubtitleTrack(SubtitleTrack.no());
        return;
      }

      // Track değişikliğini bildir
      EventBus().emit('player_track_changed', null);

      var volume = await UserPreferences.getVolume();
      await _player.setVolume(volume);
    }));

    _player.stream.volume.listen((event) async {
      await UserPreferences.setVolume(event);
      // Puente de casting: la TV receptora reenvía su volumen real al móvil
      // (eco para el slider del sheet de control). Mismo patrón que
      // 'cast_player_position' — solo emite en TV, donde tv_receiver_host
      // escucha; en móvil nadie consume el evento.
      if (ResponsiveHelper.isTelevisionDevice) {
        EventBus().emit('cast_player_volume', event);
      }
    });

    _player.stream.position.listen((position) {
      // Dismissal del pre-buffer / terminal "conexión demasiado lenta" por AVANCE
      // REAL de posición: si la posición progresa ~a tiempo de pared
      // (isRealPlaybackAdvance descarta seeks/resume), el vídeo reproduce DE
      // VERDAD → bajar el overlay, incluso si ya cayó en terminal (donde el timer
      // del pre-buffer se canceló y dejaba el aviso pegado sobre el vídeo — el bug
      // del receptor de cast). Un stream muerto (playing=true pero posición
      // congelada) NO dispara esto, así que conserva la terminal con Reintentar.
      if (_preBuffering || _preBufferTooSlow || _awaitingPicture) {
        final now = DateTime.now();
        if (_lastAdvancePos != null &&
            _lastAdvanceWall != null &&
            isRealPlaybackAdvance(
              playing: _player.state.playing,
              dPos: position - _lastAdvancePos!,
              dWall: now.difference(_lastAdvanceWall!),
            )) {
          // Piso anti-flicker (igual que `minShown` del tick): en TV no bajar el
          // overlay "Preparando…" antes de 1.5s para que no parpadee. En TERMINAL
          // no aplica (ya pasaron ≥8s y se quiere que se vaya en cuanto reproduce).
          if (_awaitingPicture) _pictureArrived();
          final minShown = !ResponsiveHelper.isTelevisionDevice ||
              _preBufferTooSlow ||
              _preBufferClock.elapsed >= const Duration(milliseconds: 1500);
          if (minShown) _finishPreBuffer(rolling: true);
        }
        _lastAdvancePos = position;
        _lastAdvanceWall = now;
      }

      // Asignaciones BARATAS por tick (sin objetos nuevos) → resume preciso.
      _pendingWatchDuration = position;
      _pendingTotalDuration = _player.state.duration;
      final step = position - _lossPos;
      _lossPos = position;
      if (step > Duration.zero && step < const Duration(seconds: 5)) {
        _seen += step;
        if (_seen >= const Duration(seconds: 30) &&
            !_errorHandler.hasPending &&
            contentItem.contentType != ContentType.liveStream) {
          // Ya va bien: el próximo corte empieza de cero.
          _newTries();
        }
        if (_response != null) _forgetResponse(); // ya hay imagen
        _vodResume = null; // vuelve a avanzar: manda la posición de verdad
        _doubtQuiet = false;
        _doubtBlind = 0;
        _setVodWaiting(false);
        if (_waiting) _resetLiveTries(); // ha vuelto
        if (_lossTries > 0) {
          _lossTries = 0;
          _bufferHudTick.value++;
        }
      }
      // Ancla de resume que sobrevive al vaciado de _pendingWatchDuration (ver
      // el campo): solo avanza con posiciones reales (>0), nunca se anula.
      if (position > Duration.zero) {
        _exactSeeksAgain(position);
        _lastGoodPosition = position;
        _openFailed = false;
        _openingStart = null;
        final total = _player.state.duration;
        if (total > Duration.zero) _goodTotal = total;
      }

      // Prompt "Siguiente episodio" (móvil): edge-triggered (solo setState al
      // cruzar el umbral de los últimos ~30s), barato por tick.
      _maybeUpdateNextEpisodePrompt(position, _player.state.duration);

      // Puente de casting: solo la TV receptora reenvía su posición al móvil
      // para alimentar "continuar viendo".
      if (ResponsiveHelper.isTelevisionDevice) {
        EventBus().emit('cast_player_position', {
          'pos': position.inMilliseconds,
          'dur': _player.state.duration.inMilliseconds,
        });
      }

      // PERF: lo que ASIGNA —un `Media` nuevo + recrear el `Timer` del debounce—
      // se throttlea a ~1 Hz. El stream de posición emite a varios Hz durante
      // TODA la reproducción; hacerlo por tick era churn de GC sostenido (pausas
      // que se sienten como microtironeos). Sin pérdida de precisión de resume:
      // `_pendingWatchDuration`/`_lastGoodPosition` se actualizan igual cada tick,
      // y `_reopenCurrent` reanuda vía `_lastGoodPosition`, NO vía
      // `medias[i].start` (que aquí solo se mantiene "fresco" por si acaso).
      final now = DateTime.now();
      if (_lastResumeSync == null ||
          now.difference(_lastResumeSync!) >= const Duration(seconds: 1)) {
        _lastResumeSync = now;
        // Keep the resume position fresh, but never index past the current
        // playlist length (guards against RangeError during open/reset).
        final medias = _player.state.playlist.medias;
        // En directo no: mpv usa esta misma lista al cargar, y el canal recién
        // pedido se abriría con un salto que no admite («Cannot seek»).
        if (contentItem.contentType != ContentType.liveStream &&
            currentItemIndex >= 0 &&
            currentItemIndex < medias.length) {
          medias[currentItemIndex] = Media(contentItem.url, start: position);
        }
        // Debounce: guarda el historial ~5s tras la última actualización.
        _watchHistoryTimer?.cancel();
        _watchHistoryTimer =
            Timer(const Duration(seconds: 5), () => _saveWatchHistory());
      }
    });

    // Keep the screen on while actually playing; release it on pause/stop so
    // we don't hold the wakelock in the background.
    _playingSubscription = _player.stream.playing.listen((playing) {
      if (!playing) unawaited(_stopRecordingForPause());
      // Al pausar, el avance se guarda ya y se avisa: otro aparato puede
      // querer retomarlo enseguida («Continuar en otro aparato»).
      if (!playing && !_playerDisposed) {
        unawaited(_flushWatchHistoryOnLifecycle()
            .whenComplete(() => EventBus().emit('playback_paused', null)));
      }
      // Arranque quien arranque (reconexión, siguiente episodio, una orden de
      // fuera): con la app cerrada con PIN no suena nada.
      if (playing && AppLock.locked.value) unawaited(_player.pause());
      // Ni con el error del plano a la vista: no hay por dónde sacar la imagen.
      if (playing && _planeFailed) {
        unawaited(_unlessDisposed(_player.pause));
        return;
      }
      // FIX-2: la TV receptora reenvía su estado play/pausa REAL al móvil (junto
      // al 'cast_player_position'), para que el emisor no lo tenga que INFERIR por
      // el avance de la posición (que en pausa se congela y no distingue bien).
      // Solo en TV: en el móvil nadie consume el evento.
      if (ResponsiveHelper.isTelevisionDevice) {
        EventBus().emit('cast_player_playing', playing);
      }
      if (playing) {
        if (!_player.state.completed) _end = null;
        WakelockPlus.enable();
        // Reanudó (p. ej. tras una pausa): reiniciar la línea base del watchdog en
        // vivo para no contar el tiempo pausado como "sin avanzar".
        _resetLiveWatchdogBaseline();
        // Arrancó de verdad: matar el watchdog de "buffering sin arrancar" y
        // quitar el overlay de Reintentar si estaba puesto.
        _hasStartedPlaying = true;
        _vodStuckTimer?.cancel();
        if (_stuckBuffering && mounted) {
          setState(() => _stuckBuffering = false);
        }
        // Resuming hides the rich pause panel.
        if (_showPausePanel && mounted) {
          // If the D-pad ring was on the "Siguiente episodio" button, its node
          // is about to unmount — hand focus back to the player node first so
          // key handling never lands on a stale/scope node.
          if (_nextEpisodeFocusNode.hasFocus) {
            _remoteFocusNode.requestFocus();
          }
          setState(() => _showPausePanel = false);
        }
        // A heal that reached "playing" is confirmed good: persist the winning
        // extension so future plays of this title skip the retry entirely.
        final healed = _pendingHealExtension;
        if (healed != null && isXtreamCode) {
          _pendingHealExtension = null;
          final pid = AppState.currentPlaylist?.id;
          if (pid != null) {
            unawaited(_database.updateVodStreamContainerExtension(
                contentItem.id.toString(), pid, healed));
          }
        }
      } else {
        WakelockPlus.disable();
        // Paused on the TV (cast receiver): reveal the rich info panel (title +
        // synopsis + cast). Gated to the TV, and only once the stream is really
        // up (not during load/pre-buffer/error) so it never covers the loading
        // flow. Degrades to just the title when TMDb is unconfigured/no match.
        if (ResponsiveHelper.isTelevisionDevice &&
            _tvControls == null && // la capa de TV pinta su propia pausa
            mounted &&
            !isLoading &&
            !_preBuffering &&
            !hasError &&
            // No durante un seek: el 'playing=false' es el re-buffer transitorio
            // del salto (o la acumulación en curso), no una pausa del usuario.
            !_seekInProgress &&
            _pendingSeekTarget == null &&
            // No al FINAL del archivo: al completar un episodio, 'playing' pasa a
            // false justo antes del swap al siguiente → el panel parpadearía.
            !_player.state.completed &&
            // Ni parado por un corte: no es una pausa, y ya se dice qué pasa.
            !_held &&
            !_errorHandler.hasPending &&
            _lossTries == 0 &&
            _vodResume == null &&
            !_showPausePanel) {
          setState(() => _showPausePanel = true);
        }
      }
    });

    // Live-stream stall watchdog: a frozen live source (server stops sending,
    // infinite buffering) emits no error and never completes, so nothing else
    // recovers it. If we stay buffering for 15s on a live stream, reopen it.
    _bufferingSubscription = _player.stream.buffering.listen((buffering) {
      _stallTimer?.cancel();
      _vodStuckTimer?.cancel();
      if (_playerDisposed) return;
      // Mid-play re-buffer indicator (Fix #5): show it only once the stream has
      // actually started (not during the initial load / pre-buffer / error, and
      // never for the never-started stuck case, which _vodStuckTimer owns). Also
      // NOT during a seek's transient re-buffer (that's the jump recomposing, not
      // a network stall) — same guards the pause panel uses.
      final midPlay = buffering &&
          _hasStartedPlaying &&
          !isLoading &&
          !_preBuffering &&
          !hasError &&
          !_seekInProgress &&
          _pendingSeekTarget == null;
      if (midPlay != _midPlayBuffering) {
        if (mounted) setState(() => _midPlayBuffering = midPlay);
        if (midPlay) {
          _startMidPlayBufferPoll();
        } else if (!_awaitingPicture) {
          _stopMidPlayBufferPoll();
        }
      }
      if (!buffering) {
        _pictureArrived(); // mpv ya no espera datos: reproduce
        // Salió de un buffering legítimo: reiniciar la línea base del watchdog en
        // vivo (la posición pudo quedar quieta durante el re-buffer sin ser un
        // cuelgue de red).
        _resetLiveWatchdogBaseline();
        return;
      }
      final isLiveContent = contentItem.contentType == ContentType.liveStream;
      if (isLiveContent && contentItem.url.isNotEmpty) {
        _stallTimer = Timer(const Duration(seconds: 15), () {
          if (!mounted || _playerDisposed) return;
          // Parado rellenando el colchón (`cache-pause`): de eso se ocupa,
          // como siempre, el vigilante de los 20 s sin avanzar.
          if (_liveBuffer?.controller.refilling ?? false) return;
          if (_player.state.buffering) _recoverLive(waited: 15);
        });
      } else if (!isLiveContent) {
        // VOD/serie que se queda buffering SIN haber arrancado nunca: tras ~12s
        // exponer el botón Reintentar (no hay error que dispare la pantalla de
        // error, y la init ya puso isLoading=false). No aplica una vez que sí
        // reprodujo (_hasStartedPlaying) — eso es un stall a mitad, no un cuelgue.
        _vodStuckTimer = Timer(const Duration(seconds: 12), () {
          if (!mounted || _playerDisposed) return;
          // Cacheado POR DELANTE de la posición (≈ demuxer-cache-duration). OJO:
          // _player.state.buffer es demuxer-cache-TIME (timestamp absoluto), así
          // que en contenido reanudado (p. ej. min 20) salta a ~1200s aunque esté
          // colgado; hay que restar la posición para obtener la magnitud relativa.
          final bufferedAhead = _player.state.buffer - _player.state.position;
          if (_player.state.buffering &&
              !_player.state.playing &&
              !_hasStartedPlaying &&
              !_errorHandler.hasPending &&
              _lossTries == 0 &&
              // ~nada por delante = apertura colgada, NO "lento pero descargando"
              // (un stream lento acumula buffer y no debe disparar el overlay).
              bufferedAhead < const Duration(seconds: 1) &&
              !hasError &&
              !isLoading) {
            _tvControls?.reset(); // la tarjeta tapa lo que hubiera abierto
            setState(() => _stuckBuffering = true);
          }
        });
      }
    });

    _watchFreeze();

    _player.stream.error.listen((error) async {
      // El aviso puede llegar después del salto, ya retenido: esa reapertura
      // no abrió, y no cuenta como un final sin posición.
      if (error.contains('Failed to open')) _doubtBlind = 0;
      if (_held) return; // de los que venían detrás del título retenido
      if (error.contains('Failed to open') || error.contains('recognize')) {
        _openFailed = true;
        _doubtBlind = 0;
        _doubtQuiet = false; // no era el final: no abre
      }
      debugPrint('PLAYER ERROR -> ${scrubCredentials(error)}');
      // Solo el detalle: detrás viene «Failed to open», que es el que se
      // reintenta. Por sí solo sacaba la pantalla de error a la primera.
      if (error.startsWith('tcp:') &&
          (_wasPlaying ||
              contentItem.contentType != ContentType.liveStream)) {
        return;
      }
      if (_cinema.audio.absorbs(error)) return; // quita el filtro y sigue
      if (_decoder?.absorbs(error) ?? false) return; // ya cambia de modo
      if (_plane?.absorbs(error) ?? false) return; // va a pasar a textura
      // Try to self-heal a stale container extension before surfacing anything.
      if (await _tryHealExtension(error)) return;
      if (PlayerErrorHandler.isDecodeGlitch(error)) {
        _watchGlitch(error);
        return;
      }
      _handlePlaybackError(error);
    });

    _player.stream.playlist.listen((playlist) {
      if (!mounted) return;

      if (contentItem.contentType == ContentType.liveStream) {
        return;
      }

      // Vacía la deja `stop` al acabar: no es un salto.
      if (_held || playlist.medias.isEmpty) return;
      // El aviso de mpv puede llegar antes o después que el salto: si el que se
      // deja no llegó a avanzar, tampoco había terminado.
      // Reabierto para comprobar un final, abre sin error y vuelve a acabar sin
      // dar ni una posición, dos veces: era el final. Sin esto, un motor que
      // no avisa de la posición antes de acabar se quedaría reabriendo ahí.
      final blindEnd = playlist.index != _currentItemIndex &&
          !_jumpRequested &&
          !_openFailed &&
          _lastGoodPosition == null &&
          _doubtAt != null &&
          ++_doubtBlind >= 2;
      if (playlist.index != _currentItemIndex &&
          !blindEnd &&
          !_jumpRequested &&
          // Sin mirar al decodificador: ya está con el archivo siguiente. Ni
          // a cuántas veces va: lejos del final nunca es haber terminado.
          (_openFailed ||
              _lastGoodPosition == null ||
              _endedEarly ||
              // Ni cerca del final sin comprobarlo: se reabre en ese punto, y
              // si vuelve a acabar ahí, entonces sí pasa.
              _doubtEnd())) {
        _holdRefused(playlist);
        return;
      }
      if (playlist.index != _currentItemIndex) {
        _jumpRequested = false;
        _openingStart = playlist.medias[playlist.index].start;
        _forgetRetry();
        // El que entra puede ser de los que no dejan rastro.
        if (_quietListening) {
          final next = _queue?[playlist.index] ?? widget.contentItem;
          unawaited(_isPrivate(next).then((private) {
            if (!_playerDisposed && private) QuickOpen.setPrivate(true);
          }));
        }
      }
      _openFailed = false;

      // Cambió el episodio (salto manual O auto-avance nativo de EOF): invalidar
      // cualquier seek acumulado, cuya posición era del episodio anterior.
      _cancelPendingSeek();
      _externalSubtitle = false; // el subtítulo propio era del título anterior
      // Rearmar el watchdog de "buffering sin arrancar" para el episodio nuevo:
      // sin esto, tras reproducir el episodio 1 quedaría desactivado y un
      // episodio 2 colgado no repondría el Reintentar.
      _hasStartedPlaying = false;
      // CRÍTICO (corrupción de datos): las anclas de resume son del episodio
      // SALIENTE. Sin resetearlas, una caída de red justo tras el auto-avance
      // haría que _reopenCurrent reanudara el episodio NUEVO en la posición del
      // ANTERIOR (p. ej. min 40 del ep1 → seek a 40min en ep2) y guardara esa
      // posición como historial del ep2. El nuevo episodio arranca en 0.
      _saveOutgoingEpisode(_queue?[playlist.index] ?? widget.contentItem);
      _lastGoodPosition = null;
      _goodTotal = Duration.zero; // la del saliente no mide al que entra
      _pendingWatchDuration = null;
      _lastResumeSync = null; // throttle "frío" para el nuevo episodio
      // Cambió el contenido: reiniciar la línea base del watchdog en vivo (no
      // arrastrar la posición del ítem saliente).
      _resetLiveWatchdogBaseline();
      // El prompt "Siguiente episodio" pertenecía al episodio SALIENTE: reinícialo
      // para el nuevo (vuelve a poder ofrecerse en sus últimos ~30s).
      _showNextEpisodePrompt = false;
      _nextEpisodePromptDismissed = false;

      _currentItemIndex = playlist.index;
      currentItemIndex = _currentItemIndex;
      contentItem = _queue?[playlist.index] ?? widget.contentItem;
      // Fresh item → fresh extension-heal budget (no-op on a heal reopen, which
      // keeps the same id).
      _resetHealStateIfContentChanged();
      if (_planeRetried != contentItem.id) _planeRetried = null;
      if (_failedAhead.remove(contentItem.url)) {
        _handlePlaybackError('Failed to open ${contentItem.url}');
      }

      // --- INSERTION 2: QUEUE CHANGE SETTER ---
      PlayerState.currentContent = contentItem;
      PlayerState.currentIndex = _currentItemIndex;
      // ----------------------------------------

      PlayerState.title = contentItem.name;
      EventBus().emit('player_content_item', contentItem);
      EventBus().emit('player_content_item_index', playlist.index);

      // Reconstruir la UI del player al cambiar de episodio: refleja el prompt
      // "Siguiente episodio" ya reseteado arriba (si no, quedaría CONGELADO y
      // accionable sobre el episodio equivocado tras un auto-avance/EOF — la ruta
      // manual ya hace setState, esta faltaba) y actualiza la lista de canales si
      // está abierta. Un cambio de episodio es infrecuente → sin coste de rebuild.
      if (mounted) {
        setState(() {});
      }
    });

    _player.stream.completed.listen((completed) async {
      if (contentItem.contentType == ContentType.liveStream) {
        // Parado a propósito, o el aviso de que vuelve a haber algo.
        if (!completed || _playerDisposed || _tvInBackground || _planeFailed) {
          return;
        }
        _recoverLive();
        return;
      }
      // Fin de un VOD/serie EN LA TV (receptor de casting): avisar para que el
      // móvil auto-avance al siguiente episodio de la cola. Solo la TV reenvía
      // (el móvil no consume este evento). El host de casting lo traduce a
      // MsgType.completed; si no hay siguiente, la TV se queda en el fin.
      // Un corte no es el fin: el móvil pasaría al siguiente.
      if (completed && !_endedEarly && !_endDoubtful && !_doubtHolding) {
        _announceEnd();
      }
      final total = _player.state.duration;
      if (!completed) {
        _end = null; // vuelve a haber algo que ver
      } else if (total > Duration.zero) {
        // Un corte de red también se anuncia como «terminado». Reabierto sin
        // llegar a avanzar, vale el punto en el que se cortó.
        final atEnd = (_lastGoodPosition ?? _vodResume ?? Duration.zero) >=
            total * 0.95;
        final last = _currentItemIndex + 1 >= (_queue?.length ?? 0);
        if (!atEnd) {
          _finish(PlayerEnd.networkError);
          // Con otro detrás, mpv ya pasa solo.
          if (last) _watchCutShort();
        } else if (last && _doubtEnd()) {
          // Cerca del final, no en él: se reabre ahí antes de darlo por visto.
          _finish(PlayerEnd.networkError);
          _watchCutShort();
        } else if (last) {
          _finish(PlayerEnd.completed);
        }
      }
    });

    // Siguiente y anterior de la notificación, los auriculares o el coche.
    _jumpRequestedSub = EventBus()
        .on<void>('player_jump_requested')
        .listen((_) => _jumpRequested = true);

    contentItemIndexChangedSubscription = EventBus()
        .on<int>('player_content_item_index_changed')
        .listen((int index) async {
          // Casting activo: el zap lo gobierna el CastSenderController (manda el
          // comando a la TV). NO revivir el reproductor local aquí — abriría un
          // stream con audio en el móvil mientras la TV reproduce (doble-play).
          if (_castCommitted || _castingController() != null) return;
          if (contentItem.contentType == ContentType.liveStream) {
            // Queue'yu PlayerState'ten al (kategori değiştiğinde güncellenmiş olabilir)
            final updatedQueue = PlayerState.queue ?? _queue;
            if (updatedQueue == null || index >= updatedQueue.length) return;

            final item = updatedQueue[index];
            final category = PlayerCategoryGate.categoryOf(item);
            if (PlayerCategoryGate.access(category) != CategoryAccess.open) {
              if (_askingCategory) return;
              _askingCategory = true;
              final bool allowed;
              try {
                allowed = await PlayerCategoryGate.request(context, category);
              } finally {
                _askingCategory = false;
              }
              if (!mounted) return;
              if (!allowed) {
                _tvControls?.channelRefused();
                return;
              }
            } else {
              PlayerCategoryGate.enter(category);
            }
            // Candado de ESE canal, aunque su categoría esté abierta.
            if (await LiveRules.asksPinFor(
                AppState.currentPlaylist?.id, item)) {
              if (!mounted || _askingCategory) return;
              _askingCategory = true;
              final bool allowed;
              try {
                allowed = await showParentalPinDialog(context);
              } finally {
                _askingCategory = false;
              }
              if (!mounted) return;
              if (!allowed) {
                _tvControls?.channelRefused();
                return;
              }
            }
            // Grabando este canal (u otro): el nuevo sería otra conexión.
            if (!await _mayOpenWhileRecording(item, zapping: true)) {
              if (mounted) _tvControls?.channelRefused();
              return;
            }
            if (!mounted) return;
            // Capture the channel we're leaving (by ID, before reassignment) for
            // "last channel" recall — robust to the queue changing underneath.
            _previousChannelKey = recallIdAfterSwitch(_previousChannelKey,
                PlayerLinks.recallKey(contentItem), PlayerLinks.recallKey(item));
            contentItem = item;
            // Lo que contestara el proveedor era del canal que se deja: su
            // aviso se va con él, y el nuevo empieza sin nada apuntado.
            _forgetResponse();
            _externalSubtitle = false;
            _queue = updatedQueue; // Queue'yu güncelle

            // --- INSERTION 3: EXTERNAL CHANGE SETTER ---
            PlayerState.currentContent = contentItem;
            PlayerState.currentIndex = index;
            PlayerState.title = item.name;
            _currentItemIndex = index;
            // -------------------------------------------

            // La grabación que siga (por el relevo, de otro canal) ya no es
            // de lo que se ve; y si se vuelve a su canal, vuelve a serlo.
            _syncRecording();

            // Salir de un canal caído quita su pantalla de error.
            if (hasError && mounted) {
              setState(() => hasError = false);
              _focusTvRemote();
            }
            _planeRetried = null; // elegido de nuevo: otra oportunidad
            _fieldsMoved = null;
            _fieldsInPlace = null;
            _fieldsTurn++;
            LiveOpenTrace.instance.begin('zapeo');
            if (_cadenceSlow != null) {
              _cadenceSlow = null;
              if (_player.state.rate != 1) await _player.setRate(1);
            }
            _retimeDropped = null;
            await _clearRetime('otro_canal', true);
            await _silenceLive(false);
            if (_planeFailed) {
              await _reopenCurrent();
            } else if (await _fieldsNeedRemount(item)) {
              if (_playerDisposed || !identical(contentItem, item)) return;
              if (_plane?.forInterlaced ?? false) {
                LiveEvents.instance.note(
                    'entrelazado', {'modo': 'directo', 'motivo': 'otro_canal'});
              }
              // Con una apertura aún en marcha la reapertura se descartaría y
              // quedaría el canal anterior.
              await _openingDone();
              if (_playerDisposed || !identical(contentItem, item)) return;
              await _remountOutput(Duration.zero);
            } else {
              await _primeLiveAudio();
              if (_playerDisposed || !identical(contentItem, item)) return;
              LiveOpenTrace.instance.mark('abrir');
              await _player.open(
                  Playlist([Media(LiveRelay.urlFor(item.url, owner: _relayOwner))]),
                  play: true);
            }
            // Cambio de canal en vivo: reiniciar la línea base del watchdog para no
            // arrastrar la posición del canal anterior.
            _resetLiveWatchdogBaseline();
            EventBus().emit('player_content_item', item);
            EventBus().emit('player_content_item_index', index);
            _errorHandler.reset();
            _resetLiveTries();

            // Kanal listesi açıksa güncelle
            if (_showChannelList && mounted) {
              setState(() {});
            }
          } else {
            // Cambiar de título (serie/VOD) invalida cualquier seek acumulado:
            // su posición pertenece al episodio anterior. Centralizado aquí para
            // cubrir TODOS los emisores del evento (botón siguiente, selector de
            // episodios, salto por número), no solo uno.
            _cancelPendingSeek();
            if (!_held) {
              _jumpRequested = index != _currentItemIndex;
              if (_jumpRequested) _forgetRetry();
              _player.jump(index);
              return;
            }
            // Con el motor parado no hay lista en la que saltar.
            final item = _queue?.elementAtOrNull(index);
            if (item == null) return;
            _errorHandler.reset();
            // Reelegir el que falló es otro intento: sigue por donde iba.
            final again = _planeFailed && item.id == contentItem.id;
            _currentItemIndex = index;
            contentItem = item;
            if (!again) {
              _forgetRetry(); // el corte era del otro título
              _lastGoodPosition = null;
              _goodTotal = Duration.zero;
              _pendingWatchDuration = null;
              _heldStart = Duration.zero;
            }
            if (hasError && mounted) setState(() => hasError = false);
            await _reopenCurrent();
          }
        });

    // Kanal listesi göster/gizle event'i (stored so it can be cancelled).
    _toggleChannelListSub =
        EventBus().on<bool>('toggle_channel_list').listen((bool show) {
      final tv = _tvControls;
      if (tv != null) {
        // En TV la lista es un selector de la capa de controles.
        if (show) {
          tv.openPanel(contentItem.contentType == ContentType.liveStream
              ? TvPanelKind.channels
              : TvPanelKind.episodes);
        }
        return;
      }
      if (mounted) {
        setState(() {
          _showChannelList = show;
          PlayerState.showChannelList = show;
        });
        if (show) _loadFavoriteChannels(); // refresh favourites-first ordering
      }
    });

    // Video bilgisi göster/gizle event'i
    _toggleVideoInfoSub =
        EventBus().on<bool>('toggle_video_info').listen((bool show) {
      if (mounted) {
        setState(() {
          PlayerState.showVideoInfo = show;
        });
      }
    });

    // Video ayarları göster/gizle event'i
    _toggleVideoSettingsSub =
        EventBus().on<bool>('toggle_video_settings').listen((bool show) {
      if (mounted) {
        setState(() {
          PlayerState.showVideoSettings = show;
        });
      }
    });

    _loadTicker?.cancel();
    _loadClock.stop();
    if (mounted) {
      setState(() {
        isLoading = false;
      });
    }
    unawaited(_maybeShowOkHint());
  }

  /// Cadenas de ajustes sobre el player que pueden quedar a medias si se sale
  /// justo entonces: media_kit lanza un AssertionError que no le importa a nadie.
  Future<void> _unlessDisposed(Future<void> Function() body) async {
    try {
      await body();
    } catch (_) {
      if (!_playerDisposed) rethrow;
    }
  }

  /// On TV, briefly teach the long-press-OK gesture (the route to audio /
  /// subtitles) the first few times the player is opened, then stop nagging.
  Future<void> _maybeShowOkHint() async {
    if (!mounted || !ResponsiveHelper.isDesktopOrTV(context)) return;
    if (_preBuffering) return; // taparía la pista: sale al empezar el vídeo
    final shown = await UserPreferences.getOkHintShownCount();
    if (shown >= 4) return;
    await UserPreferences.setOkHintShownCount(shown + 1);
    if (!mounted) return;
    setState(() => _showOkHint = true);
    _okHintTimer?.cancel();
    _okHintTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _showOkHint = false);
    });
  }

  /// Minimum position worth persisting as a resume point. Guards the two
  /// lifecycle-triggered saves below against stamping "Continuar viendo" with
  /// a near-zero position if the user backgrounds within the first couple of
  /// seconds of opening something — before this fix an abrupt background/kill
  /// saved nothing at all, so there was no such edge case to worry about.
  static const _minMeaningfulPosition = Duration(seconds: 5);

  /// Flush the resume position for [contentItem] RIGHT NOW, instead of
  /// waiting for whatever would normally trigger a save. Two paths currently
  /// do that, and an abrupt background/kill reaches neither:
  ///  - the position-stream debounce (_watchHistoryTimer), which only fires
  ///    once position ticks go quiet (e.g. on a manual pause) — during
  ///    uninterrupted playback each new tick re-arms it, so it never fires;
  ///  - State.dispose()'s final flush, which never runs on a task kill (the
  ///    engine tears down via AppLifecycleState.detached instead, which used
  ///    to call _disposePlayer() directly and skip the save entirely).
  /// ignoreMounted mirrors dispose()'s own flush: by the time `detached`
  /// fires the State may already be considered unmounted-adjacent, but the
  /// position we hold is still the right one to persist.
  Future<void> _flushWatchHistoryOnLifecycle() async {
    // Live TV has no meaningful resume position (see resumableFrom in
    // watch_history.dart, which already excludes it on read); don't let a
    // lifecycle event write one either.
    if (contentItem.contentType == ContentType.liveStream) return;
    final pending = _pendingWatchDuration;
    if (pending == null || pending < _minMeaningfulPosition) return;
    _watchHistoryTimer?.cancel();
    try {
      await _saveWatchHistory(ignoreMounted: true);
    } catch (_) {
      // Best-effort, same as the other lifecycle-adjacent saves.
    }
  }

  /// INICIO o apagado en TV: nada suena detrás. El directo se para, porque
  /// en pausa seguiría ocupando la conexión de la cuenta; si se graba, solo
  /// se pausa. También el que pausó el sistema: al apagar la TV lo pausa
  /// antes (pierde el audio) y, sin pantalla, se quedaba descargando hasta
  /// llenar el colchón y con la conexión abierta. El que pausó quien lo ve
  /// conserva su pausa [_userPauseGrace] detrás del lanzador; con la pantalla
  /// apagada, ni eso.
  Future<void> _suspendTv({required bool opening}) async {
    _behindTimer?.cancel();
    final live = contentItem.contentType == ContentType.liveStream;
    // Una grabación que sobrevive a la pausa mantiene el canal abierto; la
    // que no, se cierra aquí (guardada, con su motivo) y el canal se para
    // como siempre: en pausa seguiría ocupando una conexión del proveedor.
    final keeps = _recording && DvrService.instance.survivesPause;
    final playing = _player.state.playing;
    // Con la pantalla de error ya no hay nada abierto, y al volver sigue.
    final held = opening || playing || !hasError;
    final stops = live && !_planeFailed && !keeps && held;
    if (stops && !opening && !playing && !_audioHandler.systemPaused) {
      final off = await PipService.instance.isScreenOff();
      // Mientras se preguntaba pudo volver o cerrarse: ya no hay nada que parar.
      if (!_tvInBackground || _playerDisposed || !mounted) return;
      if (!off) {
        LiveEvents.instance.note(
            'detras', {'accion': 'espera', 's': _userPauseGrace.inSeconds});
        _behindTimer = Timer(_userPauseGrace, _releaseBehind);
        return _player.pause();
      }
    }
    if (live) {
      LiveEvents.instance.note('detras', {
        'accion': stops ? 'para' : 'pausa',
        'sonaba': playing,
        if (!playing && _audioHandler.systemPaused) 'pausa': 'sistema',
        if (keeps) 'graba': true,
      });
    }
    if (stops) {
      _tvResumeOnReturn = true;
      if (_recording) {
        await _player.pause();
        await _stopRecordingForPause(confirm: false);
      }
      await _player.stop();
    } else {
      await _player.pause();
    }
  }

  /// Lo que se respeta, con la app detrás del lanzador, la pausa de quien ve
  /// un canal; después se suelta la conexión de la cuenta.
  static Duration get _userPauseGrace =>
      PlayerWidget.debugUserPauseGrace ?? const Duration(seconds: 90);
  Timer? _behindTimer;

  /// Se acabó el plazo y sigue detrás y en pausa: se suelta. Al volver, el
  /// canal se reabre en su borde.
  Future<void> _releaseBehind() async {
    if (!_tvInBackground ||
        _playerDisposed ||
        _planeFailed ||
        hasError ||
        _player.state.playing ||
        contentItem.contentType != ContentType.liveStream ||
        (_recording && DvrService.instance.survivesPause)) {
      return;
    }
    LiveEvents.instance.note('detras', const {'accion': 'para', 'motivo': 'plazo'});
    _tvResumeOnReturn = true;
    await _player.stop();
  }

  /// La superficie se fue y no vuelve sin que la app haya avisado de que pasa
  /// detrás (hay televisores que al apagar no lo hacen a tiempo): se trata
  /// igual. Cuando vuelve la superficie, si tampoco avisan, se sigue; también
  /// si el plano se cierra (otra salida, otro título): sin él ya no habría
  /// quien avisara de la vuelta y el canal no se reabriría nunca.
  bool _behindBySurface = false;

  void _onSurfaceLost() {
    if (_plane?.surfaceLost.value ?? false) {
      if (_tvInBackground ||
          _playerDisposed ||
          _isCastReceiver ||
          !ResponsiveHelper.isTelevisionDevice) {
        return;
      }
      _behindBySurface = true;
      LiveEvents.instance.note('detras', const {'aviso': 'superficie'});
      unawaited(didChangeAppLifecycleState(AppLifecycleState.paused));
    } else if (_behindBySurface) {
      _behindBySurface = false;
      if (_tvInBackground &&
          !_appHidden) {
        unawaited(didChangeAppLifecycleState(AppLifecycleState.resumed));
      }
    }
  }

  @override
  Future<void> didChangeAppLifecycleState(AppLifecycleState state) async {
    if (state != AppLifecycleState.resumed && _phoneAway) {
      // Ni el reintento en espera ni la pregunta al servidor.
      if (_errorHandler.cancelPending()) _reopenOnResume = true;
      if (_reopenOnResume) _stopAsking();
    }
    switch (state) {
      case AppLifecycleState.resumed:
        // La actividad murió (ATRÁS hasta salir) y el motor siguió vivo porque
        // se grababa: esta pantalla se quedó con el reproductor ya liberado.
        // Se vuelve a la de antes (con la marca «REC» de la app), sin abrir
        // nada: volver al canal lo decide el usuario.
        if (_playerDisposed && _detached) {
          _detached = false;
          if (mounted) {
            final nav = Navigator.of(context);
            if (nav.canPop()) nav.pop();
          }
          break;
        }
        if (_reopenOnResume && !_playerDisposed) {
          _reopenOnResume = false;
          if (!hasError) unawaited(_reopenWhenFree());
        }
        if (!_tvInBackground) break;
        _tvInBackground = false;
        _behindBySurface = false;
        _behindTimer?.cancel();
        _tvControls?.inBackground = false;
        if (_playerDisposed) break;
        // Con «Abrir Rensi» protegido se sigue después del PIN. Mientras tanto
        // pudo volver a irse, cerrarse el reproductor o volver la red: por eso se
        // espera también con el vídeo en pausa.
        _tvAwaitingPin++;
        final opened = await AppLock.opened();
        _tvAwaitingPin--;
        if (!opened ||
            _tvInBackground ||
            !_tvResumeOnReturn ||
            _playerDisposed) {
          break;
        }
        _tvResumeOnReturn = false;
        final reopen = _tvReopenOnReturn;
        _tvReopenOnReturn = false;
        // El directo vuelve a su borde. Un título sin audio puede darse por
        // terminado al perder la imagen: se reabre donde estaba.
        reopen ||
                contentItem.contentType == ContentType.liveStream ||
                _player.state.completed
            ? await _reopenCurrent()
            : await _player.play();
        break;
      case AppLifecycleState.inactive:
      case AppLifecycleState.paused:
        final pauses = state == AppLifecycleState.paused &&
            ResponsiveHelper.isTelevisionDevice &&
            !_isCastReceiver &&
            !PipService.instance.isInPip.value;
        if (pauses) {
          _tvInBackground = true;
          _tvControls?.inBackground = true;
          _failedChannelTimer?.cancel();
          if (_player.state.playing && !_planeFailed) _tvResumeOnReturn = true;
          final waiting = _liveTimer?.isActive ?? false;
          _liveTimer?.cancel();
          if (_errorHandler.cancelPending() || waiting) {
            _tvResumeOnReturn = _tvReopenOnReturn = true;
          }
        }
        final opening = isLoading || _preBuffering || _player.state.buffering;
        // Home button / task switcher / about to be backgrounded-then-killed:
        // persist the current resume point immediately. Root cause this
        // fixes — neither of the two normal save paths (see
        // _flushWatchHistoryOnLifecycle's doc) ever ran for an abrupt
        // background, so "Continuar viendo" silently kept whatever was saved
        // at the LAST pause/quiescence, or nothing at all for a movie played
        // start-to-interrupt without ever pausing.
        final saved = _flushWatchHistoryOnLifecycle();
        if (pauses && !_playerDisposed) {
          await _suspendTv(opening: opening);
        }
        await saved;
        break;
      case AppLifecycleState.detached:
        // Flush BEFORE tearing the player down. Previously this branch only
        // disposed the player and stopped the audio handler — never saved —
        // so a task kill that reached `detached` still lost the position.
        await _flushWatchHistoryOnLifecycle();
        // _flushWatchHistoryOnLifecycle already cancels _watchHistoryTimer;
        // the periodic safety-net timer isn't tied to dispose() on this path
        // (detached doesn't guarantee State.dispose() runs), so cancel it
        // explicitly — otherwise it can keep firing every 20s against an
        // already-disposed player/content if the engine survives detach.
        _periodicHistoryTimer?.cancel();
        _liveWatchdogTimer?.cancel();
        _behindTimer?.cancel();
        _detached = true;
        // (Una grabación que lleva el relevo no se cierra aquí: sigue.)
        await _disposePlayer();
        _audioHandler.setPlayer(null);
        await _audioHandler.stop();
        break;
      default:
        break;
    }
  }


  /// Empieza o para la grabación del canal que se ve. Con retroceso encendido
  /// la grabación incluye lo ya guardado.
  Future<void> _toggleRecording() async {
    if (_dvrBusy) return; // ignore a re-tap while a start/stop is in flight
    _dvrBusy = true;
    final loc = context.loc;
    try {
      if (_recording) {
        // Ya la está parando otro (sin sitio, duración máxima): su aviso
        // basta; aquí no se dice «falló».
        if (!DvrService.instance.isRecording) {
          if (mounted) setState(() => _recording = false);
          return;
        }
        final path = await DvrService.instance.stop(_player);
        if (!mounted) return;
        setState(() => _recording = false);
        _tellRecording(path != null ? loc.ret_rec_saved : loc.dvr_failed,
            isError: path == null);
      } else if (DvrService.instance.isRecording) {
        // Se graba otro canal (solo una a la vez): se ofrece pararla.
        await askStopRecording(context);
      } else {
        final shift = _shift;
        final from = shift != null && shift.active ? shift.oldestPts : null;
        // En pausa el reproductor no lee y el relevo no copia: no se empieza
        // una grabación que nacería parada.
        if (_recordNeedsPlaying && !_player.state.playing) {
          _tellRecording(loc.ret_rec_need_play, isError: true);
          return;
        }
        // El canal para el que se pidió: su nombre, su programa y su clave
        // van juntos aunque algo cambie mientras se espera a la guía.
        final item = contentItem;
        final program = await _programNow(item);
        if (!mounted) return;
        if (!identical(item, contentItem)) return; // ya es otro canal
        // De un canal protegido, o en incógnito: la grabación lo hereda.
        var locked = await _isPrivate(item);
        if (!mounted) return;
        if (_incognitoNow) {
          final sure = await showRensiDialog<bool>(
            context,
            overVideo: true,
            title: loc.ret_rec_incognito_title,
            message: loc.ret_rec_incognito_body,
            actions: [
              RensiDialogAction(
                  label: loc.dvr_record, value: true, autofocus: true),
              RensiDialogAction(label: loc.cancel, value: false),
            ],
          );
          if (sure != true || !mounted) return;
          if (!identical(item, contentItem)) return;
          locked = true;
        }
        // ¿Desde ahora, o desde lo ya visto? Solo se pregunta si hay al menos
        // un minuto guardado de ESTE canal.
        var backlog = Duration.zero;
        // (Si graba el propio motor desde su retroceso, ya lo incluye.)
        if (!(DvrService.instance.engineCanRecord && from != null)) {
          final kept = await DvrService.instance.keptBack(_relayedUrl);
          if (!mounted) return;
          if (!identical(item, contentItem)) return;
          if (DvrService.offersBack(kept)) {
            final back = await showRensiDialog<bool?>(
              context,
              overVideo: true,
              title: loc.ret_rec_from_title,
              actions: [
                RensiDialogAction(
                    label: loc.ret_rec_from_now, value: false, autofocus: true),
                RensiDialogAction(
                    label: loc.ret_rec_from_back(
                        kept.inMinutes < 1 ? 1 : kept.inMinutes),
                    value: true),
                RensiDialogAction(label: loc.cancel, value: null),
              ],
            );
            if (back == null || !mounted) return;
            if (!identical(item, contentItem)) return;
            // Mientras se decidía pudo pausarse.
            if (_recordNeedsPlaying && !_player.state.playing) {
              _tellRecording(loc.ret_rec_need_play, isError: true);
              return;
            }
            if (back) backlog = kept;
          }
        }
        final problem = await DvrService.instance.record(
          _player,
          backlog: backlog,
          channelName: item.name,
          channelKey: PlayerLinks.recallKey(item),
          locked: locked,
          programName: program,
          relayUrl: _relayedUrl,
          fromPts: from,
          kept: from == null ? Duration.zero : shift!.available,
        );
        if (!mounted) {
          // Se salió mientras arrancaba. Al irse el reproductor se cierra el
          // canal y lo normal es que no llegue a empezar: se dice sobre la
          // pantalla que haya, que no se quede creyendo que graba. (Si llegó
          // a empezar, sigue por detrás con la marca REC global.) Pero no
          // sobre OTRO canal: si ya hay otro reproductor abierto, «este
          // canal» sería el que se ve ahora.
          final overlay = appNavigatorKey.currentState?.overlay;
          if (problem != null &&
              problem != DvrProblem.saving &&
              _open == 0 &&
              overlay != null &&
              overlay.mounted) {
            RensiToast.show(overlay.context,
                _recordProblemText(overlay.context.loc, problem),
                isError: true);
          }
          return;
        }
        if (problem != null) {
          // (El zapeo espera a que arranque; por si acaso, nunca se dice de
          // un canal lo que le pasó a otro.)
          if (!identical(item, contentItem)) return;
          _tellRecording(_recordProblemText(loc, problem),
              isError: problem != DvrProblem.saving);
          return;
        }
        // Lo que se graba, ¿es lo que se ve? (Si no, la lleva la marca global.)
        _syncRecording();
        if (!_recording) return;
        // Se pausó mientras arrancaba: igual que pausar grabando.
        if (!_player.state.playing) {
          await _stopRecordingForPause(confirm: false);
          return;
        }
        final fits = await DvrService.instance.fits(
            bytesPerSecond: await _inputRate());
        if (!mounted) return;
        _tellRecording(fits == null
            ? loc.dvr_recording
            : '${loc.dvr_recording} '
                '${loc.ret_rec_fits(recordingRoughTime(fits, loc))}');
      }
    } finally {
      _dvrBusy = false;
    }
  }

  /// El programa que la guía dice que se emite ahora en este canal; vacío si
  /// no hay guía (o tarda: grabar no espera por un nombre).
  Future<String> _programNow(ContentItem item) async {
    try {
      final now = DateTime.now();
      final list = await MediaKitControlsDelegate.programmesOf(item)
          .timeout(const Duration(seconds: 2));
      for (final p in list) {
        if (!p.start.isAfter(now) && p.end.isAfter(now)) return p.title.trim();
      }
    } catch (_) {}
    return '';
  }

  void _onRecordingStopped(DvrProblem problem, String? saved) {
    if (!mounted) return;
    setState(() => _recording = false);
    _tvDelegate?.refresh();
    final loc = context.loc;
    _tellRecording(recordingStopText(loc, problem, saved),
        isError: recordingStopIsError(problem, saved));
  }

  bool _stoppingForPause = false;

  /// La actividad se destruyó con esta pantalla abierta.
  bool _detached = false;

  /// Ya se contestó «Estás grabando…» al abrir esta pantalla (un reintento
  /// de la apertura no vuelve a preguntar).
  bool _recordingGatePassed = false;

  /// ¿Gasta una conexión del proveedor? Un archivo del aparato (una descarga,
  /// o una grabación que se ve por el servidor propio), no.
  static bool _usesProvider(ContentItem item) {
    if (PlayerLinks.keyOf(item).$1 == offlinePlaylistId) return false;
    return Uri.tryParse(item.url)?.scheme.startsWith('http') ?? false;
  }

  /// Se va a abrir [next] (al entrar, o zapeando). Si se está grabando OTRO
  /// canal, eso es una segunda conexión: se pregunta siempre, y «Seguir
  /// grabando» solo se ofrece si se sabe que cabe en la cuenta. Falso: no se
  /// abre (se queda donde estaba).
  Future<bool> _mayOpenWhileRecording(ContentItem next,
      {bool zapping = false}) async {
    final dvr = DvrService.instance;
    // Empezando a grabar (se espera a la guía y al relevo): el canal no se
    // mueve hasta saber si graba; si no, se grabaría uno viendo otro.
    if (zapping && _dvrBusy && !_recording) {
      _tellRecording(context.loc.ret_rec_wait_start);
      return false;
    }
    // «Guardando…»: el relevo retiene la conexión de la grabación hasta
    // soltar el archivo. Abrir otra cosa ahora sería una segunda, sin haber
    // preguntado: se espera.
    if (dvr.saving.value && _usesProvider(next) && !_sameAsPlaying(next)) {
      _tellRecording(context.loc.ret_rec_wait_saving);
      return false;
    }
    if (!dvr.isRecording) return true;
    // El mismo canal que se graba: el relevo lo da sin conexión nueva.
    if (dvr.recordingKey == PlayerLinks.recallKey(next)) return true;
    if (!dvr.outlivesPlayer) {
      // La graba el propio reproductor: el archivo es del canal que se deja.
      if (!zapping) return true;
      final saved = await dvr.stop(_player, why: DvrProblem.channelClosed);
      if (mounted) setState(() => _recording = false);
      _tellRecordingClosed(saved);
      return true;
    }
    if (!_usesProvider(next)) return true;
    // Ya se contestó «Seguir grabando» y se está viendo otro canal: cambiar
    // a un tercero sustituye esa conexión, no añade ninguna. Solo se vuelve
    // a preguntar si el hueco de la cuenta ha cambiado (una descarga más).
    final kept = _keptPlan;
    if (zapping && kept != null && dvr.presenter.value != this) {
      final now = await RecordingSwitchPlan.of(AppState.currentPlaylist);
      if (!mounted) return false;
      if (now.max == kept.max && now.needed <= kept.needed && now.canKeep) {
        return true;
      }
    }
    return _askAboutRecording(overVideo: zapping);
  }

  bool get _incognitoNow =>
      (_tvDelegate?.incognito ?? false) || PlayerState.incognito.value;

  /// ¿Es [item] de los que no se enseñan sin más? Categoría oculta o con PIN,
  /// canal con candado o contenido para adultos (aunque la sesión esté
  /// desbloqueada ahora: lo grabado se queda cuando vuelva a cerrarse).
  Future<bool> _isPrivate(ContentItem item) => isPrivateContent(item);

  /// Con qué cuentas se contestó «Seguir grabando» la última vez.
  RecordingSwitchPlan? _keptPlan;

  bool _sameAsPlaying(ContentItem next) =>
      !_playerDisposed &&
      _recordingGatePassed &&
      PlayerLinks.recallKey(next) == PlayerLinks.recallKey(contentItem);

  /// «Estás grabando {canal}.» Verdadero: se puede abrir la otra conexión
  /// (porque se paró la grabación, o porque cabe y se eligió seguir).
  Future<bool> _askAboutRecording({required bool overVideo}) async {
    final dvr = DvrService.instance;
    if (_askingCategory || !mounted) return false;
    _askingCategory = true;
    final RecordingSwitchChoice choice;
    try {
      final plan = await RecordingSwitchPlan.of(AppState.currentPlaylist);
      if (!mounted) return false;
      // Pudo pararse sola mientras se contaba: ya no hay nada que preguntar.
      if (!dvr.outlivesPlayer) return true;
      choice = await askRecordingSwitch(context,
          channel: recordingChannelLabel(context.loc),
          plan: plan,
          overVideo: overVideo);
      _keptPlan = choice == RecordingSwitchChoice.keep ? plan : null;
    } finally {
      _askingCategory = false;
    }
    switch (choice) {
      case RecordingSwitchChoice.stay:
        return false;
      case RecordingSwitchChoice.keep:
        _recordingAsked = true;
        return true;
      case RecordingSwitchChoice.stop:
        _recordingAsked = true;
        if (dvr.isRecording) {
          final saved = await dvr.stop(_player);
          if (mounted) setState(() => _recording = false);
          _tellRecordingSaved(saved);
        }
        return true;
    }
  }

  /// Ya se preguntó (y se contestó seguir o parar) al abrir esto: enviarlo a
  /// la tele no vuelve a preguntar.
  bool _recordingAsked = false;

  /// Enviar a la tele mientras se graba aquí: la tele abre SU conexión con la
  /// misma cuenta (aunque sea el mismo canal). Es la segunda: se pregunta.
  Future<bool> _mayCastWhileRecording() async {
    if (_recordingAsked || !DvrService.instance.outlivesPlayer) return true;
    return _askAboutRecording(overVideo: false);
  }

  /// ¿Lo que se graba es lo que enseña esta pantalla? Entonces la marca y el
  /// «Parar» son los de aquí; si no, los lleva la marca global de la app.
  void _syncRecording() {
    final dvr = DvrService.instance;
    final mine = dvr.isRecording &&
        (!dvr.outlivesPlayer ||
            dvr.recordingKey == PlayerLinks.recallKey(contentItem));
    if (mine) {
      dvr.presenter.value = this;
    } else if (dvr.presenter.value == this) {
      dvr.presenter.value = null;
    }
    if (_recording != mine && mounted && !_playerDisposed) {
      setState(() => _recording = mine);
      _tvDelegate?.refresh();
    }
  }

  void _tellRecordingSaved(String? saved) {
    final where = _anywhere();
    if (where == null) return;
    RensiToast.show(
        where, saved == null ? where.loc.dvr_failed : where.loc.ret_rec_saved,
        isError: saved == null);
  }

  /// Un sitio donde avisar, aunque esta pantalla ya no esté.
  BuildContext? _anywhere() {
    if (mounted) return context;
    final overlay = appNavigatorKey.currentState?.overlay;
    return overlay != null && overlay.mounted ? overlay.context : null;
  }

  /// «Guardando…» aparece y se va: las fichas lo enseñan.
  void _onSavingChanged() {
    if (!mounted) return;
    _tvDelegate?.refresh();
    setState(() {});
  }

  /// Con lo que grabaría este canal, pausar corta la copia: hay que estar
  /// reproduciendo para empezar. (Con muxers en mpv, o con el relevo R1, no.)
  bool get _recordNeedsPlaying =>
      !DvrService.instance.engineCanRecord &&
      _relayedUrl != null &&
      !DvrService.relayKeepsAlive;

  /// Lo que llega del canal ahora, en bytes por segundo; null si no se sabe.
  Future<int?> _inputRate() async {
    try {
      final v = double.tryParse(await MpvProperties.read(_player, 'cache-speed')
          .timeout(const Duration(seconds: 1)));
      // Por debajo de 100 kb/s no es un canal de TV: es un dato sin asentar.
      return v == null || v < 12500 ? null : v.round();
    } catch (_) {
      return null;
    }
  }

  /// El canal deja de leerse (pausa, o la app en segundo plano): el relevo
  /// dejaría de copiar sin decirlo, con REC contando en falso. La grabación
  /// se cierra aquí, guardada y con su aviso.
  ///
  /// [confirm]: mira antes si de verdad es una pausa. Al recargar o reconectar
  /// el canal el reproductor también deja de «reproducir» un instante, y eso
  /// no es una pausa (si el canal se cierra, lo dice el relevo con su motivo).
  Future<void> _stopRecordingForPause({bool confirm = true}) async {
    final dvr = DvrService.instance;
    if (!_recording || !dvr.isRecording || _stoppingForPause) return;
    // mpv con muxers graba lo que llega aunque la imagen esté parada; y con
    // el relevo R1 la grabación tampoco dependerá del reproductor.
    if (dvr.survivesPause) return;
    _stoppingForPause = true;
    try {
      if (confirm) {
        final path = dvr.activePath;
        final paused = await MpvProperties.read(_player, 'pause')
            .timeout(const Duration(seconds: 1), onTimeout: () => 'yes');
        if (paused != 'yes' || dvr.activePath != path || !dvr.isRecording) {
          return;
        }
      }
      final saved = await dvr.stop(_player, why: DvrProblem.paused);
      _onRecordingStopped(DvrProblem.paused, saved);
    } catch (_) {
    } finally {
      _stoppingForPause = false;
    }
  }

  static bool _hasData(String? path) {
    try {
      return path != null && File(path).lengthSync() > 0;
    } catch (_) {
      return false;
    }
  }

  /// Los avisos de grabar salen arriba: abajo taparían las fichas.
  void _tellRecording(String text, {bool isError = false}) {
    if (!mounted) return;
    RensiToast.show(context, text, isError: isError);
  }

  /// Reproductores abiertos ahora mismo (para no decir de «este canal» algo
  /// que le pasó a otro que ya se cerró).
  static int _open = 0;

  /// Por qué no se pudo empezar a grabar, con su texto.
  static String _recordProblemText(AppLocalizations loc, DvrProblem problem) =>
      switch (problem) {
        DvrProblem.noSpace => loc.ret_rec_no_space,
        DvrProblem.spaceUnknown => loc.ret_rec_no_storage,
        DvrProblem.saving => loc.ret_rec_wait_saving,
        _ => loc.dvr_failed,
      };

  /// Zapear o salir cierra la grabación: se dice, aunque esta pantalla ya no
  /// esté (el aviso sale sobre la que quede).
  void _tellRecordingClosed(String? saved) {
    final overlay = appNavigatorKey.currentState?.overlay;
    final BuildContext where;
    if (mounted) {
      where = context;
    } else if (overlay != null && overlay.mounted) {
      where = overlay.context;
    } else {
      return;
    }
    final loc = where.loc;
    RensiToast.show(
        where, saved == null ? loc.dvr_failed : loc.ret_rec_stopped_channel,
        isError: saved == null);
  }

  /// Lo que hace la ficha «Grabar», y si se ofrece.
  @visibleForTesting
  Future<void> debugToggleRecording() => _toggleRecording();
  @visibleForTesting
  bool get debugCanRecord => _canRecord;
  @visibleForTesting
  Player get debugPlayer => _player;

  /// El relevo vio que este canal no es un flujo continuo y lo mandó directo.
  /// (Se apunta el canal: el siguiente vuelve a empezar.)
  String? _bypassedUrl;
  bool get _relayBypassed => _bypassedUrl == contentItem.url;

  /// La dirección de verdad del canal si lo que ve mpv es el relevo local;
  /// null si va directo (HLS, relevo apagado…).
  String? get _relayedUrl {
    if (!_dvrEnabled || _relayBypassed || _playerDisposed) return null;
    try {
      final list = _player.state.playlist;
      if (list.medias.isEmpty) return null;
      final open = list.medias[list.index.clamp(0, list.medias.length - 1)].uri;
      final original = LiveRelay.original(open);
      return original == open ? null : original;
    } catch (_) {
      return null;
    }
  }

  /// «Grabar» se ofrece: el motor sabe escribir, o el canal va por el relevo.
  bool get _canRecord =>
      _dvrEnabled && DvrService.instance.canRecord(relayUrl: _relayedUrl);

  /// La app graba, pero este canal no (no va por el relevo: HLS…): el botón
  /// sale apagado y dice por qué, en vez de desaparecer.
  bool get _recordBlocked =>
      _dvrEnabled && !_canRecord && DvrService.instance.offered;

  void _onRelayEvent(String event, Map<String, Object> data) {
    LiveOpenTrace.instance.relay(event, data);
    // Solo cuenta para el desglose de la apertura.
    if (event == 'pide') return;
    if (event == 'respuesta') {
      // Ya apuntada (enmascarada) por quien la recibió. Solo cuenta la
      // de ESTE canal: la de otro (el que se acaba de dejar) no es de
      // lo que se ve. Y si aún queda colchón, la imagen sigue: se dirá
      // cuando falte (el relevo la repite en cada intento).
      if (_wasPlaying && (_liveBuffer?.covers ?? false)) return;
      _noteResponse(ProviderResponses.instance.of(contentItem.url));
      return;
    }
    // Al registro, nunca la ruta de un archivo (la parte siguiente de una
    // grabación la lleva en `siguiente`).
    LiveEvents.instance.note('relevo $event', {
      for (final e in data.entries)
        if (e.key != 'siguiente' && e.key != 'path' && e.key != 'url')
          e.key: e.value,
    });
    if (event == 'empalme' || event == 'discontinuidad') {
      unawaited(_retimeSpliced());
    }
    // Lo ya visto dejó de guardarse (poco sitio, disco lento): se dice, que
    // «Grabar» ya no ofrecerá empezar antes. Solo a quien lo encendió.
    if (event == 'anillo' && _dvrEnabled && DvrService.instance.ringWentOff()) {
      _tellRecording(context.loc.ret_rec_ring_off, isError: true);
    }
    // Ya no es un flujo continuo: la regla no lo cubre.
    if (event == 'directo' && _retimed != null) {
      unawaited(_clearRetime('no_ts'));
    }
    // No es un flujo continuo: el relevo no puede decir cómo es. Si se
    // abrió por copia porque se recordaba entrelazado, ya no vale.
    if (event == 'directo' && (_plane?.forInterlaced ?? false)) {
      unawaited(_onFields(_relayOwner, contentItem.url, false,
          const {'primero': 1, 'codec': 'no_ts'}));
    }
    // El relevo lleva rato sin nada que entregar: el aviso de siempre
    // («Se perdió la conexión. Reintentando…») hasta que vuelva a haber.
    final waiting = relayWaits(event, _relayWaiting);
    if (waiting != _relayWaiting && mounted && !_playerDisposed) {
      _relayWaiting = waiting;
      _bufferHudTick.value++;
    }
    // Este canal no va por el relevo: aquí no se puede grabar. Un aviso que
    // llega tarde, de un canal que ya se dejó, no es de este.
    final about = data['canal'];
    final mine = about is! String ||
        about == LiveRelay.channelKey(LiveRelay.original(contentItem.url));
    if (event == 'directo' &&
        mine &&
        !_relayBypassed &&
        mounted &&
        !_playerDisposed) {
      _bypassedUrl = contentItem.url;
      _tvDelegate?.refresh();
      setState(() {});
    }
    // Los avisos de la grabación no pasan por aquí: los oye `DvrService`
    // por `LiveRelay.onRecording`, haya reproductor o no.
  }

  void _onShiftNotice(LiveShiftNotice notice) {
    if (!mounted) return;
    final loc = context.loc;
    final text = switch (notice) {
      LiveShiftNotice.noSpace => loc.ret_no_space,
      LiveShiftNotice.pauseLimit => loc.ret_pause_limit,
      LiveShiftNotice.restarted => loc.ret_restarted,
      LiveShiftNotice.rotated => loc.alm_rotated,
      LiveShiftNotice.storageLost => loc.alm_lost,
      LiveShiftNotice.storageSlow => loc.alm_slow,
      LiveShiftNotice.storageChecking => loc.alm_checking,
      LiveShiftNotice.usbMissing => loc.alm_no_usb,
    };
    // En la TV, por el aviso del propio reproductor: el de la página de
    // debajo (SnackBar) queda tapado por el vídeo y no se veía.
    final tv = _tvControls;
    if (tv != null) {
      tv.showToast(text, kind: TvToastKind.notice);
    } else {
      _showNotice(text);
    }
  }

  Widget _buildVideo(BuildContext context) {
    final plane = _plane;
    final controller = _videoController;
    // En la TV reanuda didChangeAppLifecycleState, tras el PIN.
    final resumeOnReturn =
        !ResponsiveHelper.isTelevisionDevice || _isCastReceiver;
    if (plane != null) {
      return ValueListenableBuilder<BoxFit>(
        valueListenable: PlayerState.videoFit,
        builder: (_, fit, __) => PlaneVideoView(
          controller: plane,
          subtitles: PlayerState.subtitleConfiguration,
          fit: fit,
          subtitleLift: _planeSubtitleLift,
          pauseInBackground: !PlayerState.backgroundPlay,
          resumeOnReturn: resumeOnReturn,
        ),
      );
    }
    // Solo durante el cambio del plano a textura.
    if (controller == null) return const SizedBox.expand();
    return getVideo(context, controller, PlayerState.subtitleConfiguration,
        resumeOnReturn: resumeOnReturn);
  }

  /// El colchón del directo: el aviso de conexión ([LiveBuffer]).
  LiveBufferDriver? _liveBuffer;

  /// «Empezar cuando haya N s» y la parada para rellenar ([LiveStart]).
  LiveStartGate? _liveStart;

  void _startLiveBuffer(int seconds) {
    _liveBuffer?.dispose();
    if (_playerDisposed || !mounted) return;
    _liveBuffer = LiveBufferDriver(
      _player,
      seconds: seconds,
      onChange: () {
        if (mounted) setState(() {});
      },
    );
  }

  /// Solo en la app de pruebas: [qaLavf].
  static String _qaLavf = '';

  /// Tune libmpv (via media_kit) for smooth IPTV playback on low-power Android
  /// TV boxes (e.g. Amlogic Mi Box). NOTE: `hwdec`/`vo` are intentionally NOT set
  /// here: VideoDecoderSession owns them, and the AndroidVideoController writes
  /// them AFTER this runs.
  Future<void> _tuneForPerformance() async {
    ProviderResponses.instance.saveText = await providerResponseText.read();
    if (kRensiQa) {
      final more = await qaLavf.read();
      _qaLavf = more.isEmpty ? '' : ',$more';
      liveCadenceQa = liveCadenceParse(await qaCadenceRemedy.read());
      debugPrint('RENSI_QA_CADENCIA remedio=${liveCadenceRemedy.label} '
          'camino=${liveCadencePath.label}');
    }
    if (_player.platform is NativePlayer) {
      final isLive =
          widget.contentItem.contentType == ContentType.liveStream;
      if (isLive) {
        LiveRelay.onEvent = _onRelayEvent;
        LiveRelay.onFields = _onFields;
        await LiveRelay.ready();
        LiveOpenTrace.instance.mark('relevo');
        if (LiveRelay.startMs case final ms?) {
          LiveOpenTrace.instance.add('relevo_arranque_ms', ms);
        }
        // Sin esperarlo: el nombre de fábrica ya es el del reproductor.
        unawaited(MpvProperties.read(_player, 'user-agent').then((agent) {
          if (agent.isNotEmpty) LiveRelay.agent = agent;
        }).catchError((_) {}));
      }
      // Todas de una vez, sin esperar una a una: tienen que llegar a mpv antes de
      // abrir el título.
      final sent = <Future<void>>[];
      void set(String name, String value) =>
          sent.add(MpvProperties.write(_player, name, value));
      try {
        if (isLive) {
          // El directo: lo decide [LiveBuffer] (tope elegido en Ajustes).
          final seconds =
              LiveBuffer.nearest(await liveBufferSeconds.read());
          LiveBuffer.cacheOptions(seconds: seconds).forEach(set);
          if (LiveBuffer.paced(seconds)) _startLiveBuffer(seconds);
          _liveStart?.dispose();
          _liveStart = LiveStartGate(
            _player,
            seconds: 0,
            paced: LiveBuffer.paced(seconds),
            limit: seconds,
            onLongStop: () {
              if (!mounted || _playerDisposed) return;
              // La puerta ha visto moverse la imagen de este canal antes de
              // vaciarse: llegó a verse, aunque el vigilante (cada 5 s) aún
              // no lo hubiera apuntado. Sin esto, un vaciado a los pocos
              // segundos de abrir pasaba entero sin «Reintentando…».
              _watchedChannelKey = PlayerLinks.recallKey(contentItem);
              _liveBuffer?.held();
              _bufferHudTick.value++;
            },
          );
        } else {
          // Cine y series: lo decide [VodCache] (ver ahí qué limita de verdad
          // cada opción).
          int? qaSeconds;
          var hold = false, donate = false;
          if (kRensiQa) {
            qaSeconds = await qaVodCacheSecs.read();
            hold = await qaVodHold.read() == 1;
            donate = await qaVodDonate.read() == 1;
            // Retomar en la imagen clave anterior (solo para medirlo): llegar
            // al punto exacto obliga a bajar y descodificar todo lo que hay
            // desde ella, hasta 10 s de película antes de la primera imagen.
            // Con el interruptor apagado se repone: una apertura anterior
            // que no llegó a dar imagen pudo dejarlo en «no».
            _keyResume = await qaVodResumeKey.read() == 1;
            _keyTarget = null;
            set('hr-seek', _keyResume ? 'no' : 'yes');
            debugPrint('RENSI_CINE retomar=${_keyResume ? 'clave' : 'exacto'}');
          }
          VodCache.options(qaSeconds: qaSeconds, hold: hold, donate: donate)
              .forEach(set);
          debugPrint(VodCache.logLine(
              qaSeconds: qaSeconds, hold: hold, donate: donate));
        }
        // AUTO-RECONEXIÓN de red (ffmpeg): si el stream HTTP se corta un instante
        // (señal débil), reconecta solo en vez de quedarse entrecortado o parar
        // (evita además el reopen que reinicia). Clave para conexiones malas.
        set(
            'demuxer-lavf-o',
            'reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,'
                'reconnect_delay_max=5$_qaLavf');
        // Quien reengancha de verdad es la conexión (mpv le pone de fábrica
        // hasta cuatro intentos, a 0, 1, 3 y 7 s). En cine y series, dos: en el
        // acto y al segundo, que absorben sin que se note el servidor que
        // cierra una conexión ociosa y el microcorte de la red. Si no conecta,
        // las reaperturas las lleva la app con sus esperas
        // ([VodRecovery]), y las dos cosas a la vez eran el doble de peticiones
        // al proveedor. El directo va por el relevo local.
        if (!isLive) set('stream-lavf-o', 'reconnect_delay_max=1');
        // DESENTRELAZADO: mucho contenido IPTV es ENTRELAZADO (1080i/576i) y sin
        // desentrelazar se ve con microcortes/"peine" — justo el síntoma de
        // "algunos formatos cortan". mpv solo desentrelaza los frames MARCADOS
        // como entrelazados (respeta el flag de campo), así que el contenido
        // PROGRESIVO no se toca ni se suaviza.
        set('deinterlace', 'yes');
        await Future.wait(sent);
      } catch (_) {
        // Best-effort; defaults are fine if a property is unsupported.
      }
      // Cine y series no guardan nada de mpv en el disco. Si esa orden no
      // llegó a aplicarse (aquí arriba un fallo se calla), que al menos conste.
      if (!isLive) {
        unawaited(MpvProperties.read(_player, 'cache-on-disk').then((value) {
          if (value.isNotEmpty && value != 'no') {
            debugPrint('RENSI_CINE cache_disco=1');
          }
        }).catchError((Object _) {}));
      }
    }
  }

  void _showSeekFeedback(Duration pos, Duration dur,
      {Duration hold = const Duration(milliseconds: 1500)}) {
    _seekHideTimer?.cancel();
    if (mounted) {
      setState(() {
        _seekPos = pos;
        _seekDur = dur;
      });
    }
    _seekHideTimer = Timer(hold, () {
      if (mounted) setState(() => _seekPos = null);
    });
  }

  /// Avance/retroceso ACELERADO en la TV (solo VOD). Cada pulsación consecutiva
  /// en la misma dirección crece el paso (15s → 1min → 3min → 5min) y ACUMULA
  /// sobre un objetivo pendiente que se muestra en la barra; el seek real ocurre
  /// UNA vez ~350ms tras la última pulsación. Ventajas: (1) para contenido largo
  /// se recorre rápido manteniendo pulsado mientras se ve el tiempo proyectado;
  /// (2) no hay un re-buffer por cada paso (antes cada pulsación hacía un seek);
  /// (3) al comprometer se reanuda con play() — algunas cajas de TV dejan el
  /// stream buffering-sin-reanudar tras un seek (parecía pausado con spinner y
  /// exigía un OK). Cambiar de dirección o una pausa larga reinicia la racha al
  /// paso fino.
  void _seekBy(bool forward) {
    final dur = _player.state.duration;
    if (dur <= Duration.zero) return; // sin duración fiable (no es VOD)
    final now = DateTime.now();
    final gap =
        _lastSeekPressAt == null ? null : now.difference(_lastSeekPressAt!);
    _lastSeekPressAt = now;
    if (_pendingSeekTarget == null ||
        _seekForward != forward ||
        (gap != null && gap > const Duration(milliseconds: 900))) {
      _seekStreak = 0;
      _lastSeekEscalationAt = now;
      _seekForward = forward;
      _seekWasPlaying = _player.state.playing || _seekInProgress;
      _pendingSeekTarget = _player.state.position;
    } else if (shouldEscalateSeek(
      level: _seekStreak,
      lastEscalation: _lastSeekEscalationAt,
      now: now,
      maxLevel: _maxSeekLevel,
      every: _seekEscalateEvery,
    )) {
      // Subir de nivel como mucho una vez cada ~750ms de mantener pulsado (no por
      // evento): así un KeyRepeat veloz no dispara el paso a su tope de golpe.
      _seekStreak++;
      _lastSeekEscalationAt = now;
    }
    final step = seekStepForLevel(_seekStreak);
    var target = _pendingSeekTarget! + (forward ? step : -step);
    // Tope 1s antes del final: evita seek EXACTO a EOF (que carreraría con el
    // evento `completed`/auto-avance de serie) y deja algo que reproducir.
    final cap =
        dur > const Duration(seconds: 1) ? dur - const Duration(seconds: 1) : dur;
    if (target > cap) target = cap;
    if (target < Duration.zero) target = Duration.zero;
    _pendingSeekTarget = target;
    _showSeekFeedback(target, dur); // la barra muestra el objetivo proyectado
    _seekCommitTimer?.cancel();
    _seekCommitTimer =
        Timer(const Duration(milliseconds: 350), _commitPendingSeek);
  }

  void _commitPendingSeek() => _commitSeek(resume: _seekWasPlaying);

  /// Ejecuta el seek acumulado una sola vez. [resume]=true reanuda con play()
  /// (arregla el "buffering sin reanudar" de algunas cajas de TV tras un seek);
  /// se pasa false cuando el usuario tomó control explícito de la pausa alrededor
  /// del seek, para NO revertir su pausa.
  void _commitSeek({required bool resume}) {
    final target = _pendingSeekTarget;
    _seekCommitTimer?.cancel();
    _seekCommitTimer = null;
    _pendingSeekTarget = null;
    _seekStreak = 0;
    if (target == null) return;
    // El timer pudo sobrevivir a un dispose (p.ej. AppLifecycleState.detached):
    // no tocar un player liberado.
    if (!mounted || _playerDisposed) return;
    // Cortado y aún sin volver: el motor está parado y no salta. Se reabrirá
    // donde se pide, no donde se cortó.
    if (_vodResume != null) {
      _vodResume = target;
      if (_lastGoodPosition != null) _lastGoodPosition = target;
      if (_heldStart != null) _heldStart = target;
    }
    unawaited(_unlessDisposed(() => _player.seek(target)));
    // La posición saltó por el seek: reiniciar la línea base del watchdog en vivo
    // para que el salto no cuente como avance ni como cuelgue.
    _resetLiveWatchdogBaseline();
    if (resume) {
      unawaited(_unlessDisposed(_player.play));
      // Gracia: ignorar el 'playing=false' del re-buffer para no levantar el
      // panel de pausa mientras el stream se recompone.
      _seekInProgress = true;
      _seekGraceTimer?.cancel();
      _seekGraceTimer = Timer(const Duration(milliseconds: 1200), () {
        _seekInProgress = false;
      });
    } else {
      _seekInProgress = false;
      _seekGraceTimer?.cancel();
    }
  }

  /// El usuario pulsa play/pausa alrededor de un seek: cerrar el seek pendiente
  /// SIN reanudar y soltar la supresión del panel de pausa, para que su toggle
  /// mande sobre la reanudación automática del commit.
  void _settleSeekForManualToggle() {
    if (_pendingSeekTarget == null && !_seekInProgress) return;
    _seekWasPlaying = false;
    _seekGraceTimer?.cancel();
    _seekInProgress = false;
    if (_pendingSeekTarget != null) _commitSeek(resume: false);
  }

  /// Descarta un seek acumulado SIN ejecutarlo ni tocar el player. Para cuando la
  /// posición pendiente deja de tener sentido (p.ej. al saltar de episodio).
  void _cancelPendingSeek() {
    _seekCommitTimer?.cancel();
    _seekCommitTimer = null;
    _seekGraceTimer?.cancel();
    _pendingSeekTarget = null;
    _seekStreak = 0;
    _seekInProgress = false;
    if (mounted) setState(() => _seekPos = null); // oculta la barra del objetivo
  }

  /// Short OK during playback. First press reveals the playback info bar (the
  /// TITLE, and for seekable content the progress + current/total time) without
  /// pausing — so the viewer can see WHAT is playing and how far in. Pressing OK
  /// again while the bar is showing toggles play/pause. Live has no duration, so
  /// the bar shows just the title; a second OK still toggles.
  void _handleOkTap() {
    // OK alrededor de un seek: cerrar el seek pendiente y que ESTE OK gobierne
    // play/pausa (la reanudación automática del commit no debe revertirlo). Deja
    // el estado estable para que un 'playing=false' de pausa levante el panel.
    if (_pendingSeekTarget != null || _seekInProgress) {
      _settleSeekForManualToggle();
      _player.playOrPause();
      _revealInfoBar(hold: const Duration(seconds: 4));
      return;
    }
    // Paused (rich panel up, or otherwise not playing): OK resumes directly —
    // don't force a second press.
    if (_showPausePanel || !_player.state.playing) {
      _player.playOrPause();
      return;
    }
    // Playing: first OK reveals the info bar (title + progress), second pauses.
    if (_seekPos == null) {
      _revealInfoBar(hold: const Duration(seconds: 4));
      return;
    }
    _player.playOrPause();
  }

  /// Reveal the transient playback info bar (title + progress/time), reusing the
  /// seek-feedback surface so pause/play and OK share one overlay. Works for
  /// live too (dur == 0 → the bar shows title only).
  void _revealInfoBar({Duration hold = const Duration(seconds: 3)}) {
    final tv = _tvControls;
    if (tv != null) return tv.reveal();
    _showSeekFeedback(_player.state.position, _player.state.duration, hold: hold);
  }

  static String _fmtDur(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  Widget _buildSeekOverlay() {
    final pos = _seekPos, dur = _seekDur;
    // The rich pause panel already carries the title + progress, so suppress the
    // thin bar underneath it to avoid a double display.
    if (pos == null || _showPausePanel) {
      return const SizedBox.shrink();
    }
    final hasDur = dur != null && dur.inMilliseconds > 0;
    final title = PlayerState.currentContent?.name ?? contentItem.name;
    final progress =
        hasDur ? (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0) : 0.0;
    return Positioned(
      left: 24,
      right: 24,
      bottom: 40,
      child: IgnorePointer(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.7),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // TITLE — the whole point of the info bar: what is playing.
              if (title.isNotEmpty)
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: AppThemes.tenFoot(context, 15),
                  ),
                ),
              if (hasDur) ...[
                if (title.isNotEmpty) const SizedBox(height: 8),
                Row(
                  children: [
                    Text(_fmtDur(pos),
                        style: TextStyle(
                            color: Colors.white,
                            fontSize: AppThemes.tenFoot(context, 12))),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 4,
                          backgroundColor: Colors.white24,
                          valueColor:
                              const AlwaysStoppedAnimation(Color(0xFFC75F41)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(_fmtDur(dur),
                        style: TextStyle(
                            color: Colors.white70,
                            fontSize: AppThemes.tenFoot(context, 12))),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _setupPip() async {
    // PiP is a phone feature. On Android TV / large screens the system PiP
    // transition can hang the device, so never arm auto-PiP there.
    if (!mounted) return;
    if (ResponsiveHelper.isDesktopOrTV(context)) {
      await PipService.instance.setAutoEnter(false);
      return;
    }
    final pip = PipService.instance;
    if (!await pip.isAvailable()) return;
    if (!mounted) return;

    final autoPip = await UserPreferences.getAutoPipOnHome();
    await pip.setAutoEnter(autoPip);

    _pipWidthSubscription = _player.stream.width.listen((w) {
      if (w == null || w <= 0) return;
      _lastVideoWidth = w;
      _pushAspect();
    });
    _pipHeightSubscription = _player.stream.height.listen((h) {
      if (h == null || h <= 0) return;
      _lastVideoHeight = h;
      _pushAspect();
    });
  }

  void _pushAspect() {
    final w = _lastVideoWidth, h = _lastVideoHeight;
    if (w == null || h == null) return;
    PipService.instance.updateAspectRatio(width: w, height: h);
  }

  void _changeChannel(int direction) {
    final queue = PlayerState.queue ?? _queue;
    if (queue == null || queue.length <= 1) return;

    // Coalesce rapid presses: advance a pending index immediately but only
    // reopen the stream ~350ms after the user stops, instead of reopening on
    // every key repeat (which caused flicker/reconnect storms).
    final at = queue.indexWhere((i) => PlayerLinks.same(i, contentItem));
    final base = _pendingChannelIndex ?? (at < 0 ? _currentItemIndex : at);
    final newIndex = base + direction;
    if (newIndex < 0 || newIndex >= queue.length) return;
    _pendingChannelIndex = newIndex;

    _channelDebounceTimer?.cancel();
    _channelDebounceTimer = Timer(const Duration(milliseconds: 350), () {
      final target = _pendingChannelIndex;
      _pendingChannelIndex = null;
      if (target != null) {
        EventBus().emit('player_content_item_index_changed', target);
      }
    });
  }

  // Android TV / D-pad / keyboard handler. Returns handled when the key is
  // consumed so it does not propagate to media_kit's own bindings.
  KeyEventResult _handleRemoteKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    final isOkKey = key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter;
    final anyOverlayOpen = _showChannelList ||
        PlayerState.showVideoSettings ||
        PlayerState.showVideoInfo;

    // Overlay "atascado" (VOD/serie que no arranca): es ADITIVO sobre el player,
    // así que el foco lo conserva _remoteFocusNode y el autofocus del botón es
    // no-op → interceptar OK aquí para que el mando pueda reintentar (si no,
    // quedaría visible pero inalcanzable en una caja de TV solo-mando).
    if (_stuckBuffering && isOkKey) {
      if (event is KeyUpEvent) {
        setState(() => _stuckBuffering = false);
        _retryPlayback();
      }
      return KeyEventResult.handled;
    }

    // En TV el resto de las teclas son de la capa de controles.
    if (_tvControls == null) {
      _createTvControls(); // la app acaba de saber que está en una TV
      if (_tvControls != null) setState(() {});
    }
    final tv = _tvControls;
    if (tv != null) return tv.handleKey(event);

    if (TouchChrome.blocks(key)) return KeyEventResult.handled;

    // TV pause panel: while the focus ring sits on the "Siguiente episodio"
    // button, OK skips to the next episode instead of resuming. Consume every
    // phase (down/repeat/up) so the generic OK handler below never also fires,
    // and act on the up so a single press equals one skip.
    if (isOkKey &&
        _showPausePanel &&
        _hasNextEpisode &&
        _nextEpisodeFocusNode.hasFocus &&
        !anyOverlayOpen &&
        !_channelBuffer.isActive) {
      if (event is KeyUpEvent) _skipToNextEpisode();
      return KeyEventResult.handled;
    }

    // OK/center: SHORT press = reveal the progress/time info bar first, then
    // pause on a second press (see _handleOkTap); LONG press (≈450ms) = open the
    // player options panel (audio/subtitles). On a basic Android TV remote this is the
    // only route to audio/subtitle selection for LIVE and queued content, where
    // the Menu key is already taken by the channel list. Skipped while an overlay
    // is open (OK acts on it) or while typing a channel number (OK commits it).
    if (isOkKey && !anyOverlayOpen && !_channelBuffer.isActive) {
      if (event is KeyDownEvent) {
        _okHoldFired = false;
        _okDownStarted = true;
        _okHoldTimer?.cancel();
        _okHoldTimer = Timer(const Duration(milliseconds: 450), () {
          // Don't pop settings mid channel-number entry, or once unmounted.
          if (!mounted || _channelBuffer.isActive) {
            _okDownStarted = false;
            return;
          }
          _okHoldFired = true;
          _okDownStarted = false; // the press is consumed by the long-press
          EventBus().emit('toggle_video_settings', true);
        });
        return KeyEventResult.handled;
      }
      if (event is KeyUpEvent) {
        // Only a press that actually started here becomes a short-press toggle
        // (guards against an OK-up that follows a channel-number commit, etc.).
        if (!_okDownStarted) return KeyEventResult.ignored;
        _okDownStarted = false;
        final wasHold = _okHoldFired;
        _okHoldFired = false;
        _okHoldTimer?.cancel();
        _okHoldTimer = null;
        if (!wasHold) _handleOkTap();
        return KeyEventResult.handled;
      }
      // KeyRepeatEvent while holding OK: swallow so it neither pauses nor drives
      // the video behind; the timer decides when the long-press fires.
      return KeyEventResult.handled;
    }

    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final hasQueue = _queue != null && _queue!.length > 1;
    // Channel up/down (D-pad up/down) only makes sense for live TV. For
    // VOD/series it must not jump to another title — those use up/down for
    // the controls instead.
    final isLive =
        PlayerState.currentContent?.contentType == ContentType.liveStream;

    // TV pause panel next-episode ring: DOWN moves the focus ring onto the
    // "Siguiente episodio" button (revealing its highlight); UP or BACK returns
    // the ring to the player so OK resumes as usual. Only while the panel is up
    // and a next episode exists — otherwise these keys fall through unchanged
    // (DOWN is a no-op on non-live, BACK still exits).
    if (_showPausePanel && _hasNextEpisode) {
      if (!_nextEpisodeFocusNode.hasFocus &&
          key == LogicalKeyboardKey.arrowDown) {
        _nextEpisodeFocusNode.requestFocus();
        return KeyEventResult.handled;
      }
      if (_nextEpisodeFocusNode.hasFocus &&
          key == LogicalKeyboardKey.arrowUp) {
        _remoteFocusNode.requestFocus();
        return KeyEventResult.handled;
      }
      if (_nextEpisodeFocusNode.hasFocus &&
          (key == LogicalKeyboardKey.escape ||
              key == LogicalKeyboardKey.goBack ||
              key == LogicalKeyboardKey.browserBack)) {
        // BACK con el foco en el botón "Siguiente episodio": devolver el ring al
        // player y NO consumir, para que este BACK siga el mismo camino de salida
        // que cualquier otro (PopScope). Con la confirmación de salida (#10a) eso
        // significa que la salida del player SIEMPRE es doble-atrás — este BACK
        // arma la confirmación (primer toque) igual que desde el player, no sale
        // directo.
        _remoteFocusNode.requestFocus();
        return KeyEventResult.ignored;
      }
    }

    // Channel-number entry: digit keys accumulate, Enter commits, Backspace
    // deletes. Only meaningful when there's a queue to jump within.
    if (hasQueue) {
      final digit = _digitForKey(key);
      if (digit != null) {
        // Starting a channel-number entry preempts any pending OK long-press
        // (e.g. OK held, then a digit typed) so settings can't pop mid-entry.
        _okHoldTimer?.cancel();
        _okHoldTimer = null;
        _okHoldFired = false;
        _okDownStarted = false;
        _channelBuffer.appendDigit(digit);
        return KeyEventResult.handled;
      }
      if (_channelBuffer.isActive) {
        if (key == LogicalKeyboardKey.backspace) {
          _channelBuffer.backspace();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter ||
            key == LogicalKeyboardKey.select) {
          _channelBuffer.commit();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.escape ||
            key == LogicalKeyboardKey.goBack ||
            key == LogicalKeyboardKey.browserBack) {
          _channelBuffer.clear();
          return KeyEventResult.handled;
        }
      }
    }

    // Toggle channel list (Menu / Info / "M")
    if (key == LogicalKeyboardKey.contextMenu ||
        key == LogicalKeyboardKey.info ||
        key == LogicalKeyboardKey.keyM) {
      if (hasQueue) {
        // Live / queued content: Menu shows the channel (or episode) list. The
        // audio/subtitle panel is reached by long-pressing OK (handled above),
        // which works on any remote regardless of a Menu button.
        EventBus().emit('toggle_channel_list', !_showChannelList);
        return KeyEventResult.handled;
      }
      // Single-item VOD has no channel list → Menu opens settings directly, so
      // it's never a dead key.
      EventBus().emit('toggle_video_settings', !PlayerState.showVideoSettings);
      return KeyEventResult.handled;
    }

    // Audio / subtitle settings panel. On a remote-only TV this is the ONLY
    // way to reach audio-track / subtitle selection: the gear button lives in
    // media_kit's touch control bar, which never mounts without a tap. Bound
    // to the dedicated media keys (real remotes) and to "A" (test/keyboards).
    if (key == LogicalKeyboardKey.mediaAudioTrack ||
        key == LogicalKeyboardKey.keyA) {
      EventBus().emit('toggle_video_settings', !PlayerState.showVideoSettings);
      return KeyEventResult.handled;
    }

    // Stream info panel ("I", or the dedicated info hardware key on VOD where
    // it isn't already the channel-list toggle).
    if (key == LogicalKeyboardKey.keyI) {
      EventBus().emit('toggle_video_info', !PlayerState.showVideoInfo);
      return KeyEventResult.handled;
    }

    // Any overlay open (channel list / settings / info): let arrow keys and OK
    // traverse the overlay itself instead of driving the video behind it, and
    // let BACK close the overlay.
    if (_showChannelList ||
        PlayerState.showVideoSettings ||
        PlayerState.showVideoInfo) {
      if (key == LogicalKeyboardKey.escape ||
          key == LogicalKeyboardKey.goBack ||
          key == LogicalKeyboardKey.browserBack) {
        // BACK consumed here (key path). If the platform ALSO fires a route pop
        // for the same press, byBack:true lets PopScope swallow it (Fix #10b).
        _closePlayerOverlays(byBack: true);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    // Play / pause — dedicated media keys are always instant (OK/center is
    // handled above so it can distinguish short-press from long-press).
    if (key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.mediaPlayPause ||
        key == LogicalKeyboardKey.mediaPlay ||
        key == LogicalKeyboardKey.mediaPause) {
      _settleSeekForManualToggle(); // la pausa explícita gana al seek pendiente
      _player.playOrPause();
      // Dedicated play/pause keys reveal the info bar (title + progress) too.
      _revealInfoBar();
      return KeyEventResult.handled;
    }

    // Channel up/down — live only (dedicated channel keys, or D-pad up/down
    // on a live stream). On VOD/series, D-pad up/down falls through to the
    // controls instead of switching titles.
    if (key == LogicalKeyboardKey.channelUp ||
        key == LogicalKeyboardKey.channelDown ||
        (isLive &&
            (key == LogicalKeyboardKey.arrowUp ||
                key == LogicalKeyboardKey.pageUp ||
                key == LogicalKeyboardKey.arrowDown ||
                key == LogicalKeyboardKey.pageDown))) {
      if (hasQueue) {
        final up = key == LogicalKeyboardKey.arrowUp ||
            key == LogicalKeyboardKey.channelUp ||
            key == LogicalKeyboardKey.pageUp;
        _changeChannel(up ? 1 : -1);
      }
      return KeyEventResult.handled;
    }

    // Seek ACELERADO (solo VOD; live ignora el seek). Ver _seekBy: acumula +
    // escala el paso y comprometa un único seek al soltar.
    if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.mediaFastForward ||
        key == LogicalKeyboardKey.mediaStepForward) {
      if (!isLive) _seekBy(true);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.mediaRewind ||
        key == LogicalKeyboardKey.mediaStepBackward) {
      if (!isLive) _seekBy(false);
      return KeyEventResult.handled;
    }

    // Mute / volume keys are handled by the system; let them through.
    return KeyEventResult.ignored;
  }

  Future<void> _loadFavoriteChannels() async {
    try {
      final favs = await FavoritesRepository().getLiveStreamFavorites();
      if (!mounted) return;
      setState(() {
        _favoriteChannelIds = favs.map((f) => f.streamId).toSet();
      });
    } catch (_) {
      // Non-fatal: without favourites the list just shows in queue order.
    }
  }

  Widget _buildChannelListOverlay(BuildContext context) {
    // Use the SAME queue the tap handler jumps into (PlayerState.queue ?? _queue),
    // so the reordered rows' queueIndex maps to the right channel.
    final items = PlayerState.queue ?? _queue!;
    final currentContent = PlayerState.currentContent;
    final screenWidth = MediaQuery.of(context).size.width;
    final panelWidth = (screenWidth / 3).clamp(200.0, 400.0);

    // Favourites first (display order only — zapping still follows the queue).
    final ordered = orderFavoritesFirst(items, _favoriteChannelIds);

    // Selected row = the current channel's position in the (reordered) list.
    // Resolve the current channel by identity first (robust to reordering);
    // fall back to the live-tracked index only when it's in range, so a
    // momentary queue desync can't autofocus the wrong channel.
    var currentQueueIndex = currentContent != null
        ? items.indexWhere((item) => item.id == currentContent.id)
        : -1;
    if (currentQueueIndex == -1 &&
        _currentItemIndex >= 0 &&
        _currentItemIndex < items.length) {
      currentQueueIndex = _currentItemIndex;
    }
    final di = ordered.indexWhere((o) => o.queueIndex == currentQueueIndex);
    final selectedIndex = di != -1 ? di : 0;

    // "Last channel" resolved by IDENTITY against the CURRENT queue, so a queue
    // change can't point it at the wrong channel — it just hides if absent.
    final prevIdx = _previousChannelKey != null
        ? items.indexWhere(
            (i) => PlayerLinks.recallKey(i) == _previousChannelKey)
        : -1;

    String overlayTitle = context.loc.select_channel;
    if (currentContent?.contentType == ContentType.vod) {
      overlayTitle = context.loc.movies;
    } else if (currentContent?.contentType == ContentType.series) {
      overlayTitle = context.loc.episodes;
    }

    return Positioned.fill(
      child: GestureDetector(
        onTap: () {
          setState(() {
            _showChannelList = false;
          });
        },
        child: Container(
          color: Colors.black.withOpacity(0.3),
          child: Align(
            alignment: Alignment.centerRight,
            child: GestureDetector(
              onTap: () {}, // Panel içine tıklanınca kapanmasın
              child: Container(
                width: panelWidth,
                height: double.infinity,
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.95),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.5),
                      blurRadius: 10,
                      spreadRadius: 2,
                    ),
                  ],
                ),
                child: Column(
                  children: [
                    // Header
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.8),
                        border: Border(
                          bottom: BorderSide(
                            color: Colors.grey[800]!,
                            width: 1,
                          ),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              overlayTitle,
                              style: const TextStyle(
                                fontSize: AppThemes.bodySize,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                          ),
                          Text(
                            '${selectedIndex + 1} / ${items.length}',
                            style: TextStyle(
                              fontSize: AppThemes.tenFoot(context, 12),
                              color: Colors.grey[400],
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            icon: const Icon(
                              Icons.close,
                              color: Colors.white,
                              size: 20,
                            ),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                            onPressed: () {
                              setState(() {
                                _showChannelList = false;
                              });
                            },
                          ),
                        ],
                      ),
                    ),
                    // "Last channel" quick-recall (reachable on any remote via
                    // this list, no dedicated key needed).
                    if (prevIdx != -1 && prevIdx != currentQueueIndex)
                      _buildLastChannelRow(
                        context,
                        items[prevIdx],
                        prevIdx,
                      ),
                    // Channel list
                    Expanded(
                      child: ListView.builder(
                        padding: const EdgeInsets.all(12),
                        itemCount: ordered.length,
                        itemBuilder: (context, index) {
                          final row = ordered[index];
                          final isSelected = index == selectedIndex;

                          // Pass the REAL queue index so a tap jumps to the
                          // right channel even though the list is reordered.
                          return _buildChannelListItem(
                            context,
                            row.item,
                            row.queueIndex,
                            isSelected,
                            row.isFavorite,
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLastChannelRow(
      BuildContext context, ContentItem item, int queueIndex) {
    return FocusHighlight(
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: () =>
            EventBus().emit('player_content_item_index_changed', queueIndex),
        child: Container(
          margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.06),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.white24, width: 1),
          ),
          child: Row(
            children: [
              const Icon(Icons.history, color: Colors.white70, size: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(context.loc.last_channel,
                        style: TextStyle(
                            fontSize: AppThemes.tenFoot(context, 11), color: Colors.white54)),
                    Text(item.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: AppThemes.tenFoot(context, 13),
                            color: Colors.white,
                            fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
              const Icon(Icons.replay, color: Colors.white54, size: 16),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildChannelListItem(
    BuildContext context,
    ContentItem item,
    int queueIndex,
    bool isSelected,
    bool isFavorite,
  ) {
    return FocusHighlight(
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
      autofocus: isSelected,
      onTap: () {
        // queueIndex is the REAL playlist position (the list may be reordered).
        EventBus().emit('player_content_item_index_changed', queueIndex);
      },
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: isSelected
              ? Theme.of(context).colorScheme.primaryContainer.withOpacity(0.3)
              : Colors.white.withOpacity(0.05),
          borderRadius: BorderRadius.circular(8),
          border: isSelected
              ? Border.all(
                  color: Theme.of(context).colorScheme.primary,
                  width: 2,
                )
              : Border.all(color: Colors.grey[800]!, width: 1),
        ),
        child: Row(
          children: [
            // Thumbnail
            if (item.imagePath.isNotEmpty)
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: Image.network(
                  item.imagePath,
                  width: 50,
                  height: 35,
                  fit: BoxFit.cover,
                  errorBuilder: (context, error, stackTrace) {
                    return Container(
                      width: 50,
                      height: 35,
                      color: Colors.grey[800],
                      child: const Icon(
                        Icons.image,
                        color: Colors.grey,
                        size: 20,
                      ),
                    );
                  },
                ),
              )
            else
              Container(
                width: 50,
                height: 35,
                decoration: BoxDecoration(
                  color: Colors.grey[800],
                  borderRadius: BorderRadius.circular(4),
                ),
                child: const Icon(
                  Icons.video_library,
                  color: Colors.grey,
                  size: 20,
                ),
              ),
            const SizedBox(width: 10),
            // Title and info
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    style: TextStyle(
                      fontSize: AppThemes.tenFoot(context, 13),
                      fontWeight: isSelected
                          ? FontWeight.bold
                          : FontWeight.normal,
                      color: Colors.white,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Icon(
                        _getContentTypeIcon(item.contentType),
                        size: 11,
                        color: Colors.grey[500],
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          _getContentTypeDisplayNameForItem(item.contentType),
                          style: TextStyle(
                            fontSize: AppThemes.tenFoot(context, 11),
                            color: Colors.grey[500],
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (isFavorite) ...[
              const Icon(Icons.star, color: Color(0xFFF2C14E), size: 16),
              const SizedBox(width: 6),
            ],
            if (isSelected)
              Icon(
                Icons.check_circle,
                color: Theme.of(context).colorScheme.primary,
                size: 20,
              ),
          ],
        ),
      ),
      ),
    );
  }

  IconData _getContentTypeIcon(ContentType contentType) {
    switch (contentType) {
      case ContentType.liveStream:
        return Icons.live_tv;
      case ContentType.vod:
        return Icons.movie;
      case ContentType.series:
        return Icons.tv;
    }
  }

  String _getContentTypeDisplayNameForItem(ContentType contentType) {
    // Null-safe: this can run during async init / for OS media metadata, before
    // (or without) a Localizations ancestor — never crash the player over a label.
    final loc = AppLocalizations.of(context);
    switch (contentType) {
      case ContentType.liveStream:
        return loc?.live_stream_content_type ?? 'Live';
      case ContentType.vod:
        return loc?.movie_content_type ?? 'Movie';
      case ContentType.series:
        return loc?.series_content_type ?? 'Series';
    }
  }

  String _getContentTypeDisplayName() {
    final loc = AppLocalizations.of(context);
    switch (widget.contentItem.contentType) {
      case ContentType.liveStream:
        return loc?.live_stream_content_type ?? 'Live';
      case ContentType.vod:
        return loc?.movie_content_type ?? 'Movie';
      case ContentType.series:
        return loc?.series_content_type ?? 'Series';
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.of(context).size;
    final isTablet = screenSize.shortestSide >= 600;
    final isLandscape = screenSize.width > screenSize.height;

    // Series ve LiveStream için tam ekran modu
    final isSeries = widget.contentItem.contentType == ContentType.series;
    final isLiveStream =
        widget.contentItem.contentType == ContentType.liveStream;
    final isVod = widget.contentItem.contentType == ContentType.vod;
    final isFullScreen = isSeries || isLiveStream || isVod;

    double calculateAspectRatio() {
      if (widget.aspectRatio != null) return widget.aspectRatio!;

      if (isTablet) {
        return isLandscape ? 21 / 9 : 16 / 9;
      }
      return 16 / 9;
    }

    double? calculateMaxHeight() {
      if (isTablet) {
        if (isLandscape) {
          return screenSize.height * 0.6;
        } else {
          return screenSize.height * 0.4;
        }
      }
      return null;
    }

    Widget playerWidget;

    if (isFullScreen) {
      // Series ve LiveStream için tam ekran
      playerWidget = SizedBox(
        width: double.infinity,
        height: double.infinity,
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            isLoading && !_providerSpeaks
                ? _buildLoadingIndicator(context)
                : _buildPlayerContent(),
            // Gate de casting por encima (también durante la carga), para poder
            // enviar a la TV sin esperar a que cargue el stream.
            _buildCastGate(context),
            // Pre-buffer: velocidad/buffer/estado (por encima de la carga).
            ValueListenableBuilder<int>(
              valueListenable: _bufferHudTick,
              builder: (_, __, ___) => _buildPreBuffer(context),
            ),
            // Atascado (VOD/serie que no arranca): repone el Reintentar.
            if (_stuckBuffering && !isLoading && !hasError && !_providerSpeaks)
              Positioned.fill(child: _buildStuckRetry(context)),
            // También sobre la pantalla de error: su «Reintentar» no puede
            // hacer nada hasta que el motor atienda.
            if (_engineLate > 0 || (_engineAsked && _engineWaits > 0))
              Positioned.fill(child: _buildEngineLate(context)),
          ],
        ),
      );
    } else {
      // Diğer içerikler için aspect ratio kullan
      playerWidget = AspectRatio(
        aspectRatio: calculateAspectRatio(),
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            isLoading && !_providerSpeaks
                ? _buildLoadingIndicator(context)
                : _buildPlayerContent(),
            // Gate de casting por encima (también durante la carga), para poder
            // enviar a la TV sin esperar a que cargue el stream.
            _buildCastGate(context),
            // Pre-buffer: velocidad/buffer/estado (por encima de la carga).
            ValueListenableBuilder<int>(
              valueListenable: _bufferHudTick,
              builder: (_, __, ___) => _buildPreBuffer(context),
            ),
            // Atascado (VOD/serie que no arranca): repone el Reintentar.
            if (_stuckBuffering && !isLoading && !hasError && !_providerSpeaks)
              Positioned.fill(child: _buildStuckRetry(context)),
            // También sobre la pantalla de error: su «Reintentar» no puede
            // hacer nada hasta que el motor atienda.
            if (_engineLate > 0 || (_engineAsked && _engineWaits > 0))
              Positioned.fill(child: _buildEngineLate(context)),
          ],
        ),
      );

      if (isTablet) {
        final maxHeight = calculateMaxHeight();
        if (maxHeight != null) {
          playerWidget = ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: playerWidget,
          );
        }
      }
    }

    return PlayerFocusGuard(
        child: PopScope(
      // While any overlay is open, Back closes it instead of leaving the player
      // — otherwise a root Overlay panel could be orphaned over the next screen.
      // And leaving the player (no overlay open) needs a CONFIRMING second BACK
      // within ~3s (Fix #10a): only once armed does canPop allow the pop.
      // El aviso de arranque fallido no tiene vídeo detrás: ATRÁS sale a la primera.
      // En TV nunca: al cerrar una capa, el eco de ruta de esa misma pulsación
      // saldría del vídeo. Decide el callback, y sale con UNA pulsación.
      canPop: _tvControls == null &&
          !_anyOverlayOpen &&
          // En TV, una pulsación también antes de que existan los controles.
          (_backExitArmed ||
              _preBufferTooSlow ||
              ResponsiveHelper.isTenFoot(context)),
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) {
          _exitHint?.close();
          _stopRetries();
          return _finish(PlayerEnd.closedByUser);
        }
        // Controles de TV: ATRÁS cierra primero su capa más alta. (Si la tecla
        // ya la cerró, este «atrás» de ruta es su eco y se descarta.)
        final tv = _tvControls;
        if (tv != null && !_anyOverlayOpen) {
          if (tv.consumeTrailingPop() || tv.handleBack()) return;
          if (tv.confirmExit()) _popPlayer();
          return;
        }
        // Priority: an open overlay eats BACK to close, never exits. THIS pop is
        // the close, so consume the one-shot flag too (no trailing pop follows a
        // pop we handled here → don't let it leak to the next BACK).
        if (_anyOverlayOpen) {
          _closePlayerOverlays();
          PlayerState.overlayClosedByBack = false;
          return;
        }
        // Fix #10b: an overlay (channel list / settings / info) may have JUST
        // closed on THIS same BACK via its own key handler (which set the flag),
        // while the platform ALSO delivered the route-level pop. Consume the
        // one-shot flag to swallow that trailing pop — do NOT leave the player.
        if (PlayerState.overlayClosedByBack) {
          PlayerState.overlayClosedByBack = false;
          return;
        }
        // No overlay: first BACK arms the exit + shows a brief hint; the second
        // BACK within the window flips canPop true and actually leaves.
        _armBackToExit();
      },
      child: Container(
        color: Colors.black,
        child: isFullScreen ? playerWidget : Column(children: [playerWidget]),
      ),
    ));
  }

  bool get _anyOverlayOpen =>
      _showChannelList ||
      PlayerState.showChannelList ||
      PlayerState.showVideoInfo ||
      PlayerState.showVideoSettings;

  /// Primer BACK para salir (Fix #10a): arma la salida y muestra un aviso breve;
  /// el segundo BACK dentro de la ventana (canPop pasa a true) sale de verdad. A
  /// los ~3s se desarma solo. No aplica cuando hay un overlay abierto (ese BACK
  /// lo cierra) — este método solo se llama sin overlays.
  void _armBackToExit() {
    if (_backExitArmed) return; // ya armado → el pop real ya está permitido
    // maybeOf (null-safe): si no hay Scaffold/Messenger en el árbol, NO se ve el
    // aviso, pero igual se arma la salida — así el usuario nunca queda atrapado
    // sin poder salir; el segundo BACK sale de todos modos (a lo sumo pierde la
    // pista visual). En la app real el player siempre vive bajo un Scaffold.
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    final hint = _exitHint = messenger?.showSnackBar(
      SnackBar(
        content: Text(context.loc.player_exit_press_back_again),
        duration: const Duration(seconds: 3),
        behavior: SnackBarBehavior.floating,
      ),
    );
    hint?.closed.then((_) {
      if (identical(_exitHint, hint)) _exitHint = null;
    });
    setState(() => _backExitArmed = true);
    _backExitTimer?.cancel();
    _backExitTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _backExitArmed = false);
    });
  }

  /// Close every player overlay (internal Stack panels + the button widgets'
  /// own root OverlayEntries via the EventBus toggles). [byBack] true when this
  /// close is driven by a BACK press whose trailing route pop must be swallowed
  /// (Fix #10b — covers the CHANNEL LIST too, which closes through here).
  void _closePlayerOverlays({bool byBack = false}) {
    if (byBack) PlayerState.overlayClosedByBack = true;
    if (mounted) {
      setState(() {
        _showChannelList = false;
        PlayerState.showChannelList = false;
        PlayerState.showVideoInfo = false;
        PlayerState.showVideoSettings = false;
      });
    }
    EventBus().emit('toggle_channel_list', false);
    EventBus().emit('toggle_video_info', false);
    EventBus().emit('toggle_video_settings', false);
  }

  /// La pantalla de error no lleva el nodo del mando. Un canal caído no puede
  /// cortar el zapping: CH▲/▼, los números y la lista siguen funcionando.
  Widget _withTvErrorKeys(Widget error) {
    final tv = _tvControls;
    if (tv == null) return error;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) => tv.handleKey(event),
      child: Stack(fit: StackFit.expand, children: [
        error,
        if (contentItem.contentType == ContentType.liveStream)
          TvPlayerControls(controller: tv),
      ]),
    );
  }

  Widget _buildPlayerContent() {
    if (hasError) {
      return _withTvErrorKeys(Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, color: Colors.red, size: 32),
            const SizedBox(height: 8),
            // Friendly, localized headline. The raw string is a libmpv
            // diagnostic ("Cannot seek in this stream", "Failed to open http://…")
            // — English, developer-facing and sometimes a leaked path/flag, so it
            // must never be the primary message a customer reads.
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                context.loc.playback_failed,
                style: TextStyle(
                    color: Colors.white,
                    fontSize: AppThemes.tenFoot(context, 14),
                    fontWeight: FontWeight.w600),
                textAlign: TextAlign.center,
              ),
            ),
            if (errorMessage.isNotEmpty) ...[
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  _errorDetail(context),
                  style: TextStyle(
                      color: Colors.white70,
                      fontSize: AppThemes.tenFoot(context, 14)),
                  textAlign: TextAlign.center,
                  maxLines: 6,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
            const SizedBox(height: 16),
            // `autofocus` no basta: no se lo quita a quien lo tuviera antes.
            TvOverlayActions(
              key: const ValueKey('player_error'),
              returnFocusTo: _remoteFocusNode,
              primary: (node) => ElevatedButton.icon(
                focusNode: node,
                autofocus: true,
                style: ResponsiveHelper.isTenFoot(context)
                    ? ElevatedButton.styleFrom(
                        backgroundColor: RensiColors.of(context).accentInk,
                        foregroundColor: RensiColors.of(context).onAccent,
                      )
                    : null,
                onPressed: _retryPlayback,
                icon: const Icon(Icons.refresh),
                label: Text(context.loc.try_again),
              ),
              secondary: _canLeaveTexture &&
                      errorMessage == context.loc.son_texture_blocked
                  ? OutlinedButton(
                      onPressed: _leaveTexture,
                      child: Text(context.loc.son_texture_leave))
                  : null,
            ),
            const SizedBox(height: 8),
          ],
        ),
      ));
    }

    final starved = _plane?.starved.value ?? false;
    return Focus(
      focusNode: _remoteFocusNode,
      autofocus: true,
      onKeyEvent: _handleRemoteKey,
      // El cambio de contenido por swipe vertical táctil se eliminó a propósito
      // (chocaba con el gesto del sistema para mostrar la barra de Android y con
      // el gesto de brillo/volumen de media_kit). La navegación por mando/teclado
      // sigue vía _handleRemoteKey → _changeChannel; el prompt "Siguiente
      // episodio" cubre el salto anticipado en móvil.
      child: Stack(
        children: [
          _buildVideo(context),

          if (widget.onFullscreen != null &&
              (Theme.of(context).platform == TargetPlatform.macOS ||
                  Theme.of(context).platform == TargetPlatform.windows ||
                  Theme.of(context).platform == TargetPlatform.linux))
            Positioned(
              top: 8,
              right: 8,
              child: IconButton(
                onPressed: widget.onFullscreen,
                icon: const Icon(
                  Icons.fullscreen,
                  color: Colors.white,
                  size: 24,
                ),
                style: IconButton.styleFrom(backgroundColor: Colors.black54),
              ),
            ),

          // Experimental DVR: record-while-watching a live channel (opt-in flag).
          // En TV, grabar está en las opciones del mando (OK › Más).
          if ((_canRecord || _recordBlocked) &&
              !ResponsiveHelper.isTenFoot(context) &&
              contentItem.contentType == ContentType.liveStream)
            ValueListenableBuilder<bool>(
              valueListenable: TouchChrome.locked,
              builder: (context, locked, button) =>
                  locked ? const SizedBox.shrink() : button!,
              child: Positioned(
                // En táctil, debajo de la flecha de volver y fuera de la muesca.
                top: ResponsiveHelper.isTenFoot(context)
                    ? 8
                    : MediaQuery.paddingOf(context).top + 72,
                left: 8 +
                    (ResponsiveHelper.isTenFoot(context)
                        ? 0
                        : MediaQuery.paddingOf(context).left),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                    key: const ValueKey('player_record_button'),
                    // Un canal que no se puede grabar: apagado, y al tocarlo
                    // dice por qué.
                    onPressed: _canRecord
                        ? _toggleRecording
                        : () => _tellRecording(context.loc.ret_rec_why_format),
                    tooltip: !_canRecord
                        ? '${context.loc.dvr_record}: '
                            '${context.loc.ret_rec_chip_off}'
                        : _recording
                            ? context.loc.dvr_stop
                            : context.loc.dvr_record,
                    // Diana de 48 dp.
                    constraints:
                        const BoxConstraints(minWidth: 48, minHeight: 48),
                    icon: Icon(
                      _recording
                          ? Icons.stop_circle
                          : Icons.fiber_manual_record,
                      color: !_canRecord
                          ? Colors.white38
                          : _recording
                              ? Colors.red
                              : Colors.white,
                      size: 24,
                    ),
                    style:
                        IconButton.styleFrom(backgroundColor: Colors.black54),
                  ),
                  if (_recording && DvrService.instance.since.value != null) ...[
                    const SizedBox(width: 8),
                    TvRecordingMark(
                      since: DvrService.instance.since.value!,
                      label: context.loc.ret_rec,
                      spoken: context.loc.ret_rec_sr_recording,
                    ),
                  ],
                ]),
              ),
            ),

          // Kanal listesi overlay - normal mod için
          if (_showChannelList && _queue != null && _queue!.length > 1)
            _buildChannelListOverlay(context),

          // TV remote reachability: the settings (audio/subtitle) and stream-info
          // panels normally live inside media_kit's touch control bar, which only
          // mounts on a tap — so on a remote-only Android TV they'd never register
          // their open/close listeners and the D-pad keys above would do nothing.
          // Mount them off-screen so those listeners are always live; the panels
          // themselves open into the root overlay.
          ExcludeFocus(
            child: Offstage(
              offstage: true,
              child: Material(
                type: MaterialType.transparency,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [VideoInfoWidget(), VideoSettingsWidget()],
                ),
              ),
            ),
          ),

          // Channel-number entry overlay (TV remote).
          ChannelNumberOverlay(buffer: _channelBuffer.buffer),

          // Rich pause panel (TV): title + synopsis + cast while paused. Not
          // wrapped in ExcludeFocus because it now hosts the focusable
          // "Siguiente episodio" button — but that button never autofocuses, so
          // the player keeps the D-pad by default and OK still reaches
          // _handleRemoteKey to resume; the ring only moves here on D-pad DOWN.
          // (The cast rail's InkWells are disabled in this panel — no onActorTap
          // — so nothing else can steal focus.) Hidden while another overlay
          // (channel list / settings / info) is open.
          if (_showPausePanel &&
              !_anyOverlayOpen &&
              contentItem.contentType != ContentType.liveStream)
            PauseInfoPanel(
              title: contentItem.name,
              contentType: contentItem.contentType,
              position: _player.state.position,
              duration: _player.state.duration,
              hasNext: _hasNextEpisode,
              onNext: _skipToNextEpisode,
              nextFocusNode: _nextEpisodeFocusNode,
              // Metadatos TMDb que envió el móvil (la TV no tiene clave). Null en
              // reproducción local → el panel cae a TmdbEnrichment como hoy.
              sentMeta: widget.castMeta,
            ),

          if (_waitCard || _providerNotice)
            Positioned.fill(child: _buildWaiting(context)),

          // Transient seek progress bar (D-pad ±10s feedback).
          _buildSeekOverlay(),

          // Controles de TV: transporte, opciones, selectores y avisos.
          if (_tvControls case final tv?)
            Positioned.fill(
              child: TvPlayerControls(
                controller: tv,
                pauseInfoBuilder: contentItem.contentType ==
                        ContentType.liveStream
                    ? null
                    : (_) => PauseInfoPanel(
                          title: contentItem.name,
                          contentType: contentItem.contentType,
                          position: _player.state.position,
                          duration: _player.state.duration,
                          sentMeta: widget.castMeta,
                        ),
              ),
            ),

          // Mid-play re-buffer indicator (Fix #5): a small informative overlay
          // when a stream that ALREADY started playing stalls to re-buffer —
          // distinct from the initial pre-buffer panel and from the
          // never-started stuck watchdog. Auto-hides when buffering clears.
          ValueListenableBuilder<int>(
            valueListenable: _bufferHudTick,
            builder: (context, __, ___) => PlayerBufferingIndicator(
              visible: !_providerSpeaks &&
                  (_waitingForData ||
                  starved ||
                  ((_lossTries > 0 ||
                          _vodRecovering ||
                          _vodFrozen ||
                          _relayWaiting ||
                          (_liveBuffer?.shown ?? false)) &&
                      _lossLabel(context.loc) != null)),
              bufferedSecs: _midPlayBufferedSecs,
              speedBps: _midPlaySpeedBps,
              label: _lossLabel(context.loc) ??
                  (starved
                      ? context.loc.prebuffer_stalled
                      : context.loc.prebuffer_preparing),
            ),
          ),

          // Transient TV hint: "Hold OK for audio & subtitles".
          _buildOkHintOverlay(context),

          // "Siguiente episodio" prompt (móvil): en los últimos ~30s de un
          // episodio de serie con un siguiente en la cola. NO auto-reproduce
          // (media_kit ya lo hace al EOF): es un salto anticipado manual, o —
          // si se está casteando— el envío del siguiente episodio a la TV.
          // Con la pantalla bloqueada no está, y sube con las barras táctiles.
          if (_showNextEpisodePrompt)
            ListenableBuilder(
              listenable: TouchChrome.changes,
              builder: (context, _) => TouchChrome.locked.value
                  ? const SizedBox.shrink()
                  : _buildNextEpisodePrompt(context),
            ),

        ],
      ),
    );
  }

  Widget _buildNextEpisodePrompt(BuildContext context) {
    return Positioned(
      right: 16,
      bottom: math.max(28, TouchChrome.bottom.value + 8),
      child: Material(
        color: Colors.black.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            InkWell(
              borderRadius:
                  const BorderRadius.horizontal(left: Radius.circular(10)),
              onTap: _onNextEpisodePromptPressed,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.skip_next, color: Colors.white, size: 22),
                    const SizedBox(width: 8),
                    NextEpisodePromptLabel(
                      next: _hasNextEpisode
                          ? _queue![_currentItemIndex + 1]
                          : null,
                      remaining:
                          _player.state.duration - _player.state.position,
                      speed: _player.state.rate,
                    ),
                  ],
                ),
              ),
            ),
            // Descartar el prompt para este episodio (no reaparece hasta el
            // siguiente cambio de episodio).
            InkWell(
              borderRadius:
                  const BorderRadius.horizontal(right: Radius.circular(10)),
              onTap: () {
                _nextEpisodePromptDismissed = true;
                if (mounted) setState(() => _showNextEpisodePrompt = false);
              },
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                child: Icon(Icons.close, color: Colors.white54, size: 18),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOkHintOverlay(BuildContext context) {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 28,
      child: IgnorePointer(
        child: AnimatedOpacity(
          opacity: _showOkHint && !_tvWantsBack ? 1 : 0,
          duration: const Duration(milliseconds: 250),
          child: Center(
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.86),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.white24),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.radio_button_checked,
                      color: Colors.white, size: 18),
                  const SizedBox(width: 10),
                  Flexible(
                      child: TvKeyText(
                    _tvControls == null
                        ? context.loc.hold_ok_for_options
                        : contentItem.contentType == ContentType.liveStream
                            ? context.loc.rep_hint_remote_live
                            : context.loc.rep_hint_remote,
                    style: TextStyle(
                        color: Colors.white,
                        // Same reason as movie_screen's poster title: a raw
                        // labelSize stayed at 14 on TV while the error message
                        // above it went 12 -> 16, leaving the remote hint
                        // smaller than the body it belongs to.
                        fontSize: AppThemes.tenFoot(context, AppThemes.labelSize),
                        fontWeight: FontWeight.w600),
                  )),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// --- Pure, testable helpers (top-level so tests can exercise them without a
// real Player). Extracted from the state for Fix #6 (seek ramp) and Fix #8
// (subtitles-off default). ---

@visibleForTesting
bool langMatchesPref(String? lang, String? title, String pref) {
  return languageMatches(lang, title, pref);
}

/// Dónde empezar, o null si es el principio. mpv trata un 0 como un salto más: en
/// un MKV va a buscar el índice al final del archivo y vuelve, dos conexiones de
/// más antes de la primera imagen.
@visibleForTesting
Duration? mediaStart(Duration? at) =>
    at == null || at <= Duration.zero ? null : at;

/// Resume anchor for reopening a stream (reconnect / stall watchdog / error
/// retry). Live restarts from the live edge (null → no `start:`). For VOD/series
/// prefer the player's live position; but a network drop can reset it to 0 right
/// after a history save nulled [pending] — so fall back to [lastGood] (the last
/// real position, never nulled) before giving up to zero (Fix #4).
@visibleForTesting
Duration? computeReopenStart({
  required bool isLive,
  required Duration livePos,
  Duration? lastGood,
  Duration? pending,
}) {
  if (isLive) return null;
  if (livePos > Duration.zero) return livePos;
  return lastGood ?? pending ?? Duration.zero;
}

/// Seek step by escalation LEVEL (0..N): starts fine (10s) and ramps gently to a
/// moderate cap (60s) — never to high minutes, so holding the arrow accelerates
/// controllably without racing past the end.
@visibleForTesting
Duration seekStepForLevel(int level) {
  switch (level) {
    case 0:
      return const Duration(seconds: 10);
    case 1:
      return const Duration(seconds: 30);
    default:
      return const Duration(seconds: 60);
  }
}

/// Whether the seek step should escalate one level. Throttled by TIME (not per
/// key event) so a fast KeyRepeat can't rocket the step to its cap: at most one
/// level per [every] of holding, capped at [maxLevel].
@visibleForTesting
bool shouldEscalateSeek({
  required int level,
  required DateTime? lastEscalation,
  required DateTime now,
  int maxLevel = 2,
  Duration every = const Duration(milliseconds: 750),
}) {
  if (level >= maxLevel) return false;
  return lastEscalation == null || now.difference(lastEscalation) >= every;
}

/// Small informative mid-play re-buffer indicator (Fix #5). A pill with a
/// spinner, a localized label ("Loading…") and the buffered seconds / download
/// speed — shown while a stream that already started stalls to re-buffer, so the
/// viewer sees progress instead of media_kit's bare circle. Stateless + public
/// so its visibility contract is unit-testable without a real Player.
class PlayerBufferingIndicator extends StatelessWidget {
  const PlayerBufferingIndicator({
    super.key,
    required this.visible,
    required this.label,
    this.bufferedSecs = 0,
    this.speedBps = 0,
  });

  final bool visible;
  final String label;
  final double bufferedSecs;
  final double speedBps;

  @override
  Widget build(BuildContext context) {
    if (!visible) return const SizedBox.shrink();
    final secs = bufferedLabel(bufferedSecs);
    final measured = [
      if (secs != null) '${secs}s',
      if (speedLabel(speedBps) case final speed?) speed,
    ];
    return Positioned(
      left: 0,
      right: 0,
      top: 24,
      child: IgnorePointer(
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white24),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Color(0xFFD2603A),
                  ),
                ),
                const SizedBox(width: 12),
                Flexible(
                  child: Text(
                    label,
                    style: RensiType.of(context)
                        .bodyLarge
                        .weight(600)
                        .copyWith(color: Colors.white),
                  ),
                ),
                if (measured.isNotEmpty) ...[
                  const SizedBox(width: 10),
                  Text(
                    measured.join(' · '),
                    style: RensiType.of(context)
                        .body
                        .copyWith(color: Colors.white70),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
