import 'dart:async';
import 'dart:collection';
import 'dart:io' show Platform;
import 'dart:math' show min;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/controllers/active_playlist_controller.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/series.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/series/episode_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_home_screen.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/utils/navigate_by_content_type.dart';

/// What a home-screen card points at. Travels as `rensi://open?p=…&t=…&id=…`.
///
/// Ids only: a stream URL embeds the Xtream user and password, and the link is
/// stored in the system TV provider where the launcher reads it.
@immutable
class TvHomeLink {
  final String playlistId;

  /// `movie`, `series`, `episode` or `live`.
  final String type;
  final String id;

  /// The show an `episode` belongs to: what is opened if the episode itself
  /// can't be found any more.
  final String? seriesId;

  /// Start playing straight away (Watch Next) instead of opening the detail.
  final bool play;

  const TvHomeLink({
    required this.playlistId,
    required this.type,
    required this.id,
    this.seriesId,
    this.play = false,
  });

  static const types = {'movie', 'series', 'episode', 'live'};

  String toUri() => Uri(
        scheme: 'rensi',
        host: 'open',
        queryParameters: {
          'p': playlistId,
          't': type,
          'id': id,
          if (seriesId != null) 's': seriesId,
          if (play) 'play': '1',
        },
      ).toString();

  /// Null for anything that is not a well-formed link of ours. The link comes
  /// from an Intent any app can send, so it is validated, never trusted.
  static TvHomeLink? tryParse(String? raw) {
    if (raw == null || raw.length > 512) return null;
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.scheme != 'rensi' || uri.host != 'open') return null;
    final q = uri.queryParameters;
    final p = q['p'], t = q['t'], id = q['id'];
    if (p == null || p.isEmpty || id == null || id.isEmpty) return null;
    if (t == null || !types.contains(t)) return null;
    final s = q['s'];
    return TvHomeLink(
      playlistId: p,
      type: t,
      id: id,
      seriesId: s == null || s.isEmpty ? null : s,
      play: q['play'] == '1',
    );
  }
}

/// How the home app of the TV treats what Rensi publishes.
enum TvHomeLauncher {
  /// Google TV (launcherx): shows a single row per app, titled with the app's
  /// name, never marks it as shown and has no "add this row?" dialog.
  googleTv,

  /// The classic Android TV launcher: a row per channel, the first one shown
  /// on its own and the rest after the user accepts the system dialog. The only
  /// one whose "shown" mark can be believed when it says no.
  androidTv,

  /// Any other home app. Most show every row but none has to say so.
  other;

  static TvHomeLauncher fromPackage(String? package) => switch (package) {
        'com.google.android.apps.tv.launcherx' => googleTv,
        'com.google.android.tvlauncher' => androidTv,
        _ => other,
      };

  /// All the content goes in one row instead of a row per type.
  ///
  /// It also starts with what the user was watching: Google TV fills its own
  /// "Seguir viendo" from Google's servers and only with the apps they accept,
  /// so what a sideloaded app adds to the system's Watch Next is not shown.
  bool get singleRow => this == googleTv;
}

/// A title to go on with: [history] itself or, when that episode was watched to
/// the end, the one after it ([next]).
@immutable
class TvHomeResume {
  final WatchHistory history;
  final bool next;
  const TvHomeResume(this.history, {this.next = false});
}

/// Texts drawn on the cards or shown with them, in the app's language.
@immutable
class TvHomeTexts {
  final AppLocalizations loc;
  const TvHomeTexts(this.loc);

  /// The app's current language; Spanish, its default, before there is a UI.
  static TvHomeTexts current() {
    final context = appNavigatorKey.currentContext;
    final loc = context == null
        ? null
        : Localizations.of<AppLocalizations>(context, AppLocalizations);
    return TvHomeTexts(loc ?? lookupAppLocalizations(const Locale('es')));
  }

  String tagOf(Map<String, Object?> card) => switch (card) {
        {'next': true} => loc.gtv_card_next,
        {'positionMs': _} => loc.gtv_card_resume,
        {'type': 'series'} => loc.gtv_card_series,
        {'type': 'live'} => loc.gtv_card_live,
        _ => loc.gtv_card_movie,
      };

  String subtitleOf(Map<String, Object?> card) {
    final season = card['season'], episode = card['episode'];
    return [
      if (season is int && episode is int) loc.gtv_card_episode(season, episode),
      if (card['episodeTitle'] case final String title) title,
    ].join(' · ');
  }
}

/// Pure builders for what is sent to the native side. Kept free of I/O so the
/// rules (what is published, in which order, with which link) are unit-tested.
class TvHomePayloads {
  static const maxCards = 20;
  static const maxWatchNext = 10;

  /// How many places of the single row go to titles left unfinished…
  static const maxResume = 6;

  /// …and how many to live channels when films and series could fill the rest.
  static const maxLiveInMix = 4;

  /// What the ids of those unfinished titles start with, before the colon.
  static const resumeIdPrefix = 'wn';

