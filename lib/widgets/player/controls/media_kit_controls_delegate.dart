// Implementación real del contrato de controles sobre media_kit.
//
// Lee el `Player` directamente y da las órdenes por los mismos caminos que ya
// usaba el reproductor (EventBus para pistas, velocidad y cambio de elemento),
// de modo que historial, casting y preferencias siguen pasando por un sitio.
// Lo que solo sabe `PlayerWidget` entra como funciones.
import 'dart:async';

import 'package:drift/drift.dart' show BooleanExpressionOperators;
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState, Playlist;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/series.dart';
import 'package:rensi_iptv/repositories/favorites_repository.dart';
import 'package:rensi_iptv/repositories/iptv_repository.dart';
import 'package:rensi_iptv/repositories/prefs/cine_prefs.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/cinema/cinema_session.dart';
import 'package:rensi_iptv/services/cinema/engine_features.dart';
import 'package:rensi_iptv/services/epg_service.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/external_player_service.dart';
import 'package:rensi_iptv/services/mpv_properties.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/video_decoder_session.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/sleep_timer_service.dart';
import 'package:rensi_iptv/services/subtitles/opensubtitles_client.dart';
import 'package:rensi_iptv/services/subtitles/opensubtitles_credentials.dart';
import 'package:rensi_iptv/services/subtitles/subtitle_store.dart';
import 'package:rensi_iptv/services/subtitles/title_subtitles.dart';
import 'package:rensi_iptv/services/tmdb_cast_resolver.dart';
import 'package:rensi_iptv/utils/channel_order.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';
import 'package:rensi_iptv/utils/get_playlist_type.dart';
import 'package:rensi_iptv/utils/subtitle_configuration.dart';

import 'package:rensi_iptv/playback/timeshift/live_shift_host.dart';

import 'player_controls_delegate.dart';
import '../player_category_gate.dart';
import 'player_links.dart';
import 'track_labels.dart';

class MediaKitControlsDelegate implements PlayerControlsDelegate {
  MediaKitControlsDelegate({
    required this.player,
    required this.content,
    required this.queue,
    required this.queueIndex,
    required this.previousChannelKey,
    required this.isSeeking,
    required this.onSeek,
    required this.onReopen,
    required this.onExit,
    required this.onSubtitleStyleChanged,
    required this.currentPhase,
    required this.onStartNow,
    this.canRecord,
    this.recordBlocked,
    this.recordSaving,
    this.isRecording,
    this.onToggleRecording,
    this.recordingSince,
    this.shift,
    this.isCastReceiver = false,
  }) {
    _snapshot = ValueNotifier(_build());
    _subs.addAll([
      player.stream.playing.listen(_onPlaying),
      player.stream.buffering.listen((_) => _refresh()),
      player.stream.completed.listen((_) => _refresh()),
      player.stream.tracks.listen((_) => _refresh()),
      player.stream.track.listen((_) {
        unawaited(_resolveAudio());
        _refresh();
      }),
      player.stream.rate.listen((_) => _refresh()),
      player.stream.width.listen((_) {
        unawaited(_resolveFps());
        _refresh();
      }),
      player.stream.height.listen((_) => _refresh()),
      player.stream.position.listen((_) => _refreshProgress()),
      player.stream.duration.listen((_) => _refreshProgress()),
      player.stream.buffer.listen((_) => _refreshProgress()),
      EventBus().on<ContentItem>('player_content_item').listen((_) => _refresh()),
      EventBus().on<dynamic>('favorites_changed').listen((_) => _loadFavorites()),
    ]);
    SleepTimerService.instance.remaining.addListener(_refresh);
    PlayerState.videoFit.addListener(_refresh);
    PlayerState.liveAudioOff.addListener(_refresh);
    _cinemaValues.addListener(_refresh);
    OpenSubtitlesCredentials.revision.addListener(_loadOnline);
    unawaited(_loadOnline());
    unawaited(_loadSettings());
    unawaited(_loadFavorites());
  }

  final Player player;
  final ContentItem Function() content;
  final List<ContentItem>? Function() queue;

  /// Índice que lleva el reproductor; solo se usa si el elemento actual no se
  /// encuentra por identidad (en directo el reproductor arranca en 0 aunque el
  /// canal sea otro).
  final int Function() queueIndex;
  final String? Function() previousChannelKey;

