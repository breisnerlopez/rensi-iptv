import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/utils/app_themes.dart';
import 'package:rensi_iptv/widgets/player/controls/player_controls_delegate.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_player_controller.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_player_controls.dart';

/// Reproductor de mentira: guarda el estado, aplica las órdenes como lo haría
/// el motor y anota cada una en [log].
class FakeControlsDelegate implements PlayerControlsDelegate {
  FakeControlsDelegate({
    PlayerContentKind kind = PlayerContentKind.movie,
    this.queue = const [],
    int index = 0,
    Duration position = const Duration(minutes: 10),
    Duration duration = const Duration(hours: 1, minutes: 40),
    PlayerControlsSettings settings = const PlayerControlsSettings(),
    bool withTracks = true,
    bool canExitAtEnd = true,
  })  : _kind = kind,
        _index = index,
        _canExit = canExitAtEnd,
        settings = ValueNotifier(settings) {
    if (!withTracks) {
      audio = const [];
      subs = const [];
    }
    progress = ValueNotifier(PlayerProgress(
        position: position,
        duration: kind == PlayerContentKind.live ? Duration.zero : duration,
        buffered: position + const Duration(minutes: 2)));
    snapshot = ValueNotifier(build());
  }

  factory FakeControlsDelegate.series({
    int index = 1,
    int count = 6,
    Duration position = const Duration(minutes: 10),
    Duration duration = const Duration(minutes: 50),
    PlayerControlsSettings settings = const PlayerControlsSettings(),
    bool canExitAtEnd = true,
  }) =>
      FakeControlsDelegate(
        canExitAtEnd: canExitAtEnd,
        kind: PlayerContentKind.episode,
        index: index,
        position: position,
        duration: duration,
        settings: settings,
        queue: [
          for (var i = 0; i < count; i++)
            PlayerQueueEntry(
                index: i,
                title: 'Capítulo ${i + 1}',
                season: i < count ~/ 2 ? 1 : 2,
                episode: i % (count ~/ 2) + 1),
        ],
      );

  factory FakeControlsDelegate.live({int count = 40, int index = 5, PlayerControlsSettings settings = const PlayerControlsSettings()}) =>
      FakeControlsDelegate(
        kind: PlayerContentKind.live,
        index: index,
        settings: settings,
        queue: [
          for (var i = 0; i < count; i++)
            PlayerQueueEntry(index: i, title: 'Canal ${i + 1}', isFavorite: i == 2),
        ],
      );

  final PlayerContentKind _kind;
  final List<PlayerQueueEntry> queue;
  final bool _canExit;
  int _index;
  int? previousIndex;

  /// Identidad fija al correr la ventana ([slide]).
  String? itemId;

  /// El mismo canal pasa a otro puesto: la cola es otra ventana del grupo.
  void slide(int index) {
    itemId = 'item$_index';
    _index = index;
    revision++;
    push();
    itemId = null;
  }

  final List<String> log = [];

  bool paused = false;
  bool completed = false;
  bool favorite = false;
  bool canFavoriteEpisode = true;
  double? videoFps;
  int revision = 0;

  @override
  PlayerPhase phase = PlayerPhase.ready;
  @override
  bool canGoTo = false;
  @override
  bool canTryVideoMode = false;
  bool videoModesLeft = true;
  @override
  OnlineSubtitles? onlineSubtitles;
  bool incognito = false;
  DateTime? recordingSince;
  bool canRecord = false;
  bool recordBlocked = false;
  bool recordSaving = false;
  String audioId = 'auto';
  String subsId = 'no';
  double speed = 1;
  PlayerFit fit = PlayerFit.contain;
  Duration audioDelay = Duration.zero;
  Duration subtitleDelay = Duration.zero;
  double subtitleSize = 32;
  int subtitlePosition = 0;
  int subtitleOutline = 0;
  bool? nightMode;
  int? dialogueBoost;
  Duration? sleep;
  List<PlayerProgramme> programmes = [];
  List<PlayerTrack> audio = const [
    PlayerTrack(id: 'auto'),
    PlayerTrack(id: 'no'),
    PlayerTrack(id: '1', language: 'spa', codec: 'eac3', channels: 6),
    PlayerTrack(id: '2', language: 'eng', codec: 'aac', channels: 2),
  ];
  List<PlayerTrack> subs = const [
    PlayerTrack(id: 'auto'),
    PlayerTrack(id: 'no'),
    PlayerTrack(id: '3', language: 'spa', codec: 'subrip'),
    PlayerTrack(id: '4', language: 'spa', title: 'Forzados', codec: 'subrip'),
    PlayerTrack(id: '5', language: 'eng', codec: 'subrip'),
  ];