  /// Empty unless [url] is safe to hand to the launcher, and of any use to it
  /// (it can't load `http://`). Some panels serve
  /// artwork from URLs that embed the subscription (`http://user:pass@host/…`
  /// or `…/images/<user>/<pass>/…`), and the launcher both stores and fetches
  /// the poster: a card without art is better than a leaked credential.
  static String safePoster(String? url, Playlist playlist) {
    if (url == null || url.isEmpty) return '';
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.isScheme('https') || uri.userInfo.isNotEmpty) {
      return '';
    }
    // Compare both spellings: a credential with reserved characters travels
    // percent-encoded.
    final raw = '${uri.path}?${uri.query}';
    var decoded = raw;
    try {
      decoded = Uri.decodeFull(raw);
    } catch (_) {}
    for (final secret in [playlist.username, playlist.password]) {
      if (secret == null || secret.isEmpty) continue;
      if (raw.contains(secret) ||
          decoded.contains(secret) ||
          raw.contains(Uri.encodeQueryComponent(secret))) {
        return '';
      }
    }
    return url;
  }

  /// Key of the original artwork address in a card. It only travels to the
  /// app's own poster cache and is taken off before the card is published
  /// ([withArt]), so unlike `poster` it may carry the subscription.
  static const artKey = 'art';

  static String? _art(String? url) {
    final uri = Uri.tryParse(url ?? '');
    return uri != null && (uri.isScheme('http') || uri.isScheme('https'))
        ? url
        : null;
  }

  /// [cards] ready to publish: the poster becomes the `content://` address of
  /// the image the app made for the card, by card id in [images].
  static List<Map<String, Object?>> withArt(
    List<Map<String, Object?>> cards,
    Map<String, String> images,
  ) =>
      [
        for (final card in cards)
          {
            for (final e in card.entries)
              if (e.key != artKey) e.key: e.value,
            'poster': images[card['id']] ?? card['poster'],
          },
      ];

  /// One row for the launchers that show a single one: what the user was
  /// watching ([resume]), then the newest films and series alternating, and a
  /// few channels at the end. A list that runs out leaves its places to the
  /// others, and a title being watched is not repeated as new.
  static List<Map<String, Object?>> combined({
    List<Map<String, Object?>> resume = const [],
    required List<Map<String, Object?>> movies,
    required List<Map<String, Object?>> series,
    required List<Map<String, Object?>> live,
  }) {
    final first = resume.take(maxResume).toList();
    final shown = {for (final card in first) card['about']};
    final lists = [
      for (final list in [movies, series])
        [for (final card in list) if (!shown.contains(card['id'])) card],
    ];
    final free = maxCards - first.length;
    final vod = lists[0].length + lists[1].length;
    final liveCount = [
      live.length,
      // The reserved places, or all that films and series leave empty.
      vod >= free - maxLiveInMix ? maxLiveInMix : free - vod,
    ].reduce(min);
    final vodCount = min(vod, free - liveCount);
    final mixed = <Map<String, Object?>>[];
    for (var i = 0; mixed.length < vodCount; i++) {
      for (final list in lists) {
        if (i < list.length && mixed.length < vodCount) mixed.add(list[i]);
      }
    }
    return [...first, ...mixed, ...live.take(liveCount)];
  }

  static Map<String, Object?> movie(VodStream v, Playlist playlist) => {
        'id': 'movie:${v.streamId}',
        'type': 'movie',
        'title': v.name,
        'poster': safePoster(v.streamIcon, playlist),
        artKey: _art(v.streamIcon),
        'link': TvHomeLink(
          playlistId: playlist.id,
          type: 'movie',
          id: v.streamId,
        ).toUri(),
      };

  static Map<String, Object?> series(SeriesStream s, Playlist playlist) => {
        'id': 'series:${s.seriesId}',
        'type': 'series',
        'title': s.name,
        'poster': safePoster(s.cover, playlist),
        artKey: _art(s.cover),
        if ((s.plot ?? '').isNotEmpty) 'description': s.plot,
        'link': TvHomeLink(
          playlistId: playlist.id,
          type: 'series',
          id: s.seriesId,
        ).toUri(),
      };

  static Map<String, Object?> live(LiveStream l, Playlist playlist) => {
        'id': 'live:${l.streamId}',
        'type': 'live',
        'title': l.name,
        'poster': safePoster(l.streamIcon, playlist),
        artKey: _art(l.streamIcon),
        'link': TvHomeLink(
          playlistId: playlist.id,
          type: 'live',
          id: l.streamId,
        ).toUri(),
      };

  /// What "Seguir viendo" may show, newest first and uncapped: the titles the
  /// in-app rail offers (same limits, one card per series) plus, for a series
  /// whose last episode was watched to the end, the next one. The caller still
  /// has to find that episode and to drop hidden/locked categories, and only
  /// then cap.
  static List<TvHomeResume> watchNextCandidates(List<WatchHistory> history) {
    final resumable = Set<WatchHistory>.identity()
      ..addAll(resumableFrom(history));
    final seenSeries = <String>{};
    final out = <TvHomeResume>[];
    for (final h in history) {
      final isSeries = h.contentType == ContentType.series;
      final seriesId = h.seriesId ?? '';
      // A series row without its series id can't be reopened from outside.
      if (isSeries && (seriesId.isEmpty || seenSeries.contains(seriesId))) {
        continue;
      }
      final resume = resumable.contains(h);
      // Neither unfinished nor finished: opened by accident.
      if (!resume && !(isSeries && _isFinished(h))) continue;
      if (isSeries) seenSeries.add(seriesId);
      out.add(TvHomeResume(h, next: !resume));
    }
    return out;
  }

  /// The other side of the ceiling in [resumableFrom].
  static bool _isFinished(WatchHistory h) {
    final total = h.totalDuration?.inSeconds ?? 0;
    return total > 0 && (h.watchDuration?.inSeconds ?? 0) / total >= 0.95;
  }

  /// The episode after [episodeId]; [episodes] in the order they are watched.
  static EpisodesData? episodeAfter(
    List<EpisodesData> episodes,
    String episodeId,
  ) {
    final i = episodes.indexWhere((e) => e.episodeId == episodeId);
    return i < 0 || i + 1 >= episodes.length ? null : episodes[i + 1];
  }

  /// [series] and [episode] complete an episode's card: Google asks for the
  /// name of the show as title, plus season and episode numbers. With [next],
  /// [episode] is not the one in [h] but the one that follows, unwatched.
  static Map<String, Object?> watchNextCard(
    WatchHistory h,
    Playlist playlist, {
    SeriesStream? series,
    EpisodesData? episode,
    bool next = false,
  }) {
    assert(!next || episode != null);
    final isSeries = h.contentType == ContentType.series;
    final show = series?.name.trim() ?? '';
    final cover = _art(series?.cover);
    final image = cover ?? h.imagePath;
    final streamId = next ? episode!.episodeId : h.streamId;
    final title = next ? episode!.title : h.title;
    return {
      'id': '$resumeIdPrefix:${h.playlistId}:$streamId',
      'type': isSeries ? 'episode' : 'movie',
      'title': show.isEmpty ? title : show,
      if (show.isNotEmpty) 'episodeTitle': title,
      if (episode != null) 'season': episode.season,
      if (episode != null) 'episode': episode.episodeNum,
      'poster': safePoster(image, playlist),
      artKey: _art(image),
      if (next) 'next': true,
      if (!next) 'positionMs': h.watchDuration?.inMilliseconds ?? 0,
      if (!next) 'durationMs': h.totalDuration?.inMilliseconds ?? 0,
      'lastEngagementMs': h.lastWatched.millisecondsSinceEpoch,
      // The catalogue card of the same title, see [combined].
      'about': isSeries ? 'series:${h.seriesId}' : 'movie:${h.streamId}',
      'link': TvHomeLink(
        playlistId: h.playlistId,
        type: isSeries ? 'episode' : 'movie',
        id: streamId,
        seriesId: isSeries ? h.seriesId : null,
        play: true,
      ).toUri(),
    };
  }
}