  /// Hay un salto aplicándose: su `playing=false` pasajero no es una pausa.
  final bool Function() isSeeking;
  final void Function(Duration) onSeek;
  final VoidCallback onReopen;
  final VoidCallback onExit;
  final VoidCallback onSubtitleStyleChanged;
  final PlayerPhase Function() currentPhase;
  final VoidCallback onStartNow;
  final bool Function()? canRecord;
  final bool Function()? recordBlocked;
  final bool Function()? recordSaving;
  final bool Function()? isRecording;
  final VoidCallback? onToggleRecording;
  final DateTime? Function()? recordingSince;

  /// Retroceso en directo del canal abierto; null si el reproductor no lo lleva.
  final LiveShiftHost? shift;
  final bool isCastReceiver;

  /// Retrasos, modo noche y diálogos: los guarda y aplica esta sesión. Null si el
  /// reproductor no la creó (pruebas): entonces los retrasos no se recuerdan.
  final CinemaSession? _cinema = CinemaSession.current;
  late final Listenable _cinemaValues = Listenable.merge([
    _cinema?.audio.delayMs,
    _cinema?.audio.night,
    _cinema?.audio.dialogue,
    _cinema?.subtitleDelayMs,
  ]);

  late final ValueNotifier<PlayerSnapshot> _snapshot;
  final ValueNotifier<PlayerProgress> _progress =
      ValueNotifier(const PlayerProgress());
  final ValueNotifier<PlayerControlsSettings> _settings =
      ValueNotifier(const PlayerControlsSettings());
  final List<StreamSubscription<dynamic>> _subs = [];

  bool _disposed = false;
  bool _everPlayed = false;
  bool _paused = false;
  Timer? _pauseTimer;
  Timer? _seekSettleTimer;
  bool _incognito = false;
  Duration _audioDelay = Duration.zero;
  Duration _subtitleDelay = Duration.zero;
  double _subtitleSize = 32;
  int _subtitlePosition = 0;
  int _subtitleOutline = 0;
  String? _resolvedAudioId;
  double? _fps;
  OpenSubtitlesClient? _subtitlesClient;
  OnlineSubtitles? _online;
  Set<String> _favorites = {};

  // Índice de cola y datos de episodio, calculados una vez por elemento/serie.
  List<ContentItem>? _indexedQueue;
  Map<String, int> _indexById = const {};
  Map<String, int> _indexByRecall = const {};
  Map<(String?, String), int> _indexByKey = const {};
  Map<int, int> _indexByNumber = const {};
  int _queueRevision = 0;
  List<PlayerQueueEntry>? _entries;
  String? _seriesLoaded;
  SeriesStream? _series;
  Map<String, EpisodesData> _episodes = const {};

  static IptvRepository? _epgRepository;
  static EpgService? _epg;

  /// Esta sesión no debe escribir historial.
  bool get incognito => _incognito;

  @override
  ValueListenable<PlayerSnapshot> get snapshot => _snapshot;
  @override
  ValueListenable<PlayerProgress> get progress => _progress;
  @override
  ValueListenable<PlayerControlsSettings> get settings => _settings;
  static final ValueNotifier<LiveShift?> _noShift = ValueNotifier(null);
  @override
  ValueListenable<LiveShift?> get liveShift => shift?.state ?? _noShift;
  @override
  bool get liveShiftEnabled => shift?.enabled ?? false;

  @override
  void shiftTo(Duration behind) => unawaited(shift?.seekBehind(behind));

  /// Algo cambió en `PlayerWidget` que no llega por un stream del motor.
  void refresh() => _refresh();

  void dispose() {
    _disposed = true;
    PlayerState.incognito.value = false;
    _pauseTimer?.cancel();
    _seekSettleTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    SleepTimerService.instance.remaining.removeListener(_refresh);
    PlayerState.videoFit.removeListener(_refresh);
    PlayerState.liveAudioOff.removeListener(_refresh);
    _cinemaValues.removeListener(_refresh);
    OpenSubtitlesCredentials.revision.removeListener(_loadOnline);
    _subtitlesClient?.close();
    _snapshot.dispose();
    _progress.dispose();
    _settings.dispose();
  }

  @override
  PlayerPhase get phase => currentPhase();

  // --- Estado -----------------------------------------------------------------

  void _onPlaying(bool playing) {
    if (playing) {
      _everPlayed = true;
      _pauseTimer?.cancel();
      _paused = false;
      _refresh();
      return;
    }
    // Al abrir un canal o pasar de episodio el motor anuncia un «parado» de un
    // instante. Solo es pausa si se sostiene (las propias se marcan en pause()).
    _pauseTimer?.cancel();
    _pauseTimer = Timer(const Duration(milliseconds: 500), _settlePause);
  }

