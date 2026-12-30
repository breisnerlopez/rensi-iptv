import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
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

/// Pure builders for what is sent to the native side. Kept free of I/O so the
/// rules (what is published, in which order, with which link) are unit-tested.
class TvHomePayloads {
  static const maxCards = 20;
  static const maxWatchNext = 10;

  static Map<String, Object?> movie(VodStream v, String playlistId) => {
        'id': 'movie:${v.streamId}',
        'type': 'movie',
        'title': v.name,
        'poster': v.streamIcon,
        'link': TvHomeLink(playlistId: playlistId, type: 'movie', id: v.streamId)
            .toUri(),
      };

  static Map<String, Object?> series(SeriesStream s, String playlistId) => {
        'id': 'series:${s.seriesId}',
        'type': 'series',
        'title': s.name,
        'poster': s.cover ?? '',
        if ((s.plot ?? '').isNotEmpty) 'description': s.plot,
        'link':
            TvHomeLink(playlistId: playlistId, type: 'series', id: s.seriesId)
                .toUri(),
      };

  static Map<String, Object?> live(LiveStream l, String playlistId) => {
        'id': 'live:${l.streamId}',
        'type': 'live',
        'title': l.name,
        'poster': l.streamIcon,
        'link': TvHomeLink(playlistId: playlistId, type: 'live', id: l.streamId)
            .toUri(),
      };

  /// "Seguir viendo": the same rules as the in-app rail (resumable only, one
  /// card per series), newest first, capped.
  static List<Map<String, Object?>> watchNext(List<WatchHistory> history) {
    final items = collapseSeriesByLatest(resumableFrom(history));
    final out = <Map<String, Object?>>[];
    for (final h in items) {
      final isSeries = h.contentType == ContentType.series;
      // A series row without its series id can't be reopened from outside.
      if (isSeries && (h.seriesId == null || h.seriesId!.isEmpty)) continue;
      out.add({
        'id': 'wn:${h.playlistId}:${h.streamId}',
        'type': isSeries ? 'episode' : 'movie',
        'title': h.title,
        'poster': h.imagePath ?? '',
        'positionMs': h.watchDuration?.inMilliseconds ?? 0,
        'durationMs': h.totalDuration?.inMilliseconds ?? 0,
        'lastEngagementMs': h.lastWatched.millisecondsSinceEpoch,
        'link': TvHomeLink(
          playlistId: h.playlistId,
          type: isSeries ? 'series' : 'movie',
          id: isSeries ? h.seriesId! : h.streamId,
          play: !isSeries,
        ).toUri(),
      });
      if (out.length >= maxWatchNext) break;
    }
    return out;
  }
}

/// The rows Rensi can publish, with the stable key the launcher knows them by.
enum TvHomeRow {
  movies('rensi.movies'),
  series('rensi.series'),
  live('rensi.live');

  final String key;
  const TvHomeRow(this.key);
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
  bool _homeReady = false;
  TvHomeLink? _pendingLink;
  Timer? _debounce;
  Future<void>? _running;
  bool? _supported;

  /// Row titles, set by the UI layer so they follow the app language.
  String Function(TvHomeRow row) rowTitle = _defaultTitle;