  @override
  late final ValueNotifier<PlayerSnapshot> snapshot;
  @override
  late final ValueNotifier<PlayerProgress> progress;
  @override
  final ValueNotifier<PlayerControlsSettings> settings;

  PlayerSnapshot build() {
    final entry = queue.isEmpty ? null : queue[_index];
    final episode = _kind == PlayerContentKind.episode;
    return PlayerSnapshot(
      kind: _kind,
      itemId: itemId ?? 'item$_index',
      title: episode
          ? 'La serie de prueba'
          : _kind == PlayerContentKind.live
              ? entry?.title ?? 'Canal'
              : 'La película de prueba',
      episodeTitle: episode ? entry!.title : '',
      season: entry?.season,
      episode: entry?.episode,
      paused: paused,
      completed: completed,
      audioTracks: audio,
      subtitleTracks: subs,
      videoTracks: const [
        PlayerTrack(id: 'auto'),
        PlayerTrack(id: 'no'),
        PlayerTrack(id: '1', codec: 'h264', width: 1920, height: 1080, fps: 23.976),
      ],
      audioTrackId: audioId,
      subtitleTrackId: subsId,
      videoWidth: 1920,
      videoHeight: 1080,
      videoFps: videoFps,
      speed: speed,
      fit: fit,
      audioDelay: audioDelay,
      subtitleDelay: subtitleDelay,
      subtitleSize: subtitleSize,
      subtitlePosition: subtitlePosition,
      subtitleOutline: subtitleOutline,
      nightMode: nightMode,
      dialogueBoost: dialogueBoost,
      queueLength: queue.length,
      queueIndex: _index,
      queueRevision: revision,
      previousChannelIndex: previousIndex,
      nextEntry: episode && _index + 1 < queue.length ? queue[_index + 1] : null,
      isFavorite: favorite,
      canFavorite: !episode || canFavoriteEpisode,
      sleepRemaining: sleep,
      recordingSince: recordingSince,
      canRecord: canRecord,
      recordBlocked: recordBlocked,
      recordSaving: recordSaving,
      recording: recordingSince != null,
      incognito: incognito,
      canOpenExternal: true,
      canExitAtEnd: _canExit,
      seriesId: episode ? 's1' : null,
    );
  }

  void push() => snapshot.value = build();

  void at(Duration position) => progress.value = PlayerProgress(
      position: position,
      duration: progress.value.duration,
      buffered: position + const Duration(seconds: 30));

  /// El motor pasó solo al siguiente elemento: como el de verdad, primero
  /// anuncia el final y, ya con el elemento nuevo, que vuelve a reproducir.
  void autoAdvance() {
    at(progress.value.duration);
    completed = true;
    push();
    _index++;
    at(Duration.zero);
    push();
    completed = false;
    push();
  }

  void finish() {
    at(progress.value.duration);
    completed = true;
    push();
  }

  @override
  List<PlayerQueueEntry> queueEntries() {
    listRequests++;
    return queue;
  }

  /// Veces que se pidió la lista entera.
  int listRequests = 0;
  final Set<int> hiddenIndexes = {};
  @override
  bool showsQueueIndex(int queueIndex) => !hiddenIndexes.contains(queueIndex);

  @override
  int? queueIndexOfNumber(int number) {
    for (final e in queue) {
      if (e.displayNumber == number) return e.index;
    }
    return null;
  }