  void _settlePause() {
    if (_disposed) return;
    if (isSeeking()) {
      _pauseTimer = Timer(const Duration(milliseconds: 500), _settlePause);
      return;
    }
    _paused = _everPlayed && !player.state.playing && !player.state.completed;
    _refresh();
  }

  void _refresh() {
    if (_disposed) return;
    unawaited(_loadSeries());
    _snapshot.value = _build();
  }

  void _refreshProgress() {
    if (_disposed) return;
    final s = player.state;
    final old = _progress.value;
    // El motor informa varias veces por segundo; en pantalla solo se ven
    // segundos.
    if (old.position.inSeconds == s.position.inSeconds &&
        old.duration == s.duration &&
        (old.buffered - s.buffer).abs() < const Duration(seconds: 1)) {
      return;
    }
    _progress.value = PlayerProgress(
        position: s.position, duration: s.duration, buffered: s.buffer);
  }

  PlayerSnapshot _build() {
    final item = content();
    final s = player.state;
    final kind = switch (item.contentType) {
      ContentType.liveStream => PlayerContentKind.live,
      ContentType.series => PlayerContentKind.episode,
      ContentType.vod => PlayerContentKind.movie,
    };
    final q = queue();
    final index = _indexOf(item, q);
    final live = kind == PlayerContentKind.live;
    final ep = kind == PlayerContentKind.episode ? _episodeOf(item) : null;
    final prevKey = live ? previousChannelKey() : null;
    final hasNext = kind == PlayerContentKind.episode &&
        q != null &&
        index >= 0 &&
        index < q.length - 1;
    final hasPlaylist = AppState.currentPlaylist != null && !isCastReceiver;
    return PlayerSnapshot(
      kind: kind,
      itemId: item.id,
      title: ep == null
          ? item.name
          : ep.series.isNotEmpty
              ? ep.series
              : item.name,
      episodeTitle: ep == null || ep.series.isEmpty ? '' : ep.title,
      season: ep?.season,
      episode: ep?.episode,
      imageUrl: item.imagePath,
      paused: _paused,
      buffering: s.buffering,
      completed: s.completed,
      audioTracks: [for (final t in s.tracks.audio) _audio(t)],
      subtitleTracks: [
        for (final t in s.tracks.subtitle)
          PlayerTrack(
              id: t.id, title: t.title, language: t.language, codec: t.codec),
      ],
      videoTracks: [
        for (final t in s.tracks.video)
          PlayerTrack(
            id: t.id,
            title: t.title,
            codec: t.codec,
            width: t.w,
            height: t.h,
            fps: t.fps,
            bitrate: t.bitrate,
          ),
      ],
      audioTrackId: PlayerState.liveAudioOff.value
          ? PlayerTrack.offId
          : s.track.audio.id,
      resolvedAudioId: _resolvedAudioId,
      subtitleTrackId: s.track.subtitle.id,
      videoTrackId: s.track.video.id,
      videoWidth: s.width,
      videoHeight: s.height,
      videoFps: _fps,
      speed: s.rate,
      fit: switch (PlayerState.videoFit.value) {
        BoxFit.cover => PlayerFit.cover,
        BoxFit.fill => PlayerFit.fill,
        _ => PlayerFit.contain,
      },
      audioDelay: switch (_cinema) {
        final c? => Duration(milliseconds: c.audio.delayMs.value),
        null => _audioDelay,
      },
      subtitleDelay: switch (_cinema) {
        final c? => Duration(milliseconds: c.subtitleDelayMs.value),
        null => _subtitleDelay,
      },
      subtitleSize: _subtitleSize,
      subtitlePosition: _subtitlePosition,
      subtitleOutline: _subtitleOutline,
      nightMode: _cinema?.audio.night.value,
      dialogueBoost: _cinema?.audio.dialogue.value,
      queueLength: q?.length ?? 0,
      queueIndex: index < 0 ? 0 : index,
      queueRevision: _queueRevision,
      previousChannelIndex: prevKey == null ? null : _indexByRecall[prevKey],
      nextEntry: hasNext ? queueEntryAt(index + 1) : null,
      isFavorite: _favorites.contains(
          kind == PlayerContentKind.episode ? _series?.seriesId : item.id),
      // De un episodio se guarda su serie: «Mi lista» no tiene episodios sueltos.
      canFavorite: hasPlaylist &&
          (kind != PlayerContentKind.episode || _series != null),
      sleepRemaining: SleepTimerService.instance.remaining.value,
      canRecord: canRecord?.call() ?? false,
      recordBlocked: recordBlocked?.call() ?? false,
      recordSaving: recordSaving?.call() ?? false,
      recording: isRecording?.call() ?? false,
      recordingSince: recordingSince?.call(),
      incognito: _incognito,
      canOpenExternal: ExternalPlayerService.isSupported,
      canExitAtEnd: !isCastReceiver,
      seriesId: kind == PlayerContentKind.episode ? _seriesIdOf(item) : null,
    );
  }