  static String _defaultTitle(TvHomeRow row) => switch (row) {
        TvHomeRow.movies => 'Rensi · Películas',
        TvHomeRow.series => 'Rensi · Series',
        TvHomeRow.live => 'Rensi · TV en vivo',
      };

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
    try {
      _onLink(await channel.invokeMethod<String>('takeInitialLink'));
    } catch (_) {}
    // Keep "Seguir viendo" fresh as the user watches.
    EventBus().on<dynamic>('history_changed').listen((_) => scheduleSync());
  }

  /// Called by the home screen once a playlist is loaded and navigation is
  /// possible: publishes the rows and opens a card that launched the app.
  void onHomeReady() {
    _homeReady = true;
    // Ask first, schedule after: off Android TV no timer is ever created (a
    // pending timer would also fail every widget test that mounts the home).
    unawaited(isSupported().then((ok) {
      if (ok && _homeReady) scheduleSync();
    }));
    final link = _pendingLink;
    if (link != null) {
      _pendingLink = null;
      unawaited(_open(link));
    }
  }

  /// The home screen went away (playlist switch / back to the list).
  void onHomeGone() {
    _homeReady = false;
    _debounce?.cancel();
  }

  void _onLink(String? raw) {
    final link = TvHomeLink.tryParse(raw);
    if (link == null) return;
    if (_homeReady) {
      unawaited(_open(link));
    } else {
      _pendingLink = link;
    }
  }

  /// Debounced: several triggers in a burst (history saves, settings toggles)
  /// collapse into one provider write.
  void scheduleSync({Duration delay = const Duration(seconds: 2)}) {
    if (_supported != true) return;
    _debounce?.cancel();
    _debounce = Timer(delay, () => unawaited(sync()));
  }

  /// Publish/remove rows to match the settings. Safe to call at any time;
  /// overlapping calls share one run. Returns what was published per row.
  Future<Map<String, int>> sync() async {
    final running = _running;
    if (running != null) {
      await running;
    }
    final completer = Completer<void>();
    _running = completer.future;
    try {
      return await _sync();
    } catch (_) {
      // A launcher row must never break the app.
      return const {};
    } finally {
      _running = null;
      completer.complete();
    }
  }

  Future<Map<String, int>> _sync() async {
    if (!await isSupported()) return const {};
    final playlist = AppState.currentPlaylist;
    final result = <String, int>{};
    final want = {
      TvHomeRow.movies: await UserPreferences.getTvHomePublishMovies(),
      TvHomeRow.series: await UserPreferences.getTvHomePublishSeries(),
      TvHomeRow.live: await UserPreferences.getTvHomePublishLive(),
    };
    // Only Xtream catalogues live in the tables these rows read. For any other
    // state (no playlist, M3U) the rows are removed rather than left stale.
    final canPublish =
        playlist != null && playlist.type == PlaylistType.xtream;

    // Hidden and PIN-locked categories never reach the launcher.
    final excluded = <String>{
      ...await UserPreferences.getHiddenCategories(),
      ...await UserPreferences.getLockedCategories(),
    }.toList();
    final db = getIt<AppDatabase>();

    for (final row in TvHomeRow.values) {
      var programs = const <Map<String, Object?>>[];
      if (canPublish && want[row] == true) {
        final id = playlist.id;
        const n = TvHomePayloads.maxCards;
        programs = switch (row) {
          TvHomeRow.movies => (await db.getTvHomeMovies(id,
                  limit: n, excludedCategoryIds: excluded))
              .map((v) => TvHomePayloads.movie(v, id))
              .toList(),
          TvHomeRow.series => (await db.getTvHomeSeries(id,
                  limit: n, excludedCategoryIds: excluded))
              .map((s) => TvHomePayloads.series(s, id))
              .toList(),
          TvHomeRow.live => (await db.getTvHomeLive(id,
                  limit: n, excludedCategoryIds: excluded))
              .map((l) => TvHomePayloads.live(l, id))
              .toList(),
        };
      }
      if (programs.isEmpty) {
        await channel.invokeMethod('removeChannel', {'key': row.key});
        result[row.key] = 0;
      } else {
        result[row.key] = (await channel.invokeMethod<int>('syncChannel', {
              'key': row.key,
              'name': rowTitle(row),
              'appLink': 'rensi://open',
              'programs': programs,
            })) ??
            0;
      }
    }

    var watchNext = const <Map<String, Object?>>[];
    if (canPublish && await UserPreferences.getTvHomeWatchNext()) {
      final history =
          await WatchHistoryService().getContinueWatching(playlist.id);
      watchNext = TvHomePayloads.watchNext(history);
    }
    result['watchNext'] = (await channel
            .invokeMethod<int>('syncWatchNext', {'items': watchNext})) ??
        0;
    return result;
  }

  /// What the launcher currently holds (rows → card count, Watch Next count).
  Future<Map<String, dynamic>> status() async {
    if (!await isSupported()) return const {'supported': false};
    try {
      final raw = await channel.invokeMapMethod<String, dynamic>('status');
      return raw ?? const {'supported': false};
    } catch (_) {
      return const {'supported': false};
    }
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
          item = ContentItem(v.streamId, v.name, v.streamIcon, ContentType.vod,
              containerExtension: v.containerExtension, vodStream: v);
        }
      case 'series':
        final s = await db.findSeriesById(link.id, playlist.id);
        if (s != null) {
          item = ContentItem(
              s.seriesId, s.name, s.cover ?? '', ContentType.series,
              seriesStream: s);
        }
      case 'live':
        final l = await db.findLiveStreamById(link.id, playlist.id);
        if (l != null) {
          item = ContentItem(
              l.streamId, l.name, l.streamIcon, ContentType.liveStream,
              liveStream: l);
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
    _homeReady = false;
    _pendingLink = null;
    _debounce?.cancel();
    _supported = null;
    rowTitle = _defaultTitle;
  }

  @visibleForTesting
  set supportedForTest(bool value) => _supported = value;
}