/// The rows Rensi can publish, with the stable key the launcher knows them by.
enum TvHomeRow {
  movies('rensi.movies'),
  series('rensi.series'),
  live('rensi.live');

  final String key;
  const TvHomeRow(this.key);

  /// The row that holds every type together (see [TvHomeLauncher.singleRow]).
  static const combinedKey = 'rensi.home';

  static final List<String> keys = [for (final row in values) row.key];

  /// The type of its cards, as in [TvHomeLink.types].
  String get cardType => switch (this) {
        movies => 'movie',
        series => 'series',
        live => 'live',
      };
}

/// Publishes Rensi's rows and "Seguir viendo" on the Android TV / Google TV
/// home screen according to the user's settings, and opens the content when a
/// card is selected. Everything is a no-op off Android TV.
class TvHomeService {
  TvHomeService._();
  static final TvHomeService instance = TvHomeService._();

  @visibleForTesting
  static const channel = MethodChannel('info.breisner.rensi.iptv/tvhome');

  bool _started = false;

  /// The home screen currently on display, or null. A token rather than a
  /// flag: switching playlist mounts the new home *before* the old one is
  /// disposed, and a plain flag would be switched off by the outgoing screen.
  Object? _homeOwner;
  TvHomeLink? _pendingLink;
  Timer? _debounce;
  bool _dueRows = false, _dueWatchNext = false;
  bool _syncing = false;
  final Queue<Completer<void>> _waiting = Queue();
  final List<StreamSubscription<dynamic>> _subs = [];
  _ResumeObserver? _resumeObserver;
  bool? _supported;

  /// Further tries for the artwork that was still downloading.
  Timer? _artRetry;
  int _artRetries = 0;
  static const _artRetryDelays = [
    Duration(seconds: 40),
    Duration(minutes: 3),
    // Past the time a failed download is remembered (TvPosterProvider.kt).
    Duration(minutes: 11),
  ];

  /// While something plays its position is saved every few seconds; the
  /// launcher is told at most this often, and always when playback ends or the
  /// app is left, which is when somebody can see it.
  static const _playbackInterval = Duration(minutes: 5);
  Timer? _playbackSync;
  DateTime? _lastPlaybackSync;

  // What the last runs did, for [diagnostics]. No titles, no addresses.
  int _historyEvents = 0;
  Map<String, Object?> _lastRows = const {};
  Map<String, Object?> _lastWatchNext = const {};
  String? _lastError;

  /// Row titles, set by the UI layer so they follow the app language.
  String Function(TvHomeRow row) rowTitle = _defaultTitle;

  static String _defaultTitle(TvHomeRow row) => switch (row) {
        TvHomeRow.movies => 'Rensi · Películas',
        TvHomeRow.series => 'Rensi · Series',
        TvHomeRow.live => 'Rensi · TV en vivo',
      };

  /// Playback of a received cast or of a download swaps a throw-away playlist
  /// (`__cast__…`, `__offline__`) into [AppState.currentPlaylist] and restores
  /// the user's one afterwards. It says nothing about what the home screen of
  /// the TV should show, so nothing is published or removed while it is set.
  static bool isTemporaryPlaylist(Playlist playlist) =>
      playlist.id.startsWith('__');