  static PlayerTrack _audio(AudioTrack t) => PlayerTrack(
        id: t.id,
        title: t.title,
        language: t.language,
        codec: t.codec,
        channels: t.channelscount ?? t.audiochannels,
        bitrate: t.bitrate,
      );

  // --- Cola ---------------------------------------------------------------------

  int _indexOf(ContentItem item, List<ContentItem>? q) {
    if (q == null || q.isEmpty) return -1;
    if (!identical(q, _indexedQueue)) {
      _indexedQueue = q;
      _indexById = {for (var i = q.length - 1; i >= 0; i--) q[i].id: i};
      _indexByRecall = {
        for (var i = q.length - 1; i >= 0; i--)
          PlayerLinks.recallKey(q[i]): i,
      };
      _indexByKey = {
        for (var i = q.length - 1; i >= 0; i--) PlayerLinks.keyOf(q[i]): i,
      };
      final number = PlayerLinks.channelNumber;
      _indexByNumber = {
        if (number != null)
          for (var i = q.length - 1; i >= 0; i--)
            if (number(q[i]) case final n? when n > 0) n: i,
      };
      _staleEntries();
    }
    final own = _indexByKey[PlayerLinks.keyOf(item)] ?? _indexById[item.id];
    if (own != null) return own;
    final i = queueIndex();
    return i >= 0 && i < q.length ? i : -1;
  }

  void _staleEntries() {
    _entries = null;
    _queueRevision++;
  }

  @override
  bool showsQueueIndex(int queueIndex) {
    final q = queue();
    return q == null ||
        queueIndex < 0 ||
        queueIndex >= q.length ||
        PlayerCategoryGate.shows(q[queueIndex]);
  }

  @override
  int? queueIndexOfNumber(int n) {
    final i = _indexOfNumber(n);
    return i != null && showsQueueIndex(i) ? i : null;
  }

  int? _indexOfNumber(int n) {
    final q = queue();
    if (q == null) return null;
    _indexOf(content(), q);
    final own = _indexByNumber[n];
    if (own != null) return own;
    if (n < 1 || n > q.length) return null;
    // Por posición, salvo que ese puesto lo ocupe un canal con otro número.
    final real = PlayerLinks.channelNumber?.call(q[n - 1]) ?? 0;
    return real > 0 ? null : n - 1;
  }

  String? _seriesIdOf(ContentItem item) =>
      item.seriesStream?.seriesId ?? item.seriesId ?? _episodes[item.id]?.seriesId;

  ({String series, int? season, int? episode, String title}) _episodeOf(
      ContentItem item) {
    final parsed = parseEpisodeName(item.name);
    final row = _episodes[item.id];
    return (
      series: _series?.name ?? item.seriesStream?.name ?? parsed.series,
      season: row?.season ?? parsed.season ?? item.season,
      episode: row?.episodeNum ?? parsed.episode,
      title: parsed.title,
    );
  }

  /// Nombre de la serie y numeración de todos sus episodios, una sola vez.
  Future<void> _loadSeries() async {
    final item = content();
    final playlistId = AppState.currentPlaylist?.id;
    if (item.contentType != ContentType.series ||
        playlistId == null ||
        isCastReceiver ||
        !isXtreamCode) {
      return;
    }
    if (_episodes.containsKey(item.id) || _seriesLoaded == item.id) return;
    _seriesLoaded = item.id;
    try {
      final db = getIt<AppDatabase>();
      final seriesId = item.seriesId ??
          (await db.findEpisodesById(item.id, playlistId))?.seriesId;
      if (seriesId == null) return;
      final rows = await (db.select(db.episodes)
            ..where((e) =>
                e.playlistId.equals(playlistId) & e.seriesId.equals(seriesId)))
          .get();
      final series = await (db.select(db.seriesStreams)
            ..where((x) =>
                x.playlistId.equals(playlistId) & x.seriesId.equals(seriesId))
            ..limit(1))
          .getSingleOrNull();
      _episodes = {for (final r in rows) r.episodeId: r};
      _series = series == null ? null : SeriesStream.fromDriftSeriesStream(series);
      _staleEntries();
      if (!_disposed) _snapshot.value = _build();
    } catch (e) {
      // Sin catálogo la barra muestra el nombre tal como vino.
      debugPrint('controles: datos de serie no disponibles: ${scrubCredentials(e)}');
    }
  }

