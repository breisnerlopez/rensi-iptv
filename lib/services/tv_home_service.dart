import 'dart:async';
import 'dart:collection';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/series.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';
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

  /// `movie`, `series` or `live`.
  final String type;
  final String id;

  /// Start playing straight away (Watch Next) instead of opening the detail.
  final bool play;

  const TvHomeLink({
    required this.playlistId,
    required this.type,
    required this.id,
    this.play = false,
  });

  static const types = {'movie', 'series', 'live'};

  String toUri() => Uri(
        scheme: 'rensi',
        host: 'open',
        queryParameters: {
          'p': playlistId,
          't': type,
          'id': id,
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
    return TvHomeLink(playlistId: p, type: t, id: id, play: q['play'] == '1');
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
  bool get singleRow => this == googleTv;
}

/// Pure builders for what is sent to the native side. Kept free of I/O so the
/// rules (what is published, in which order, with which link) are unit-tested.
class TvHomePayloads {
  static const maxCards = 20;
  static const maxWatchNext = 10;

  /// Empty unless [url] is safe to hand to the launcher. Some panels serve
  /// artwork from URLs that embed the subscription (`http://user:pass@host/…`
  /// or `…/images/<user>/<pass>/…`), and the launcher both stores and fetches
  /// the poster: a card without art is better than a leaked credential.
  static String safePoster(String? url, Playlist playlist) {
    if (url == null || url.isEmpty) return '';
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || uri.userInfo.isNotEmpty) return '';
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
  /// the cached copy when there is one in [cached] (original → cached).
  static List<Map<String, Object?>> withArt(
    List<Map<String, Object?>> cards,
    Map<String, String> cached,
  ) =>
      [
        for (final card in cards)
          {
            for (final e in card.entries)
              if (e.key != artKey) e.key: e.value,
            'poster': cached[card[artKey]] ?? card['poster'],
          },
      ];

  /// One row out of [movies], [series] and [live] for the launchers that show
  /// a single one: the newest films and series alternating, with a channel every
  /// fifth card. A list that runs out leaves its places to the others.
  static List<Map<String, Object?>> combined({
    required List<Map<String, Object?>> movies,
    required List<Map<String, Object?>> series,
    required List<Map<String, Object?>> live,
  }) {
    const turns = [0, 1, 0, 1, 2];
    final lists = [movies, series, live];
    final next = [0, 0, 0];
    final out = <Map<String, Object?>>[];
    final total = movies.length + series.length + live.length;
    for (var i = 0; out.length < maxCards && out.length < total; i++) {
      final turn = turns[i % turns.length];
      if (next[turn] < lists[turn].length) out.add(lists[turn][next[turn]++]);
    }
    return out;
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

  /// What "Seguir viendo" may show, newest first and uncapped: the same rules
  /// as the in-app rail (resumable only, one card per series). The caller
  /// still has to drop the titles of hidden/locked categories before capping.
  static List<WatchHistory> watchNextCandidates(List<WatchHistory> history) => [
        for (final h in collapseSeriesByLatest(resumableFrom(history)))
          // A series row without its series id can't be reopened from outside.
          if (h.contentType != ContentType.series ||
              (h.seriesId != null && h.seriesId!.isNotEmpty))
            h,
      ];

  /// [series] and [episode] complete an episode's card: Google asks for the
  /// name of the show as title, plus season and episode numbers.
  static Map<String, Object?> watchNextCard(
    WatchHistory h,
    Playlist playlist, {
    SeriesStream? series,
    EpisodesData? episode,
  }) {
    final isSeries = h.contentType == ContentType.series;
    final show = series?.name.trim() ?? '';
    final cover = _art(series?.cover);
    final image = cover ?? h.imagePath;
    return {
      'id': 'wn:${h.playlistId}:${h.streamId}',
      'type': isSeries ? 'episode' : 'movie',
      'title': show.isEmpty ? h.title : show,
      if (show.isNotEmpty) 'episodeTitle': h.title,
      if (episode != null) 'season': episode.season,
      if (episode != null) 'episode': episode.episodeNum,
      'poster': safePoster(image, playlist),
      artKey: _art(image),
      'positionMs': h.watchDuration?.inMilliseconds ?? 0,
      'durationMs': h.totalDuration?.inMilliseconds ?? 0,
      'lastEngagementMs': h.lastWatched.millisecondsSinceEpoch,
      'link': TvHomeLink(
        playlistId: h.playlistId,
        type: isSeries ? 'series' : 'movie',
        id: isSeries ? h.seriesId! : h.streamId,
        play: !isSeries,
      ).toUri(),
    };
  }

  static List<Map<String, Object?>> watchNext(
    List<WatchHistory> history,
    Playlist playlist,
  ) =>
      watchNextCandidates(
        history,
      ).take(maxWatchNext).map((h) => watchNextCard(h, playlist)).toList();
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

  /// One more try for the posters that were still downloading.
  Timer? _artRetry;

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
    final observer = _resumeObserver = _ResumeObserver(_takePendingLink);
    WidgetsBinding.instance.addObserver(observer);
    // Watching only moves "Seguir viendo" (the player reports every ~20 s);
    // the rows change when the catalogue does.
    _subs.add(
      EventBus()
          .on<dynamic>('history_changed')
          .listen((_) {
        _historyEvents++;
        scheduleSync(rows: false);
      }),
    );
    _subs.add(
      EventBus()
          .on<dynamic>('catalogue_changed')
          .listen((_) => scheduleSync(watchNext: false)),
    );
    await _takePendingLink();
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
      unawaited(_open(link));
    }
  }

  /// The home screen [owner] went away (back to the playlist list). Ignored
  /// when another home has taken over in the meantime (playlist switch).
  void onHomeGone(Object owner) {
    if (!identical(_homeOwner, owner)) return;
    _homeOwner = null;
    _debounce?.cancel();
    _artRetry?.cancel();
    _dueRows = _dueWatchNext = false;
  }

  void _onLink(String? raw) {
    final link = TvHomeLink.tryParse(raw);
    if (link == null) return;
    if (_homeOwner != null) {
      unawaited(_open(link));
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
    final result = <String, int>{};
    if (rows) {
      result.addAll(
        await _syncRows(db, playlist, excluded, hasCatalogue: hasCatalogue),
      );
    }
    if (watchNext) {
      result['watchNext'] = await _syncWatchNext(
        db,
        playlist,
        excluded,
        hasCatalogue: hasCatalogue,
      );
    }
    return result;
  }

  Future<Map<String, int>> _syncRows(
    AppDatabase db,
    Playlist playlist,
    Set<String> excluded, {
    required bool hasCatalogue,
  }) async {
    final want = {
      TvHomeRow.movies: await UserPreferences.getTvHomePublishMovies(),
      TvHomeRow.series: await UserPreferences.getTvHomePublishSeries(),
      TvHomeRow.live: await UserPreferences.getTvHomePublishLive(),
    };
    final launcher = TvHomeLauncher.fromPackage(
      await channel.invokeMethod<String>('launcher'),
    );
    final id = playlist.id;
    final skip = excluded.toList();
    const n = TvHomePayloads.maxCards;
    var cards = <TvHomeRow, List<Map<String, Object?>>>{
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
        movies: cards[TvHomeRow.movies]!,
        series: cards[TvHomeRow.series]!,
        live: cards[TvHomeRow.live]!,
      );
    }
    // Only the artwork of what is really published is downloaded.
    final art = await _cacheArt(
      launcher.singleRow ? mixed : [for (final c in cards.values) ...c],
      const Duration(seconds: 15),
    );
    if (art.pending) _retryArt();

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
          'Rensi IPTV',
          TvHomePayloads.withArt(mixed, art.cached),
          replaces: TvHomeRow.keys,
        );
      }
      for (final row in TvHomeRow.values) {
        result[row.key] = mixed.where((c) => c['type'] == row.cardType).length;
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
            TvHomePayloads.withArt(cards[row]!, art.cached),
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
      'posters': art.cached.length,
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

  Future<int> _syncWatchNext(
    AppDatabase db,
    Playlist playlist,
    Set<String> excluded, {
    required bool hasCatalogue,
  }) async {
    final enabled = await UserPreferences.getTvHomeWatchNext();
    var items = <Map<String, Object?>>[];
    var watched = 0, resumable = 0, private = 0;
    if (hasCatalogue && enabled) {
      final history = await WatchHistoryService().getContinueWatching(
        playlist.id,
      );
      final candidates = TvHomePayloads.watchNextCandidates(history);
      watched = history.length;
      resumable = candidates.length;
      for (final h in candidates) {
        final card = await _watchNextCard(db, h, playlist, excluded);
        if (card == null) {
          private++;
          continue;
        }
        items.add(card);
        if (items.length >= TvHomePayloads.maxWatchNext) break;
      }
      // Short: Google wants the entry within 5 s of leaving the player. A
      // poster that takes longer is there for the next save.
      final art = await _cacheArt(items, const Duration(seconds: 2));
      items = TvHomePayloads.withArt(items, art.cached);
    }
    final written = (await channel.invokeMethod<int>('syncWatchNext', {
          'items': items,
          // Switched off: forget everything, including the entries the user
          // removed by hand on the launcher (kept otherwise, see native).
          'purge': !enabled,
        })) ??
        0;
    _lastWatchNext = {
      'at': _now(),
      'enabled': enabled,
      'history': watched,
      'resumable': resumable,
      'excluded': private,
      'sent': [for (final i in items) i['id']],
      'written': written,
    };
    return written;
  }

  /// Has the native side download the artwork of [cards] and returns original
  /// → `content://` address of what is ready within [timeout]. The launcher
  /// can't be trusted to load it: see TvPosterProvider.kt.
  Future<({Map<String, String> cached, bool pending})> _cacheArt(
    List<Map<String, Object?>> cards,
    Duration timeout,
  ) async {
    final urls = {
      for (final c in cards)
        if (c[TvHomePayloads.artKey] case final String url) url,
    }.toList();
    if (urls.isEmpty) return (cached: const <String, String>{}, pending: false);
    try {
      final cached = await channel.invokeMapMethod<String, String>(
        'cachePosters',
        {'urls': urls, 'timeoutMs': timeout.inMilliseconds},
      );
      return (
        cached: cached ?? const <String, String>{},
        pending: cached != null && cached.length < urls.length,
      );
    } catch (e) {
      // Cards without art are still cards.
      _lastError = '${_now()} cachePosters ${_describe(e)}';
      return (cached: const <String, String>{}, pending: false);
    }
  }

  /// Once per app session: a poster that also fails the second time waits for
  /// the next refresh of the catalogue.
  void _retryArt() {
    if (_artRetry != null) return;
    _artRetry = Timer(
      const Duration(seconds: 40),
      () => scheduleSync(watchNext: false),
    );
  }

  /// The "Seguir viendo" card of [h], or null if its category may not be
  /// shown: the history row does not carry the category, so it is read from
  /// the catalogue. A title that left the catalogue is dropped too — its card
  /// could not be opened anyway.
  Future<Map<String, Object?>?> _watchNextCard(
    AppDatabase db,
    WatchHistory h,
    Playlist playlist,
    Set<String> excluded,
  ) async {
    if (h.contentType != ContentType.series) {
      final v = await db.findMovieById(h.streamId, h.playlistId);
      if (v == null || excluded.contains(v.categoryId)) return null;
      return TvHomePayloads.watchNextCard(h, playlist);
    }
    final s = await db.findSeriesById(h.seriesId!, h.playlistId);
    if (s == null || excluded.contains(s.categoryId)) return null;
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

  Future<void> _open(TvHomeLink link) async {
    final context = appNavigatorKey.currentContext;
    final playlist = AppState.currentPlaylist;
    // Cards are published for the active playlist; a card from another one
    // (stale launcher cache) just leaves the app open on its home.
    if (context == null || playlist == null || playlist.id != link.playlistId) {
      return;
    }
    final db = getIt<AppDatabase>();
    ContentItem? item;
    switch (link.type) {
      case 'movie':
        final v = await db.findMovieById(link.id, playlist.id);
        if (v != null) {
          item = ContentItem(
            v.streamId,
            v.name,
            v.streamIcon,
            ContentType.vod,
            containerExtension: v.containerExtension,
            vodStream: v,
          );
        }
      case 'series':
        final s = await db.findSeriesById(link.id, playlist.id);
        if (s != null) {
          item = ContentItem(
            s.seriesId,
            s.name,
            s.cover ?? '',
            ContentType.series,
            seriesStream: s,
          );
        }
      case 'live':
        final l = await db.findLiveStreamById(link.id, playlist.id);
        if (l != null) {
          item = ContentItem(
            l.streamId,
            l.name,
            l.streamIcon,
            ContentType.liveStream,
            liveStream: l,
          );
        }
    }
    if (item == null || !context.mounted) return;
    // Both go through the parental PIN gate.
    if (link.play) {
      await playByContentType(context, item);
    } else {
      await navigateByContentType(context, item);
    }
  }

  @visibleForTesting
  void resetForTest() {
    _started = false;
    _homeOwner = null;
    _pendingLink = null;
    _debounce?.cancel();
    _artRetry?.cancel();
    _artRetry = null;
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
  _ResumeObserver(this.onResumed);
  final Future<void> Function() onResumed;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(onResumed());
  }
}