  @override
  PlayerQueueEntry? queueEntryAt(int i) =>
      i >= 0 && i < queue.length ? queue[i] : null;
  @override
  Future<List<PlayerProgramme>> programmesFor(int i,
      {bool Function()? wanted}) async {
    log.add('epg $i');
    return programmes;
  }

  @override
  Future<PlayerStreamInfo> streamInfo() async => const PlayerStreamInfo(
        width: 1920,
        height: 1080,
        fps: 23.976,
        videoCodec: 'h264',
        videoBitrate: 8200000,
        decoder: 'mediacodec',
        videoOutput: 'mediacodec_embed',
        droppedFrames: 0,
        audioCodec: 'eac3',
        audioChannels: 6,
        sampleRate: 48000,
        audioBitrate: 384000,
        bufferSeconds: 9.8,
        downloadBytesPerSecond: 1450000,
        container: 'matroska',
      );

  @override
  void play() {
    log.add('play');
    paused = false;
    completed = false;
    push();
  }

  @override
  void pause() {
    log.add('pause');
    paused = true;
    push();
  }

  @override
  void seekTo(Duration p) {
    log.add('seek ${p.inSeconds}');
    at(p);
  }

  @override
  void playQueueIndex(int i) {
    log.add('index $i');
    if (holdSwitch) {
      held = i;
      return;
    }
    _switchTo(i);
  }

  /// Verdadero: el cambio de canal no ocurre hasta [release] (un PIN, p. ej.).
  bool holdSwitch = false;
  int? held;
  void release() {
    final i = held;
    held = null;
    if (i != null) _switchTo(i);
  }

  void _switchTo(int i) {
    if (_kind == PlayerContentKind.live) previousIndex = _index;
    _index = i;
    paused = false;
    completed = false;
    if (_kind != PlayerContentKind.live) at(Duration.zero);
    push();
  }

  @override
  void startNow() => log.add('startNow');
  @override
  void goTo(PlayerDestination destination) => log.add('goto ${destination.name}');
  @override
  Future<bool> tryNextVideoMode() async {
    log.add('videoMode');
    return videoModesLeft;
  }

  @override
  final ValueNotifier<LiveShift?> liveShift = ValueNotifier(null);

  /// El ajuste encendido aunque no haya nada guardado todavía.
  bool shiftEnabled = false;
  @override
  bool get liveShiftEnabled => shiftEnabled || liveShift.value != null;

  @override
  void shiftTo(Duration behind) {
    log.add('shiftTo:${behind.inSeconds}');
    final s = liveShift.value;
    if (s != null) {
      liveShift.value = LiveShift(
          window: s.window,
          available: s.available,
          behind: behind,
          liveAt: s.liveAt,
          inMemory: s.inMemory);
    }
  }

  @override
  void goLive() {
    log.add('live');
    paused = false;
    // Como el de verdad: el salto al borde se ve al momento.
    final s = liveShift.value;
    if (s != null && !s.atLive) {
      liveShift.value = LiveShift(
          window: s.window,
          available: s.available,
          behind: Duration.zero,
          liveAt: s.liveAt,
          inMemory: s.inMemory);
    }
    push();
  }

  @override
  void setAutoAdvance(bool enabled) => log.add('auto $enabled');
  @override
  void selectAudio(String id) {
    log.add('audio $id');
    audioId = id;
    push();
  }

  @override
  void selectSubtitle(String id) {
    log.add('subs $id');
    subsId = id;
    push();
  }

  @override
  void selectVideo(String id) => log.add('video $id');
  @override
  void loadSubtitleUrl(String url) => log.add('suburl $url');
  @override
  void loadSubtitleData(String data) => log.add('subdata');
  @override
  void setSpeed(double v) {
    log.add('speed $v');
    speed = v;
    push();
  }

  @override
  void setFit(PlayerFit f) {
    log.add('fit ${f.name}');
    fit = f;
    push();
  }

  @override
  void setAudioDelay(Duration d) {
    log.add('adelay ${d.inMilliseconds}');
    audioDelay = d;
    push();
  }