  PlayerQueueEntry _entry(ContentItem item, int index) {
    if (item.contentType != ContentType.series) {
      return PlayerQueueEntry(
        index: index,
        title: item.name,
        imageUrl: item.imagePath,
        isFavorite: _favorites.contains(item.id),
        number: switch (PlayerLinks.channelNumber?.call(item)) {
          final n? when n > 0 => n,
          _ => null,
        },
      );
    }
    final ep = _episodeOf(item);
    return PlayerQueueEntry(
      index: index,
      title: ep.title,
      imageUrl: item.imagePath,
      season: ep.season,
      episode: ep.episode,
      duration: _durationOf(item),
    );
  }

  /// Lo que dura un episodio según el catálogo ya cargado; null si no consta.
  Duration? _durationOf(ContentItem item) {
    final secs = _episodes[item.id]?.durationSecs ?? 0;
    if (secs > 0) return Duration(seconds: secs);
    final own = item.duration;
    return own != null && own > Duration.zero ? own : null;
  }

  @override
  List<PlayerQueueEntry> queueEntries() {
    final q = queue() ?? const <ContentItem>[];
    _indexOf(content(), q);
    return _entries ??= content().contentType == ContentType.liveStream
        ? [
            for (final o in orderFavoritesFirst(q, _favorites))
              if (PlayerCategoryGate.shows(o.item)) _entry(o.item, o.queueIndex),
          ]
        : [for (var i = 0; i < q.length; i++) _entry(q[i], i)];
  }

  @override
  PlayerQueueEntry? queueEntryAt(int queueIndex) {
    final q = queue();
    if (q == null || queueIndex < 0 || queueIndex >= q.length) return null;
    return _entry(q[queueIndex], queueIndex);
  }

  // --- Guía ----------------------------------------------------------------------

  @override
  Future<List<PlayerProgramme>> programmesFor(int queueIndex,
      {bool Function()? wanted}) async {
    final q = queue();
    final item = q != null && queueIndex >= 0 && queueIndex < q.length
        ? q[queueIndex]
        : content();
    return programmesOf(item, wanted: wanted);
  }

  /// La guía de [item] desde ahora (también sin controles de TV: el
  /// reproductor táctil la usa para poner nombre a una grabación).
  static Future<List<PlayerProgramme>> programmesOf(ContentItem item,
      {bool Function()? wanted}) async {
    // Primero la guía completa (XMLTV) si está cargada: no cuesta red.
    final channelId = item.liveStream?.epgChannelId ?? item.m3uItem?.tvgId ?? '';
    final playlistId = AppState.currentPlaylist?.id;
    if (channelId.isNotEmpty && playlistId != null) {
      try {
        final now = DateTime.now();
        final rows = await getIt<AppDatabase>().getEpgForChannel(
            channelId, playlistId,
            from: now, to: now.add(const Duration(hours: 8)));
        if (rows.isNotEmpty) {
          return [
            for (final r in rows)
              PlayerProgramme(
                  title: r.title,
                  start: r.start,
                  end: r.stop,
                  description: r.description ?? ''),
          ];
        }
      } catch (_) {/* sin guía local: se pregunta al panel */}
    }
    final repo = AppState.xtreamCodeRepository;
    if (repo == null || !isXtreamCode) return const [];
    if (!identical(repo, _epgRepository)) {
      _epgRepository = repo;
      _epg = EpgService(repo.getShortEpg);
    }
    return [
      for (final e in await _epg!.entriesFor(item.id, wanted: wanted))
        PlayerProgramme(
            title: e.title, start: e.start, end: e.end, description: e.description),
    ];
  }

  // --- Datos técnicos --------------------------------------------------------------

  Future<String?> _prop(String name) async {
    if (_disposed) return null;
    try {
      final v = await MpvProperties.read(player, name);
      return v.isEmpty ? null : v;
    } catch (_) {
      return null;
    }
  }

  Future<void> _set(String name, String value) async {
    if (_disposed) return;
    try {
      await MpvProperties.write(player, name, value);
    } catch (e) {
      debugPrint('controles: $name=$value no aplicado: ${scrubCredentials(e)}');
    }
  }