  /// The row of [TvHomeLauncher.singleRow]. Google TV titles it with the name of
  /// the app and ignores this one.
  static String _singleRowTitle(TvHomeTexts texts) => texts.loc.gtv_row_title;

  Future<bool> isSupported() async {
    if (_supported != null) return _supported!;
    if (kIsWeb || !Platform.isAndroid) return _supported = false;
    try {
      return _supported =
          (await channel.invokeMethod<bool>('isSupported')) ?? false;
    } catch (_) {
      return _supported = false;
    }
  }

  /// Wire the native channel once, at app start.
  Future<void> start() async {
    if (_started) return;
    _started = true;
    if (!await isSupported()) return;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'onLink') {
        _onLink(call.arguments as String?);
      }
    });
    // The Flutter engine outlives the Activity (audio_service caches it): after
    // BACK, a card relaunches the Activity into this same isolate and start()
    // does not run again, so the link is also collected on every resume. The
    // native side hands each link out once.
    final observer = _resumeObserver =
        _ResumeObserver(onResumed: _takePendingLink, onLeft: _onAppLeft);
    WidgetsBinding.instance.addObserver(observer);
    // Watching only moves "Seguir viendo" (the player reports every ~20 s);
    // the rows change when the catalogue does.
    _subs.add(
      EventBus()
          .on<dynamic>('history_changed')
          .listen((_) {
        _historyEvents++;
        _onHistoryChanged();
      }),
    );
    _subs.add(
      EventBus()
          .on<dynamic>('catalogue_changed')
          .listen((_) {
        _artRetries = 0;
        scheduleSync(watchNext: false);
      }),
    );
    await _takePendingLink();
  }

  void _onHistoryChanged() {
    if (_supported != true) return;
    final last = _lastPlaybackSync;
    final wait = !PlayerState.isPlayerActive || last == null
        ? Duration.zero
        : _playbackInterval - DateTime.now().difference(last);
    if (wait <= Duration.zero) {
      _syncPlayback();
    } else {
      _playbackSync ??= Timer(wait, _syncPlayback);
    }
  }

  void _syncPlayback({Duration delay = const Duration(seconds: 2)}) {
    _playbackSync?.cancel();
    _playbackSync = null;
    _lastPlaybackSync = PlayerState.isPlayerActive ? DateTime.now() : null;
    scheduleSync(rows: false, delay: delay);
  }

  /// HOME, or the TV going to sleep: the position the player saves right now
  /// must not wait, nor one that was already waiting.
  void _onAppLeft() {
    _lastPlaybackSync = null;
    if (_playbackSync != null) {
      _syncPlayback(delay: const Duration(seconds: 1));
    }
  }

  Future<void> _takePendingLink() async {
    try {
      _onLink(await channel.invokeMethod<String>('takeInitialLink'));
    } catch (_) {}
  }

  /// Called by a home screen once its playlist is loaded and navigation is
  /// possible: publishes the rows and opens a card that launched the app.
  /// [owner] identifies that screen and is what [onHomeGone] must be given.
  void onHomeReady(Object owner) {
    _homeOwner = owner;
    // Ask first, schedule after: off Android TV no timer is ever created (a
    // pending timer would also fail every widget test that mounts the home).
    unawaited(
      isSupported().then((ok) {
        if (ok && identical(_homeOwner, owner)) scheduleSync();
      }),
    );
    final link = _pendingLink;
    if (link != null) {
      _pendingLink = null;
      unawaited(_openSafely(link));
    }
  }

  /// The home screen [owner] went away (back to the playlist list). Ignored
  /// when another home has taken over in the meantime (playlist switch).
  void onHomeGone(Object owner) {
    if (!identical(_homeOwner, owner)) return;
    _homeOwner = null;
    _debounce?.cancel();
    _artRetry?.cancel();
    _artRetry = null;
    _artRetries = 0;
    _playbackSync?.cancel();
    _playbackSync = null;
    _dueRows = _dueWatchNext = false;
  }

  void _onLink(String? raw) {
    final link = TvHomeLink.tryParse(raw);
    if (link == null) return;
    if (_homeOwner != null) {
      unawaited(_openSafely(link));
    } else {
      _pendingLink = link;
    }
  }

  /// Debounced: several triggers in a burst (history saves, settings toggles)
  /// collapse into one provider write covering everything they asked for.
  void scheduleSync({
    bool rows = true,
    bool watchNext = true,
    Duration delay = const Duration(seconds: 2),
  }) {
    if (_supported != true) return;
    _dueRows |= rows;
    _dueWatchNext |= watchNext;
    _debounce?.cancel();
    _debounce = Timer(delay, () {
      final r = _dueRows, w = _dueWatchNext;
      _dueRows = _dueWatchNext = false;
      unawaited(sync(rows: r, watchNext: w));
    });
  }

  /// Publish the [rows] and/or "Seguir viendo" ([watchNext]) to match the
  /// settings. Safe to call at any time: runs are queued and never overlap,
  /// since each one is a read-then-write over the same provider rows. Returns
  /// what was published per row (empty when nothing was touched).
  Future<Map<String, int>> sync({
    bool rows = true,
    bool watchNext = true,
  }) async {
    if (_syncing) {
      // Wait in line. The run ahead hands the turn over directly ([_syncing]
      // stays true), so a caller arriving in between cannot jump the queue.
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future;
    } else {
      _syncing = true;
    }
    try {
      return await _sync(rows: rows, watchNext: watchNext);
    } catch (e) {
      // A launcher row must never break the app.
      _lastError = '${_now()} ${_describe(e)}';
      return const {};
    } finally {
      if (_waiting.isEmpty) {
        _syncing = false;
      } else {
        _waiting.removeFirst().complete();
      }
    }
  }

  Future<Map<String, int>> _sync({
    required bool rows,
    required bool watchNext,
  }) async {
    if (!await isSupported()) return const {};
    final playlist = AppState.currentPlaylist;
    // Without a home on screen, or under a throw-away playlist, there is no
    // statement about what the launcher should hold: leave it exactly as is.
    // (Removing here used to wipe every row each time a cast was received.)
    if (_homeOwner == null ||
        playlist == null ||
        isTemporaryPlaylist(playlist)) {
      return const {};
    }
    // Only Xtream catalogues live in the tables these rows read; an M3U
    // playlist publishes nothing, so what the previous playlist left is
    // emptied rather than kept pointing at content that is not on screen.
    final hasCatalogue = playlist.type == PlaylistType.xtream;

    // Hidden and PIN-locked categories never reach the launcher.
    final excluded = <String>{
      ...await UserPreferences.getHiddenCategories(),
      ...await UserPreferences.getLockedCategories(),
    };
    final db = getIt<AppDatabase>();
    final launcher = TvHomeLauncher.fromPackage(
      await channel.invokeMethod<String>('launcher'),
    );
    final result = <String, int>{};
    // What is being watched opens the single row: both change together.
    final resume = watchNext || launcher.singleRow
        ? await _resumeCards(db, playlist, excluded, hasCatalogue: hasCatalogue)
        : const <Map<String, Object?>>[];
    // First, because Google asks for it within 5 s of leaving the player.
    if (watchNext) {
      result['watchNext'] = await _syncWatchNext(resume, launcher);
    }
    if (rows || launcher.singleRow) {
      result.addAll(
        await _syncRows(
          db,
          playlist,
          excluded,
          launcher: launcher,
          resume: resume,
          hasCatalogue: hasCatalogue,
        ),
      );
    }
    return result;
  }

  Future<Map<String, int>> _syncRows(
    AppDatabase db,
    Playlist playlist,
    Set<String> excluded, {
    required TvHomeLauncher launcher,
    required List<Map<String, Object?>> resume,
    required bool hasCatalogue,
  }) async {
    final want = {
      TvHomeRow.movies: await UserPreferences.getTvHomePublishMovies(),
      TvHomeRow.series: await UserPreferences.getTvHomePublishSeries(),
      TvHomeRow.live: await UserPreferences.getTvHomePublishLive(),
    };
    final id = playlist.id;
    final skip = excluded.toList();
    const n = TvHomePayloads.maxCards;
    final cards = <TvHomeRow, List<Map<String, Object?>>>{
      for (final row in TvHomeRow.values)
        row: want[row] != true || !hasCatalogue
            ? const []
            : switch (row) {
                TvHomeRow.movies => [
                    for (final v in await db.getTvHomeMovies(
                      id,
                      limit: n,
                      excludedCategoryIds: skip,
                    ))
                      TvHomePayloads.movie(v, playlist),
                  ],
                TvHomeRow.series => [
                    for (final s in await db.getTvHomeSeries(
                      id,
                      limit: n,
                      excludedCategoryIds: skip,
                    ))
                      TvHomePayloads.series(s, playlist),
                  ],
                TvHomeRow.live => [
                    for (final l in await db.getTvHomeLive(
                      id,
                      limit: n,
                      excludedCategoryIds: skip,
                    ))
                      TvHomePayloads.live(l, playlist),
                  ],
              },
    };

    var mixed = const <Map<String, Object?>>[];
    if (launcher.singleRow) {
      mixed = TvHomePayloads.combined(
        resume: resume,
        movies: cards[TvHomeRow.movies]!,
        series: cards[TvHomeRow.series]!,
        live: cards[TvHomeRow.live]!,
      );
    }
    // Only the artwork of what is really published is downloaded.
    final art = await _prepareArt(
      launcher.singleRow ? mixed : [for (final c in cards.values) ...c],
      launcher,
      const Duration(seconds: 15),
    );
    if (art.pending) {
      _retryArt();
    } else {
      _artRetries = 0;
    }

    final result = <String, int>{};
    if (launcher.singleRow) {
      // Never deleted, not even with every switch off: it is the app's default
      // row, the only one shown without asking, and once deleted it does not
      // come back on its own. Empty, it is not displayed.
      if (mixed.isEmpty) {
        await channel.invokeMethod('clearChannel', {
          'key': TvHomeRow.combinedKey,
          'replaces': TvHomeRow.keys,
        });
      } else {
        result[TvHomeRow.combinedKey] = await _publish(
          TvHomeRow.combinedKey,
          _singleRowTitle(TvHomeTexts.current()),
          TvHomePayloads.withArt(mixed, art.images),
          replaces: TvHomeRow.keys,
        );
      }
      for (final row in TvHomeRow.values) {
        result[row.key] = mixed
            .where((c) => '${c['id']}'.startsWith('${row.cardType}:'))
            .length;
      }
    } else {
      for (final row in TvHomeRow.values) {
        result[row.key] = 0;
        // The launcher row itself is only deleted when the user switched it
        // off. A row that is re-created starts hidden again and needs a new
        // confirmation from the user, so "nothing to show right now" empties
        // it instead (an empty row is not displayed).
        if (want[row] != true) {
          await channel.invokeMethod('removeChannel', {'key': row.key});
        } else if (cards[row]!.isEmpty) {
          await channel.invokeMethod('clearChannel', {'key': row.key});
        } else {
          result[row.key] = await _publish(
            row.key,
            rowTitle(row),
            TvHomePayloads.withArt(cards[row]!, art.images),
            replaces: const [TvHomeRow.combinedKey],
          );
        }
      }
      // Left over from another launcher and not taken over by any row above.
      if (cards.values.every((c) => c.isEmpty)) {
        await channel.invokeMethod('clearChannel', {
          'key': TvHomeRow.combinedKey,
        });
      }
    }
    _lastRows = {
      'at': _now(),
      'launcher': launcher.name,
      'published': {...result},
      'images': art.images.length,
      'withoutArt': art.missing,
    };
    return result;
  }

  Future<int> _publish(
    String key,
    String name,
    List<Map<String, Object?>> programs, {
    required List<String> replaces,
  }) async =>
      (await channel.invokeMethod<int>('syncChannel', {
        'key': key,
        'name': name,
        'appLink': 'rensi://open',
        'programs': programs,
        'replaces': replaces,
      })) ??
      0;

  /// The titles to go on with, empty when the user switched that off.
  Future<List<Map<String, Object?>>> _resumeCards(
    AppDatabase db,
    Playlist playlist,
    Set<String> excluded, {
    required bool hasCatalogue,
  }) async {
    final items = <Map<String, Object?>>[];
    final enabled = await UserPreferences.getTvHomeWatchNext();
    var watched = 0, resumable = 0, dropped = 0;
    if (hasCatalogue && enabled) {
      final history = await WatchHistoryService().getContinueWatching(
        playlist.id,
      );
      final candidates = TvHomePayloads.watchNextCandidates(history);
      watched = history.length;
      resumable = candidates.length;
      for (final c in candidates) {
        final card = await _watchNextCard(db, c, playlist, excluded);
        if (card == null) {
          dropped++;
          continue;
        }
        items.add(card);
        if (items.length >= TvHomePayloads.maxWatchNext) break;
      }
    }
    _lastWatchNext = {
      'at': _now(),
      'enabled': enabled,
      'history': watched,
      'resumable': resumable,
      'excluded': dropped,
      'sent': [for (final i in items) i['id']],
    };
    return items;
  }

  Future<int> _syncWatchNext(
    List<Map<String, Object?>> items,
    TvHomeLauncher launcher,
  ) async {
    // Short, for the 5 s above. Artwork that takes longer is there for the
    // next save.
    final art = await _prepareArt(
      items,
      launcher,
      const Duration(seconds: 2),
      // The system draws its own bar, tag and title.
      plain: true,
    );
    final written = (await channel.invokeMethod<int>('syncWatchNext', {
          'items': TvHomePayloads.withArt(items, art.images),
          // Switched off: forget everything, including the entries the user
          // removed by hand on the launcher (kept otherwise, see native).
          'purge': !await UserPreferences.getTvHomeWatchNext(),
        })) ??
        0;
    _lastWatchNext = {..._lastWatchNext, 'written': written};
    return written;
  }

  /// Has the native side make the image of each of [cards]: its artwork,
  /// downloaded by the app because the launcher can't be trusted to load it,
  /// or its title when there is none (see TvCardRenderer.kt). Returns card id →
  /// `content://` address, and whether some artwork is still to come.
  Future<({Map<String, String> images, bool pending, int missing})> _prepareArt(
    List<Map<String, Object?>> cards,
    TvHomeLauncher launcher,
    Duration timeout, {
    bool plain = false,
  }) async {
    const none = (images: <String, String>{}, pending: false, missing: 0);
    if (cards.isEmpty) return none;
    final texts = TvHomeTexts.current();
    try {
      final made = await channel.invokeMapMethod<String, Object?>(
        'prepareCards',
        {
          // Google TV crops everything to 16:9: a poster needs a card around it.
          'wide': launcher.singleRow,
          'timeoutMs': timeout.inMilliseconds,
          'cards': [
            for (final c in cards)
              {
                'id': c['id'],
                'kind': c['type'],
                'title': c['title'],
                'art': c[TvHomePayloads.artKey],
                if (!plain) ...{
                  'tag': texts.tagOf(c),
                  'subtitle': texts.subtitleOf(c),
                  'progress': _progressOf(c),
                },
              },
          ],
        },
      );
      if (made == null) return none;
      bool hasArt(Object? id) => (made[id] as Map?)?['art'] == true;
      return (
        images: {
          for (final e in made.entries)
            if ((e.value as Map?)?['uri'] case final String uri) e.key: uri,
        },
        pending: cards.any(
          (c) => c[TvHomePayloads.artKey] != null && !hasArt(c['id']),
        ),
        missing: cards.where((c) => !hasArt(c['id'])).length,
      );
    } catch (e) {
      // Cards without art are still cards.
      _lastError = '${_now()} prepareCards ${_describe(e)}';
      return none;
    }
  }

  static double _progressOf(Map<String, Object?> card) {
    final total = card['durationMs'], position = card['positionMs'];
    if (total is! int || position is! int || total <= 0) return 0;
    return position / total;
  }

  /// Artwork that keeps failing waits for the next refresh of the catalogue.
  void _retryArt() {
    if (_artRetry != null || _artRetries >= _artRetryDelays.length) return;
    _artRetry = Timer(_artRetryDelays[_artRetries++], () {
      _artRetry = null;
      scheduleSync(watchNext: false);
    });
  }

  /// The "Seguir viendo" card of [resume], or null if there is no episode left
  /// to watch or its category may not be shown (the history row does not carry
  /// it, so it is read from the catalogue). A title that left the catalogue is
  /// dropped too: its card could not be opened anyway.
  Future<Map<String, Object?>?> _watchNextCard(
    AppDatabase db,
    TvHomeResume resume,
    Playlist playlist,
    Set<String> excluded,
  ) async {
    final h = resume.history;
    if (h.contentType != ContentType.series) {
      final v = await db.findMovieById(h.streamId, h.playlistId);
      if (v == null || excluded.contains(v.categoryId)) return null;
      return TvHomePayloads.watchNextCard(h, playlist);
    }
    final s = await db.findSeriesById(h.seriesId!, h.playlistId);
    if (s == null || excluded.contains(s.categoryId)) return null;
    if (resume.next) {
      final following = TvHomePayloads.episodeAfter(
        await db.getEpisodesBySeriesId(h.seriesId!, h.playlistId),
        h.streamId,
      );
      if (following == null) return null;
      return TvHomePayloads.watchNextCard(
        h,
        playlist,
        series: s,
        episode: following,
        next: true,
      );
    }
    EpisodesData? episode;
    try {
      episode = await db.findEpisodesById(h.streamId, h.playlistId);
    } catch (_) {
      // Listed twice by the panel: go without the numbers.
    }
    return TvHomePayloads.watchNextCard(
      h,
      playlist,
      series: s,
      episode: episode,
    );
  }

  /// Asks the TV to show [row] on its home screen. Only the first row of an
  /// app is shown without asking; for the others the launcher puts up an "add
  /// this channel?" dialog, which is why this must follow a user action. True
  /// when the row ends up visible. Of no use on Google TV, which has no such
  /// dialog.
  Future<bool> requestRowVisible(TvHomeRow row) async {
    if (!await isSupported()) return false;
    try {
      return (await channel.invokeMethod<bool>('requestBrowsable', {
            'key': row.key,
          })) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// What the launcher currently holds: `channels` (row → card count),
  /// `cards` (row → card count per type), `browsable` (row → the launcher's
  /// "shown" mark, only meaningful on [TvHomeLauncher.androidTv]), `watchNext`,
  /// the `launcher` package and `requestHandler`; the rest is for
  /// [diagnostics]. See TvHomePublisher.status.
  Future<Map<String, dynamic>> status() async {
    if (!await isSupported()) return const {'supported': false};
    try {
      final raw = await channel.invokeMapMethod<String, dynamic>('status');
      return raw ?? const {'supported': false};
    } catch (_) {
      return const {'supported': false};
    }
  }

  static String _now() => DateTime.now().toIso8601String().split('.').first;

  /// Class (and native class) only: messages can carry addresses.
  static String _describe(Object e) => e is PlatformException
      ? 'PlatformException(${e.message ?? e.code})'
      : '${e.runtimeType}';

  /// Everything needed to tell why something is not on the home screen, by
  /// section: the native [status] plus what this side did. Meant to be read on
  /// the TV itself, where `adb shell content query` returns nothing (the shell
  /// may not read other packages' listings).
  Future<Map<String, Object?>> diagnostics() async {
    final native = await status();
    final playlist = AppState.currentPlaylist;
    return {
      'app': {
        'homeOnScreen': _homeOwner != null,
        'playlist': playlist?.type.name,
        'temporaryPlaylist': playlist != null && isTemporaryPlaylist(playlist),
        'historyEvents': _historyEvents,
        'lastError': _lastError,
      },
      'lastRowsSync': _lastRows,
      'lastWatchNextSync': _lastWatchNext,
      ...native,
    };
  }

  /// Opening a card must never fail in silence: the user pressed OK on it.
  Future<void> _openSafely(TvHomeLink link) async {
    try {
      if (await _open(link)) return;
    } catch (e) {
      _lastError = '${_now()} open ${_describe(e)}';
    }
    final context = appNavigatorKey.currentContext;
    if (context == null || !context.mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(TvHomeTexts.current().loc.gtv_card_unavailable)),
    );
  }

  /// Leaves the player, and whatever else is on top of the home, before a card
  /// is opened: stacked on it, the old video would go on sounding underneath.
  /// Completes once the player has let go of the shared audio session, which it
  /// does when its route has finished leaving.
  Future<void> _backToHome() async {
    final owner = _homeOwner;
    final home = owner is State && owner.mounted
        ? ModalRoute.of(owner.context)
        : null;
    // With a home mounted this also leaves it on Inicio, focused.
    if (!AppNavigation.prepareForExternalLink()) {
      appNavigatorKey.currentState
          ?.popUntil((route) => route == home || route.isFirst);
    }
    for (var i = 0; i < 40 && PlayerState.isPlayerActive; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  /// False when the content is not there any more.
  Future<bool> _open(TvHomeLink link) async {
    // Also gives back the user's playlist, which a received cast or a download
    // replaces while it plays.
    await _backToHome();
    var context = appNavigatorKey.currentContext;
    final playlist = AppState.currentPlaylist;
    if (context == null || !context.mounted || playlist == null) return false;
    if (playlist.id != link.playlistId) return _switchAndOpen(context, link);

    final db = getIt<AppDatabase>();
    if (link.type == 'episode') return _openEpisode(db, link, playlist);
    final item = await _itemOf(db, link.type, link.id, playlist.id);
    context = appNavigatorKey.currentContext;
    if (item == null || context == null || !context.mounted) return false;
    // Both go through the parental PIN gate. Not awaited: they complete when
    // the user leaves the screen they open.
    unawaited(
      link.play
          ? playByContentType(context, item)
          : navigateByContentType(context, item),
    );
    return true;
  }

  /// A card published for a playlist that is no longer the active one (the
  /// launcher shows its own copy for a while): the playlist is switched, and
  /// its home opens the card.
  Future<bool> _switchAndOpen(BuildContext context, TvHomeLink link) async {
    final playlist = await PlaylistService.getPlaylistById(link.playlistId);
    if (playlist == null || playlist.type != PlaylistType.xtream) return false;
    if (!context.mounted) return false;
    await context.read<ActivePlaylistController>().selectPlaylist(playlist);
    _pendingLink = link;
    unawaited(
      appNavigatorKey.currentState?.pushAndRemoveUntil(
        MaterialPageRoute<void>(
          builder: (_) => XtreamCodeHomeScreen(playlist: playlist),
        ),
        (route) => false,
      ),
    );
    return true;
  }

  /// Plays an episode from where it was left, with the rest of the show queued
  /// after it. From the local catalogue: no request to the panel in between.
  Future<bool> _openEpisode(
    AppDatabase db,
    TvHomeLink link,
    Playlist playlist,
  ) async {
    final seriesId = link.seriesId;
    if (seriesId == null) return false;
    final series = await db.findSeriesById(seriesId, playlist.id);
    if (series == null) return false;
    final episodes = await db.getEpisodesBySeriesId(seriesId, playlist.id);
    final i = episodes.indexWhere((e) => e.episodeId == link.id);
    final context = appNavigatorKey.currentContext;
    if (context == null || !context.mounted) return false;
    if (i < 0) {
      // Its show is the next best thing.
      final item = await _itemOf(db, 'series', seriesId, playlist.id);
      if (item == null || !context.mounted) return false;
      unawaited(navigateByContentType(context, item));
      return true;
    }
    final episode = episodes[i];
    // Pushed directly, so the parental gate is up to us.
    if (!await parentalAllowsCategory(context, series.categoryId)) return true;
    if (!context.mounted) return true;
    unawaited(
      Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => EpisodeScreen(
            seriesInfo: null,
            seasons: const [],
            episodes: episodes,
            contentItem: ContentItem(
              episode.episodeId,
              episode.title,
              episode.movieImage ?? series.cover ?? '',
              ContentType.series,
              containerExtension: episode.containerExtension,
              season: episode.season,
              seriesId: seriesId,
            ),
          ),
        ),
      ),
    );
    return true;
  }

  Future<ContentItem?> _itemOf(
    AppDatabase db,
    String type,
    String id,
    String playlistId,
  ) async {
    switch (type) {
      case 'movie':
        final v = await db.findMovieById(id, playlistId);
        return v == null
            ? null
            : ContentItem(
                v.streamId,
                v.name,
                v.streamIcon,
                ContentType.vod,
                containerExtension: v.containerExtension,
                vodStream: v,
              );
      case 'series':
        final s = await db.findSeriesById(id, playlistId);
        return s == null
            ? null
            : ContentItem(
                s.seriesId,
                s.name,
                s.cover ?? '',
                ContentType.series,
                seriesStream: s,
              );
      case 'live':
        final l = await db.findLiveStreamById(id, playlistId);
        return l == null
            ? null
            : ContentItem(
                l.streamId,
                l.name,
                l.streamIcon,
                ContentType.liveStream,
                liveStream: l,
              );
    }
    return null;
  }

  @visibleForTesting
  void resetForTest() {
    _started = false;
    _homeOwner = null;
    _pendingLink = null;
    _debounce?.cancel();
    _artRetry?.cancel();
    _artRetry = null;
    _artRetries = 0;
    _playbackSync?.cancel();
    _playbackSync = null;
    _lastPlaybackSync = null;
    _historyEvents = 0;
    _lastRows = _lastWatchNext = const {};
    _lastError = null;
    _dueRows = _dueWatchNext = false;
    _syncing = false;
    _waiting.clear();
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    _subs.clear();
    final observer = _resumeObserver;
    if (observer != null) WidgetsBinding.instance.removeObserver(observer);
    _resumeObserver = null;
    _supported = null;
    rowTitle = _defaultTitle;
  }

  @visibleForTesting
  set supportedForTest(bool value) => _supported = value;

  /// Marks a home as on screen without the publish that [onHomeReady] schedules.
  @visibleForTesting
  set homeOwnerForTest(Object? owner) => _homeOwner = owner;

  @visibleForTesting
  TvHomeLink? get pendingLinkForTest => _pendingLink;
}

class _ResumeObserver with WidgetsBindingObserver {
  _ResumeObserver({required this.onResumed, required this.onLeft});
  final Future<void> Function() onResumed;
  final void Function() onLeft;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(onResumed());
    } else {
      onLeft();
    }
  }
}