  @override
  void setSubtitleDelay(Duration d) {
    log.add('sdelay ${d.inMilliseconds}');
    subtitleDelay = d;
    push();
  }

  @override
  void setSubtitlePosition(int v) {
    log.add('subpos $v');
    subtitlePosition = v;
    push();
  }

  @override
  void setSubtitleOutline(int v) {
    log.add('suboutline $v');
    subtitleOutline = v;
    push();
  }

  @override
  bool canShowSubtitle(PlayerTrack t) => t.codec != 'hdmv_pgs_subtitle';

  @override
  void setNightMode(bool v) {
    log.add('night $v');
    nightMode = v;
    push();
  }

  @override
  void setDialogueBoost(int v) {
    log.add('dialogue $v');
    dialogueBoost = v;
    push();
  }

  @override
  void setSubtitleSize(double v) {
    log.add('ssize $v');
    subtitleSize = v;
    push();
  }

  @override
  void toggleFavorite() {
    log.add('favorite');
    favorite = !favorite;
    push();
  }

  @override
  void toggleRecording() {
    log.add('record');
    recordingSince = recordingSince == null ? recordingClock() : null;
    push();
  }

  /// La hora a la que «empieza» una grabación de mentira.
  DateTime Function() recordingClock = DateTime.now;
  @override
  void setIncognito(bool v) {
    log.add('incognito $v');
    incognito = v;
    push();
  }

  @override
  void setSleepTimer(Duration? d) {
    log.add('sleep ${d?.inMinutes}');
    sleep = d;
    push();
  }

  @override
  void openExternal() => log.add('external');
  @override
  void updateSettings(PlayerControlsSettings s) => settings.value = s;
  @override
  void exit() => log.add('exit');
}

/// Búsqueda de subtítulos de mentira: contesta lo que se le diga.
class FakeOnlineSubtitles implements OnlineSubtitles {
  FakeOnlineSubtitles(this.results);
  List<OnlineSubtitle> results;
  OnlineSubtitlesError? error;
  @override
  int? remaining;

  Future<void> _answer() async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (error case final e?) throw OnlineSubtitlesException(e);
  }

  @override
  Future<List<OnlineSubtitle>> search() async {
    await _answer();
    return results;
  }

  @override
  Future<String> fetch(OnlineSubtitle subtitle) async {
    await _answer();
    remaining = 4;
    return 'texto ${subtitle.fileId}';
  }
}

/// Monta la capa como lo hace `PlayerWidget`: un nodo con el foco que entrega
/// todas las teclas al controlador, en el lienzo de TV (960×540, dpr 2).
class ControlsHarness {
  ControlsHarness(this.tester, this.player);
  final WidgetTester tester;
  final FakeControlsDelegate player;
  late final TvPlayerController c;
  final GlobalKey boundary = GlobalKey();

  static Future<ControlsHarness> pump(
    WidgetTester tester,
    FakeControlsDelegate player, {
    Locale locale = const Locale('es'),
    double textScale = 1,
    bool pauseInfo = false,
    Color video = const Color(0xFF5A6B70),
    Size size = const Size(960, 540),
    DateTime Function()? clock,
  }) async {
    tester.view
      ..physicalSize = size * 2
      ..devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final h = ControlsHarness(tester, player);
    h.c = TvPlayerController(
        delegate: player,
        clock: clock ?? () => tester.binding.clock.now());
    addTearDown(() {
      if (!h._disposed) h.c.dispose();
    });
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: locale,
      theme: AppThemes.themeFor(Brightness.dark),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: RepaintBoundary(
          key: h.boundary,
          child: Focus(
            autofocus: true,
            onKeyEvent: (_, e) => h.c.handleKey(e),
            child: ColoredBox(
              color: video,
              child: TvPlayerControls(
                controller: h.c,
                pauseInfoBuilder: pauseInfo
                    ? (_) => const Center(child: Text('SINOPSIS'))
                    : null,
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    return h;
  }

  bool _disposed = false;

  /// Desmonta y cancela temporizadores antes de que el test termine.
  Future<void> close() async {
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    _disposed = true;
    c.dispose();
  }
}