  /// La pista no siempre trae los fotogramas por segundo (nunca en directo).
  Future<void> _resolveFps() async {
    final fps = double.tryParse(await _prop('container-fps') ?? '');
    if (_disposed || fps == _fps) return;
    _fps = fps;
    _refresh();
  }

  Future<void> _resolveAudio() async {
    // Con «auto», `aid` devuelve el número de la pista que eligió el motor.
    final id = await _prop('aid');
    if (_disposed || id == _resolvedAudioId) return;
    _resolvedAudioId = id;
    _refresh();
  }

  @override
  Future<PlayerStreamInfo> streamInfo() async {
    final s = player.state;
    Future<int?> integer(String p) async => switch (await _prop(p)) {
          final v? => double.tryParse(v)?.round(),
          null => null,
        };
    Future<double?> number(String p) async => switch (await _prop(p)) {
          final v? => double.tryParse(v),
          null => null,
        };
    final video = await _prop('video-format');
    final audio = await _prop('audio-codec-name');
    return PlayerStreamInfo(
      width: s.width ?? await integer('width'),
      height: s.height ?? await integer('height'),
      fps: await number('estimated-vf-fps') ?? await number('container-fps'),
      videoCodec: video,
      videoBitrate: await integer('video-bitrate'),
      decoder: await _prop('hwdec-current') ?? (video == null ? null : 'no'),
      videoOutput: await _prop('current-vo'),
      droppedFrames: await integer('frame-drop-count'),
      audioCodec: audio,
      audioChannels: await integer('audio-params/channel-count'),
      sampleRate: await integer('audio-params/samplerate'),
      audioBitrate: await integer('audio-bitrate'),
      bufferSeconds: await number('demuxer-cache-duration'),
      downloadBytesPerSecond: await integer('cache-speed'),
      container: await _prop('file-format'),
    );
  }

  // --- Órdenes ------------------------------------------------------------------------

  @override
  void play() {
    _pauseTimer?.cancel();
    _paused = false;
    unawaited(player.play());
    _refresh();
  }

  @override
  void pause() {
    _pauseTimer?.cancel();
    _everPlayed = true; // a propósito: es una pausa aunque aún no arrancara
    _paused = true;
    unawaited(player.pause());
    _refresh();
  }

  @override
  void seekTo(Duration position) {
    onSeek(position);
    // Al acabar la gracia del salto, comprobar si quedó en pausa de verdad.
    _seekSettleTimer?.cancel();
    _seekSettleTimer = Timer(const Duration(milliseconds: 1500), () {
      if (!_disposed && !player.state.playing && !_paused) _settlePause();
    });
  }

  @override
  void playQueueIndex(int queueIndex) {
    _pauseTimer?.cancel();
    _paused = false;
    EventBus().emit('player_content_item_index_changed', queueIndex);
  }

  @override
  void startNow() => onStartNow();

  @override
  void goLive() {
    _pauseTimer?.cancel();
    final wasPaused = _paused;
    _paused = false;
    final kept = shift?.state.value;
    // En memoria, un canal que estuvo parado dejó de recibir: lo guardado ya
    // no llega al directo y hay que reabrir, como sin retroceso.
    if (kept != null && !(kept.inMemory && wasPaused)) {
      // Lo guardado sigue ahí: basta con saltar al borde.
      unawaited(shift!.goLive());
      return _refresh();
    }
    onReopen();
    _refresh();
  }

  @override
  void setAutoAdvance(bool enabled) =>
      // `always` deja el motor parado al final de CADA archivo; `yes` (lo que
      // fija media_kit) solo al final de la lista.
      unawaited(_set('keep-open', enabled ? 'yes' : 'always'));

  @override
  void selectAudio(String trackId) {
    for (final t in player.state.tracks.audio) {
      if (t.id == trackId) return EventBus().emit('audio_track_changed', t);
    }
    EventBus().emit('audio_track_changed', AudioTrack.auto());
  }

  @override
  void selectSubtitle(String trackId) {
    for (final t in player.state.tracks.subtitle) {
      if (t.id == trackId) return EventBus().emit('subtitle_track_changed', t);
    }
    EventBus().emit('subtitle_track_changed', SubtitleTrack.no());
  }

  @override
  void selectVideo(String trackId) {
    for (final t in player.state.tracks.video) {
      if (t.id == trackId) return EventBus().emit('video_track_changed', t);
    }
  }

  @override
  void loadSubtitleUrl(String url) =>
      EventBus().emit('load_external_subtitle_uri', url);

  @override
  void loadSubtitleData(String data) =>
      EventBus().emit('load_external_subtitle_data', data);

  @override
  void setSpeed(double speed) => EventBus().emit('playback_speed_changed', speed);

  @override
  void setFit(PlayerFit fit) {
    final box = switch (fit) {
      PlayerFit.contain => BoxFit.contain,
      PlayerFit.cover => BoxFit.cover,
      PlayerFit.fill => BoxFit.fill,
    };
    PlayerState.videoFit.value = box;
    unawaited(UserPreferences.setVideoFit(PlayerState.videoFitToString(box)));
  }

  static String _seconds(Duration d) => (d.inMilliseconds / 1000).toStringAsFixed(3);

  @override
  void setAudioDelay(Duration delay) {
    if (_cinema case final c?) {
      unawaited(c.audio.setDelay(delay.inMilliseconds));
      return;
    }
    _audioDelay = delay;
    unawaited(_set('audio-delay', _seconds(delay)));
    _refresh();
  }

  @override
  void setSubtitleDelay(Duration delay) {
    if (_cinema case final c?) {
      unawaited(c.setSubtitleDelay(delay.inMilliseconds));
      return;
    }
    _subtitleDelay = delay;
    unawaited(_set('sub-delay', _seconds(delay)));
    _refresh();
  }

  @override
  void setSubtitleSize(double size) {
    _subtitleSize = size;
    _saveStyle(UserPreferences.setSubtitleFontSize(size));
  }

  @override
  void setSubtitlePosition(int percent) {
    _subtitlePosition = percent;
    _saveStyle(subtitlePositionPref.write(percent));
  }

  @override
  void setSubtitleOutline(int level) {
    _subtitleOutline = level;
    _saveStyle(subtitleOutlinePref.write(level));
  }

  void _saveStyle(Future<void> saved) {
    _refresh();
    unawaited(() async {
      await saved;
      PlayerState.subtitleConfiguration = await getSubtitleConfiguration();
      if (!_disposed) onSubtitleStyleChanged();
    }());
  }

  @override
  bool canShowSubtitle(PlayerTrack track) =>
      EngineFeatures.current.canShowSubtitle(track.codec);

  @override
  void setNightMode(bool on) => unawaited(_cinema?.audio.setNight(on));

  @override
  void setDialogueBoost(int level) =>
      unawaited(_cinema?.audio.setDialogue(level));

  @override
  void toggleFavorite() {
    // `favorites_changed` refresca la marca.
    final item = content();
    final series = _series;
    if (item.contentType == ContentType.series && series == null) return;
    final target = item.contentType == ContentType.series
        ? ContentItem(series!.seriesId, series.name, series.cover ?? '',
            ContentType.series,
            seriesStream: series)
        : item;
    unawaited(FavoritesRepository().toggleFavorite(target).then((_) {},
        onError: (Object e) =>
            debugPrint('controles: favorito no guardado: ${scrubCredentials(e)}')));
  }

  @override
  void toggleRecording() => onToggleRecording?.call();

  @override
  void setIncognito(bool value) {
    _incognito = value;
    PlayerState.incognito.value = value;
    _refresh();
  }

  @override
  void setSleepTimer(Duration? duration) => duration == null
      ? SleepTimerService.instance.cancel()
      : SleepTimerService.instance.start(duration);

  @override
  void openExternal() {
    final item = content();
    pause();
    unawaited(ExternalPlayerService.open(item.url, title: item.name).catchError(
        (Object e) => debugPrint(
            'controles: reproductor externo no disponible: ${scrubCredentials(e)}')));
  }

  @override
  bool get canGoTo => PlayerLinks.openSection != null && !isCastReceiver;

  @override
  void goTo(PlayerDestination destination) {
    final open = PlayerLinks.openSection;
    if (open == null) return;
    onExit(); // guarda la posición al desmontarse
    open(destination);
  }

  @override
  bool get canTryVideoMode => VideoDecoderSession.current != null;

  @override
  Future<bool> tryNextVideoMode() async =>
      await VideoDecoderSession.current?.tryNextMode() ?? false;

  @override
  OnlineSubtitles? get onlineSubtitles =>
      content().contentType == ContentType.liveStream ? null : _online;

  Future<void> _loadOnline() async {
    ({String key, Uri? base})? access;
    var version = '';
    try {
      access = await OpenSubtitlesCredentials.resolve();
      if (access != null) version = (await PackageInfo.fromPlatform()).version;
    } catch (e) {
      // Almacén seguro ilegible: la búsqueda en línea queda oculta.
      debugPrint('controles: subtítulos en línea no disponibles: ${scrubCredentials(e)}');
      access = null;
    }
    if (_disposed) return;
    _subtitlesClient?.close();
    _subtitlesClient = null;
    _online = null;
    if (access != null) {
      final client = _subtitlesClient = OpenSubtitlesClient(
          apiKey: access.key,
          userAgent: 'RensiIPTV v$version',
          base: access.base);
      _online = TitleSubtitles(
          client: client,
          store: SubtitleStore(),
          query: _subtitleQuery,
          languages: _subtitleLanguages);
    }
    _refresh();
  }

  SubtitleQuery? _subtitleQuery() {
    final item = content();
    if (item.contentType == ContentType.liveStream) return null;
    if (item.contentType == ContentType.vod) {
      return SubtitleQuery(
          title: TmdbCastResolver.cleanTitle(item.name), tmdbId: item.tmdbId);
    }
    final ep = _episodeOf(item);
    return SubtitleQuery(
      title: TmdbCastResolver.cleanTitle(
          ep.series.isEmpty ? item.name : ep.series),
      tmdbId: _series?.tmdbId ?? item.tmdbId,
      season: ep.season,
      episode: ep.episode,
      isEpisode: true,
    );
  }

  /// Primero el idioma de subtítulos elegido, luego el de la app y el inglés.
  Future<List<String>> _subtitleLanguages() async => {
        ...openSubtitlesLanguages(await UserPreferences.getSubtitleTrack()),
        ...openSubtitlesLanguages(await subtitleSecondPref.read()),
        ...openSubtitlesLanguages(await UserPreferences.getLocale() ??
            PlatformDispatcher.instance.locale.toLanguageTag()),
        'en',
      }.toList();

  @override
  void exit() => onExit();

  // --- Preferencias -----------------------------------------------------------------

  Future<void> _loadSettings() async {
    final size = await UserPreferences.getSubtitleFontSize();
    final position = await subtitlePositionPref.read();
    final outline = await subtitleOutlinePref.read();
    final value = PlayerControlsSettings(
      menuDuration: PlayerMenuDuration.values.asNameMap()[
              await UserPreferences.getPlayerMenuDuration()] ??
          PlayerMenuDuration.normal,
      autoplayNext: await UserPreferences.getAutoplayNext(),
      nextCardSeconds: await UserPreferences.getNextEpisodeCardSeconds(),
      stillThere: await UserPreferences.getStillThereEnabled(),
      zapInvert: await UserPreferences.getZapInvert(),
      skipIntroBySeries: await UserPreferences.getSkipIntroBySeries(),
      confirmExit: await UserPreferences.getPlayerExitConfirm(),
      longPressMs: await UserPreferences.getLongPressMs(),
      seekStep: Duration(seconds: await UserPreferences.getSeekStepSeconds()),
      seekStepLarge:
          Duration(seconds: await UserPreferences.getSeekStepLongSeconds()),
    );
    if (_disposed) return;
    _subtitleSize = size;
    _subtitlePosition = position;
    _subtitleOutline = outline;
    _settings.value = value;
    _refresh();
  }

  @override
  void updateSettings(PlayerControlsSettings settings) {
    _settings.value = settings;
    unawaited(() async {
      await UserPreferences.setPlayerMenuDuration(settings.menuDuration.name);
      await UserPreferences.setAutoplayNext(settings.autoplayNext);
      await UserPreferences.setNextEpisodeCardSeconds(settings.nextCardSeconds);
      await UserPreferences.setStillThereEnabled(settings.stillThere);
      await UserPreferences.setZapInvert(settings.zapInvert);
      await UserPreferences.setSkipIntroBySeries(settings.skipIntroBySeries);
      await UserPreferences.setPlayerExitConfirm(settings.confirmExit);
      await UserPreferences.setLongPressMs(settings.longPressMs);
      await UserPreferences.setSeekStepSeconds(settings.seekStep.inSeconds);
      await UserPreferences.setSeekStepLongSeconds(
          settings.seekStepLarge.inSeconds);
    }());
  }

  Future<void> _loadFavorites() async {
    final type = content().contentType;
    if (AppState.currentPlaylist == null || isCastReceiver) return;
    try {
      final list = await FavoritesRepository().getFavoritesByContentType(type);
      if (_disposed) return;
      _favorites = {for (final f in list) f.streamId};
      _staleEntries();
      _refresh();
    } catch (_) {/* sin favoritos la lista sale en el orden de la cola */}
  }
}
