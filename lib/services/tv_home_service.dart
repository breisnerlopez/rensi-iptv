import 'dart:async';
import 'dart:convert';
import 'dart:collection';
import 'dart:io' show Platform;
import 'dart:math' show max, min;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/controllers/active_playlist_controller.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/m3u_series.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/series.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/security/network_policy.dart';
import 'package:rensi_iptv/screens/m3u/m3u_home_screen.dart';
import 'package:rensi_iptv/screens/m3u/series/m3u_episode_screen.dart';
import 'package:rensi_iptv/screens/m3u/series/m3u_series_screen.dart';
import 'package:rensi_iptv/screens/series/episode_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_home_screen.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';
import 'package:rensi_iptv/repositories/prefs/core_prefs.dart';
import 'package:rensi_iptv/services/live/live_favorites.dart';
import 'package:rensi_iptv/services/live/live_recents.dart';
import 'package:rensi_iptv/services/live/live_rules.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/utils/adult_content.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';
import 'package:rensi_iptv/utils/navigate_by_content_type.dart';
import 'package:rensi_iptv/widgets/loading_widget.dart';
import 'package:rensi_iptv/services/drive/drive_link.dart';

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
  /// so what a sideloaded app adds to the system's Watch Next is probably not
  /// shown.
  bool get singleRow => this == googleTv;

  /// What was left unfinished gets a row of its own. Only the classic launcher
  /// is known to show the system's Watch Next, and Google TV starts its single
  /// row with it: any other may have no place for it at all.
  bool get resumeRow => this == other;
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

  /// Google TV takes no more than this many per app.
  static const maxWatchNextGoogleTv = 5;

  /// How many places of the single row go to titles left unfinished…
  static const maxResume = 6;

  /// …and how many to live channels when films and series could fill the rest.
  static const maxLiveInMix = 6;

  /// How many of the channels watched last go before the favourites, which
  /// would otherwise be pushed out of the row by a long evening of zapping.
  static const maxRecentLiveFirst = 3;

  /// How many favourite channels are looked up at most.
  static const maxLiveFavourites = 60;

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
    // An M3U playlist has them in its own address, if anywhere.
    final source = Uri.tryParse(playlist.url ?? '')?.queryParameters;
    for (final secret in [
      playlist.username,
      playlist.password,
      source?['username'],
      source?['password'],
    ]) {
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

  /// Key of what a channel is known by in the user's rules ([LiveRules.keyOf]):
  /// with it the native side takes a hidden or locked channel off the home
  /// screen at once, and leaves it off when it puts the cards back on its own.
  /// Not shown anywhere.
  static const channelKey = 'channel';

  /// Key of the group of an M3U title that has no category to go by. Only for
  /// [forAdults]; it is not published either.
  static const groupKey = 'group';

  /// A title that says it is for adults, by its name or by its group's.
  static bool forAdults(Map<String, Object?> card) =>
      isAdultTitle('${card['title']}') ||
      isAdultCategory(card[groupKey] as String?);

  static String? _art(String? url) {
    final uri = Uri.tryParse(url ?? '');
    return uri != null && (uri.isScheme('http') || uri.isScheme('https'))
        ? upgradeSecureService(url!)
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
              if (e.key != artKey && e.key != groupKey) e.key: e.value,
            'poster': images[card['id']] ?? card['poster'],
          },
      ];

  /// One row for the launchers that show a single one, in the order the owner
  /// of the TV asked for: what the user was watching ([resume], newest first),
  /// then live TV ([live], already in the order of [liveFirst]), then the
  /// newest films and then the newest series. A list that runs out leaves its
  /// places to the others, and nothing is there twice: a title being watched
  /// is not repeated as new.
  static List<Map<String, Object?>> combined({
    List<Map<String, Object?>> resume = const [],
    required List<Map<String, Object?>> movies,
    required List<Map<String, Object?>> series,
    required List<Map<String, Object?>> live,
  }) {
    final first = _distinct(resume).take(maxResume).toList();
    final shown = {
      for (final card in first) ...[card['id'], card['about']],
    };
    List<Map<String, Object?>> fresh(List<Map<String, Object?>> list) => [
          for (final card in _distinct(list))
            if (shown.add(card['id'])) card,
        ];
    final channels = fresh(live), films = fresh(movies), shows = fresh(series);
    final free = maxCards - first.length;
    final vod = films.length + shows.length;
    final liveCount = [
      channels.length,
      // The reserved places, or all that films and series leave empty.
      vod >= free - maxLiveInMix ? maxLiveInMix : free - vod,
    ].reduce(min);
    final vodCount = min(vod, free - liveCount);
    // Half each, films first; what one can't fill goes to the other.
    final filmCount = min(
      films.length,
      max((vodCount + 1) ~/ 2, vodCount - shows.length),
    );
    return [
      ...first,
      ...channels.take(liveCount),
      ...films.take(filmCount),
      ...shows.take(vodCount - filmCount),
    ];
  }

  static Iterable<Map<String, Object?>> _distinct(
    Iterable<Map<String, Object?>> cards,
  ) {
    final seen = <Object?>{};
    return [
      for (final card in cards)
        if (seen.add(card['id'])) card,
    ];
  }

  /// The live channels of the home screen, at most [limit]: the last ones
  /// watched ([recents], newest first) and the favourites ([favourites], in
  /// the user's order), each once. The first [maxRecentLiveFirst] recents go
  /// ahead, then the favourites, then the older recents.
  ///
  /// Only a user with neither gets the first channels of the list ([provider]),
  /// so that a new installation has something to show: next to a favourite
  /// they would be noise (many lists start with separators and test channels).
  static List<Map<String, Object?>> liveFirst({
    required List<Map<String, Object?>> recents,
    required List<Map<String, Object?>> favourites,
    required List<Map<String, Object?>> provider,
    int limit = maxCards,
  }) {
    final chosen = _distinct([
      ...recents.take(maxRecentLiveFirst),
      ...favourites,
      ...recents.skip(maxRecentLiveFirst),
    ]);
    return (chosen.isEmpty ? _distinct(provider) : chosen).take(limit).toList();
  }

  /// The name of a title for the launcher (`setContentId`): the same one in the
  /// rows and in Watch Next, and different in each playlist, whose ids are all
  /// small numbers. [show] for an episode, whose id may be just its number.
  static String contentId(
    String type,
    String playlistId,
    String id, {
    String? show,
  }) =>
      [type, playlistId, if (show != null) show, id].join(':');

  static Map<String, Object?> movie(VodStream v, Playlist playlist) => {
        'id': 'movie:${v.streamId}',
        'contentId': contentId('movie', playlist.id, v.streamId),
        'type': 'movie',
        'playlist': playlist.id,
        'category': v.categoryId,
        'title': scrubTitle(v.name),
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
        'contentId': contentId('series', playlist.id, s.seriesId),
        'type': 'series',
        'playlist': playlist.id,
        'category': s.categoryId,
        'title': scrubTitle(s.name),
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
        'contentId': contentId('live', playlist.id, l.streamId),
        'type': 'live',
        'playlist': playlist.id,
        'category': l.categoryId,
        channelKey: l.streamId,
        'title': scrubTitle(l.name),
        'poster': safePoster(l.streamIcon, playlist),
        artKey: _art(l.streamIcon),
        'link': TvHomeLink(
          playlistId: playlist.id,
          type: 'live',
          id: l.streamId,
        ).toUri(),
      };

  /// A film or a channel of an M3U playlist.
  static Map<String, Object?> m3u(M3uItem item, Playlist playlist) {
    final type = item.contentType == ContentType.vod ? 'movie' : 'live';
    return {
      'id': '$type:${item.id}',
      'contentId': contentId(type, playlist.id, item.id),
      'type': type,
      'playlist': playlist.id,
      'category': item.categoryId,
      if (type == 'live')
        channelKey: EpgChannelRef.m3uKey(item.tvgId, item.name),
      'title': scrubTitle(item.name ?? ''),
      'poster': safePoster(item.tvgLogo, playlist),
      artKey: _art(item.tvgLogo),
      groupKey: groupOf(item),
      'link': TvHomeLink(playlistId: playlist.id, type: type, id: item.id)
          .toUri(),
    };
  }

  /// Both ways a list has of saying it (`group-title`, `#EXTGRP`).
  static String groupOf(M3uItem? item) =>
      [item?.groupTitle, item?.groupName].nonNulls.join(' | ');

  static Map<String, Object?> m3uSeries(M3uSerie s, Playlist playlist) => {
        'id': 'series:${s.seriesId}',
        'contentId': contentId('series', playlist.id, s.seriesId),
        'type': 'series',
        'playlist': playlist.id,
        'category': s.categoryId,
        'title': scrubTitle(s.name),
        'poster': safePoster(s.cover, playlist),
        artKey: _art(s.cover),
        'link': TvHomeLink(
          playlistId: playlist.id,
          type: 'series',
          id: s.seriesId,
        ).toUri(),
      };

  /// The episodes of an M3U playlist have no id but their address, which may
  /// hold the subscription: in links and cards they go by their number.
  static String m3uEpisodeId(M3uEpisode e) =>
      '${e.seasonNumber}.${e.episodeNumber}';

  static List<M3uEpisode> inOrder(List<M3uEpisode> episodes) => [...episodes]
    ..sort((a, b) {
      final season = a.seasonNumber.compareTo(b.seasonNumber);
      return season != 0 ? season : a.episodeNumber.compareTo(b.episodeNumber);
    });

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
      if (!resume && !(isSeries && h.isWatched)) continue;
      if (isSeries) seenSeries.add(seriesId);
      out.add(TvHomeResume(h, next: !resume));
    }
    return out;
  }

  /// The one after [episodeId]; [episodes] in the order they are watched.
  static T? episodeAfter<T>(
    List<T> episodes,
    String episodeId,
    String Function(T) idOf,
  ) {
    final i = episodes.indexWhere((e) => idOf(e) == episodeId);
    return i < 0 || i + 1 >= episodes.length ? null : episodes[i + 1];
  }

  /// [show] and [episode] complete an episode's card: Google asks for the name
  /// of the show as title, plus season and episode numbers. With [next],
  /// [episode] is not the one in [h] but the one that follows, unwatched.
  /// [id] is that of the title when the history knows it by another.
  static Map<String, Object?> watchNextCard(
    WatchHistory h,
    Playlist playlist, {
    TvHomeShow? show,
    TvHomeEpisode? episode,
    String? id,
    String? category,
    bool next = false,
  }) {
    assert(!next || episode != null);
    final isSeries = h.contentType == ContentType.series;
    final name = scrubTitle(show?.name.trim() ?? '');
    final image = _art(show?.cover) ?? h.imagePath;
    final streamId = episode?.id ?? id ?? h.streamId;
    final seriesId = show?.id ?? h.seriesId;
    final title = scrubTitle(next ? episode!.title : h.title);
    return {
      'id': '$resumeIdPrefix:${h.playlistId}:'
          // Only unique within its show.
          '${episode?.numbered == true ? '$seriesId:' : ''}$streamId',
      'contentId': isSeries
          ? contentId('episode', h.playlistId, streamId, show: seriesId)
          : contentId('movie', h.playlistId, streamId),
      'type': isSeries ? 'episode' : 'movie',
      'playlist': h.playlistId,
      'category': show?.category ?? category,
      'title': name.isEmpty ? title : name,
      if (name.isNotEmpty) 'episodeTitle': title,
      if (episode != null) 'season': episode.season,
      if (episode != null) 'episode': episode.number,
      'poster': safePoster(image, playlist),
      artKey: _art(image),
      if (next) 'next': true,
      if (!next) 'positionMs': h.watchDuration?.inMilliseconds ?? 0,
      if (!next) 'durationMs': h.totalDuration?.inMilliseconds ?? 0,
      'lastEngagementMs': h.lastWatched.millisecondsSinceEpoch,
      // The catalogue card of the same title, see [combined].
      'about': isSeries ? 'series:$seriesId' : 'movie:$streamId',
      'link': TvHomeLink(
        playlistId: h.playlistId,
        type: isSeries ? 'episode' : 'movie',
        id: streamId,
        seriesId: isSeries ? seriesId : null,
        play: true,
      ).toUri(),
    };
  }
}

/// A show and one of its episodes, from an Xtream or an M3U catalogue.
typedef TvHomeShow = ({
  String id,
  String name,
  String? cover,
  String? category,
});
typedef TvHomeEpisode = ({
  String id,
  String title,
  int season,
  int number,

  /// [id] is its number, see [TvHomePayloads.m3uEpisodeId].
  bool numbered,
});

/// The rows Rensi can publish, with the stable key the launcher knows them by.
enum TvHomeRow {
  movies('rensi.movies'),
  series('rensi.series'),
  live('rensi.live');

  final String key;
  const TvHomeRow(this.key);

  /// The row that holds every type together (see [TvHomeLauncher.singleRow]).
  static const combinedKey = 'rensi.home';

  /// The row of what was left unfinished (see [TvHomeLauncher.resumeRow]).
  static const resumeKey = 'rensi.resume';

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

  /// Hay un Inicio en pantalla y se puede navegar (en cualquier plataforma).
  final ValueNotifier<bool> homeReady = ValueNotifier(false);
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

  /// What the next of those has to bring up to date.
  bool _playbackRows = false, _playbackWatchNext = false;

  /// Whether the app may be used right now; completes when it is unlocked, with
  /// false if the user gave up. For a PIN asked for on opening the app: whoever
  /// has one sets this (`appUnlocked = AppLock.opened`), and nothing that took a
  /// while to load is played underneath.
  Future<bool> Function() appUnlocked = _alwaysUnlocked;
  static Future<bool> _alwaysUnlocked() async => true;

  /// How many times the app has been left.
  int _exits = 0;

  /// Shows whose episodes the panel was asked for lately, to no avail. Any app
  /// can send us a link: it must not turn into a request each time.
  final Map<String, DateTime> _asked = {};
  static const _askAgain = Duration(minutes: 5);

  /// HOME was pressed or the TV is going to sleep: the process, or the engine
  /// (after BACK), may not be there in two seconds.
  bool _away = false;

  /// Goes up with every [_withdraw]: what a sync under way had already read may
  /// include what was just taken off.
  int _withdrawals = 0;

  /// A sync failed; repeated when the app comes back.
  bool _failed = false;

  /// Cards pressed, one after another; only the last one is opened.
  int _linkTurn = 0;
  Future<void> _opening = Future.value();

  // What the last runs did, for [diagnostics]. No titles, no addresses.
  int _historyEvents = 0;
  Map<String, Object?> _lastRows = const {};
  Map<String, Object?> _lastWatchNext = const {};
  String? _lastError;

  /// Row titles, in the app's language.
  String Function(TvHomeRow row) rowTitle = _defaultTitle;

  static String _defaultTitle(TvHomeRow row) {
    final loc = TvHomeTexts.current().loc;
    return switch (row) {
      TvHomeRow.movies => loc.tv_home_row_movies,
      TvHomeRow.series => loc.tv_home_row_series,
      TvHomeRow.live => loc.tv_home_row_live,
    };
  }

  /// Playback of a received cast or of a download swaps a throw-away playlist
  /// (`__cast__…`, `__offline__`) into [AppState.currentPlaylist] and restores
  /// the user's one afterwards. It says nothing about what the home screen of
  /// the TV should show, so nothing is published or removed while it is set.
  static bool isTemporaryPlaylist(Playlist playlist) =>
      playlist.id.startsWith('__') && !DriveLink.isListed(playlist);

  /// The row of [TvHomeLauncher.singleRow]. Google TV titles it with the name of
  /// the app and ignores this one.
  static String _singleRowTitle(
    TvHomeTexts texts,
    List<Map<String, Object?>> cards,
  ) =>
      cards.every(
        (c) => '${c['id']}'.startsWith('${TvHomePayloads.resumeIdPrefix}:'),
      )
          ? texts.loc.gtv_row_resume
          : texts.loc.gtv_row_title;

  /// Those that the single row takes the place of.
  static final _otherRows = [...TvHomeRow.keys, TvHomeRow.resumeKey];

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
      switch (call.method) {
        case 'onLink':
          _onLink(call.arguments as String?);
        case 'resync':
          return _resync();
      }
      return null;
    });
    // The Flutter engine outlives the Activity (audio_service caches it): after
    // BACK, a card relaunches the Activity into this same isolate and start()
    // does not run again, so the link is also collected on every resume. The
    // native side hands each link out once.
    final observer = _resumeObserver =
        _ResumeObserver(onResumed: _onAppResumed, onLeft: _onAppLeft);
    WidgetsBinding.instance.addObserver(observer);
    // Watching only moves "Seguir viendo" (the player reports every ~20 s);
    // the rows change when the catalogue does.
    _subs.add(
      EventBus()
          .on<dynamic>('history_changed')
          .listen((_) {
        _historyEvents++;
        unawaited(_PrivateTitles.savedByPlayer());
        _onWatched(watchNext: true);
      }),
    );
    // A channel was watched for a while: it opens the live part of the row.
    // One more at every change of channel, so it waits like the saves above.
    _subs.add(
      EventBus()
          .on<dynamic>(LiveRecents.changedEvent)
          .listen((_) => _onWatched(rows: true)),
    );
    // A favourite channel was added, taken off or moved.
    _subs.add(
      EventBus()
          .on<dynamic>('favorites_changed')
          .listen((_) => scheduleSync(watchNext: false)),
    );
    _subs.add(
      EventBus()
          .on<dynamic>('catalogue_changed')
          .listen((_) {
        _artRetries = 0;
        scheduleSync(watchNext: false);
      }),
    );
    // A channel was hidden or locked: its card must go.
    _subs.add(
      EventBus()
          .on<dynamic>(LiveRules.changedEvent)
          .listen((id) => unawaited(_channelsChanged(id))),
    );
    PlayerState.incognito.addListener(_onIncognito);
    // It may bring hidden or locked categories.
    _subs.add(
      EventBus()
          .on<dynamic>('backup_restored')
          .listen((_) => unawaited(categoriesChanged())),
    );
    await _takePendingLink();
  }

  /// The periodic job (TvHomeKeeper.kt) found the app alive: what it should
  /// publish is read again from the database. False if that can't be done now,
  /// and then the job puts back what was last published.
  Future<bool> _resync() async {
    final playlist = AppState.currentPlaylist;
    if (_homeOwner == null ||
        playlist == null ||
        isTemporaryPlaylist(playlist)) {
      return false;
    }
    await sync();
    return !_failed;
  }

  /// Like [categoriesChanged], for the channels hidden or locked one by one in
  /// the playlist [playlistId]: they leave at once and natively, on record, so
  /// that closing the app right away does not leave them there. The sync that
  /// follows fills their places, or brings back the one that was given back.
  ///
  /// The same event follows a category locked from En vivo, so those go too;
  /// and whoever sends it without saying which playlist means the active one.
  Future<void> _channelsChanged(Object? playlistId) async {
    if (_supported != true) return;
    final id = playlistId is String ? playlistId : AppState.currentPlaylist?.id;
    if (id != null) {
      final rules = await LiveRules.load(id);
      final private = {...rules.hidden, ...rules.locked};
      if (private.isNotEmpty) {
        await _withdraw({'channelsOf': id, 'channels': [...private]});
      }
    }
    final excluded = await _excludedCategories();
    if (excluded.isNotEmpty) await _withdraw({'categories': [...excluded]});
    scheduleSync(watchNext: false);
  }

  void _onIncognito() {
    if (PlayerState.incognito.value) unawaited(incognitoStarted());
  }

  /// The player went private in the middle of something. What it had already
  /// left behind is local and stays (the history saved so far), but nothing
  /// of it may remain on the home screen of the TV, where it went seconds ago:
  ///
  ///  - a channel leaves «Recientes», which is where its card comes from (the
  ///    ten seconds that put it there may have passed already);
  ///  - a film or a show leaves the rows and Watch Next at once, and is not
  ///    published again until the player saves some of it without incognito
  ///    and is closed ([_PrivateTitles]).
  ///
  /// Not through [_onWatched]: with the player open that could wait minutes.
  @visibleForTesting
  Future<void> incognitoStarted() async {
    final item = PlayerState.currentContent;
    final playlist = AppState.currentPlaylist;
    if (_supported != true || item == null || playlist == null) return;
    if (item.contentType == ContentType.liveStream) {
      // Under its own playlist, as it was saved: with every source together the
      // channel may not be of the active one.
      final own = item.liveStream?.playlistId ?? item.m3uItem?.playlistId;
      await LiveRecents.remove(own ?? playlist.id, LiveRules.keyOf(item));
      scheduleSync(watchNext: false, delay: Duration.zero);
      return;
    }
    final seriesId = item.seriesStream?.seriesId ?? item.seriesId;
    await _PrivateTitles.add(
      playlist.id,
      {item.id, ?item.m3uItem?.id},
      seriesId,
    );
    await _withdraw({
      'resume': await _resumeKeys(
        WatchHistory(
          playlistId: playlist.id,
          contentType: item.contentType,
          // As the player saves it.
          streamId: item.m3uItem?.id ?? item.id,
          seriesId: seriesId,
          lastWatched: DateTime.now(),
          title: '',
        ),
      ),
    });
    scheduleSync(delay: Duration.zero);
  }

  void _onWatched({bool rows = false, bool watchNext = false}) {
    if (_supported != true) return;
    _playbackRows |= rows;
    _playbackWatchNext |= watchNext;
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
    final rows = _playbackRows, watchNext = _playbackWatchNext;
    _playbackRows = _playbackWatchNext = false;
    scheduleSync(rows: rows, watchNext: watchNext, delay: delay);
  }

  /// The position the player saves right now must not wait, nor anything that
  /// was already waiting.
  void _onAppLeft(AppLifecycleState state) {
    _away = true;
    if (state == AppLifecycleState.paused) _exits++;
    _lastPlaybackSync = null;
    if (_playbackSync != null) _syncPlayback();
    if (_debounce?.isActive ?? false) scheduleSync(rows: false, watchNext: false);
  }

  Future<void> _onAppResumed() async {
    _away = false;
    if (_failed) scheduleSync();
    await _takePendingLink();
  }

  /// A category was hidden, locked or given back. What may no longer be shown
  /// leaves the home screen at once and natively, not with the next sync: that
  /// one needs the app to stay open for a moment, this one does not.
  Future<void> categoriesChanged() async {
    if (_supported != true) return;
    final excluded = await _excludedCategories();
    if (excluded.isNotEmpty) await _withdraw({'categories': [...excluded]});
    scheduleSync();
  }

  /// The PIN, or what it protects, was changed. With the whole app behind it
  /// ([homeScreenLocked]) nothing may stay on the home screen, and that does
  /// not wait for the usual delay.
  ///
  /// Taken off natively and on record first: [sync] writes nothing without a
  /// home on screen, and the record is what is put back when the app is not
  /// running.
  Future<void> privacyChanged() async {
    if (_supported != true) return;
    if (await homeScreenLocked()) {
      _closedByLock = true;
      await _withdraw({'everything': true});
    }
    await sync();
  }

  /// [privacyChanged] closed the native record, which refuses every card until
  /// a playlist is opened again ([_playlistOpened]).
  bool _closedByLock = false;

  /// «Pedir el PIN al abrir Rensi» is on: whoever may not open the app must not
  /// read on the home screen of the TV what is watched in it either. It does
  /// not matter whether the PIN has been given in this session; the home screen
  /// is there for everybody, also after the app is closed.
  ///
  /// Then nothing is published at all: no row cards and no Watch Next. A card
  /// without its title would say nothing, and its artwork says the same.
  ///
  /// The answer is also left where the native side reads it ([tvHomeAppLocked]):
  /// it puts the cards back without Flutter and can't read the PIN.
  static Future<bool> homeScreenLocked() async {
    final locked = await _appBehindPin();
    if (await tvHomeAppLocked.readOrNull() != locked) {
      await tvHomeAppLocked.write(locked);
    }
    return locked;
  }

  static Future<bool> _appBehindPin() async {
    if (!(await parentalScopePref.read()).contains(ParentalScope.app.name)) {
      return false;
    }
    try {
      // Without a PIN the setting protects nothing (a restored backup).
      return await ParentalService.instance.hasPin();
    } catch (_) {
      // Can't tell: better an empty row than a title where it should not be.
      return true;
    }
  }

  /// History was deleted: all of it, or just [one] title.
  Future<void> historyDeleted([WatchHistory? one]) async {
    if (_supported != true) return;
    await _withdraw(
      one == null
          ? {'allResume': true}
          : {'resume': await _resumeKeys(one)},
    );
    // What comes next: an older episode, or the title among the new ones.
    scheduleSync();
  }

  /// What the card of [h] may be known by, as its `id` or its `about`.
  static Future<List<String>> _resumeKeys(WatchHistory h) async {
    final playlist = AppState.currentPlaylist;
    final own = [
      '${TvHomePayloads.resumeIdPrefix}:${h.playlistId}:${h.streamId}',
      if (h.contentType == ContentType.series && h.seriesId != null)
        'series:${h.seriesId}',
    ];
    if (playlist == null || playlist.id != h.playlistId) return own;
    try {
      return [
        ...own,
        ...await _Catalogue.of(playlist, const {}).otherResumeKeys(h),
      ];
    } catch (_) {
      return own;
    }
  }

  /// A playlist was deleted, whether or not it is the one published. No sync:
  /// the home of the next playlist does it.
  Future<void> playlistDeleted(String playlistId) async {
    // Stops right now whoever is publishing them.
    _withdrawals++;
    if (!await isSupported()) return;
    if (_pendingLink?.playlistId == playlistId) _pendingLink = null;
    await _withdraw({'playlist': playlistId});
  }

  /// From now on the native side takes cards of this playlist again. After a
  /// withdrawal it refuses them, however late they arrive.
  Future<void> _playlistOpened() async {
    final playlist = AppState.currentPlaylist;
    if (playlist == null || isTemporaryPlaylist(playlist)) return;
    try {
      await channel.invokeMethod('playlistOpened', {'playlist': playlist.id});
    } catch (e) {
      _lastError = '${_now()} playlistOpened ${_describe(e)}';
    }
  }

  Future<void> _withdraw(Map<String, Object?> what) async {
    _withdrawals++;
    try {
      await channel.invokeMethod('withdraw', what);
    } catch (e) {
      // It is on record natively and will be tried again there.
      _lastError = '${_now()} withdraw ${_describe(e)}';
    }
  }

  /// Hidden, behind the PIN, or for adults by its name: whoever walks past the
  /// TV sees its home screen, and nobody has asked for those to be there.
  static Future<Set<String>> _excludedCategories() async {
    final playlist = AppState.currentPlaylist;
    final all = playlist == null
        ? null
        : await getIt<AppDatabase>().getAllCategoriesByPlaylist(playlist.id);
    return {
      ...await UserPreferences.getHiddenCategories(),
      ...await UserPreferences.getLockedCategories(),
      for (final list in [...?all?.values])
        for (final c in list)
          if (isAdultCategory(c.categoryName)) c.categoryId,
    };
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
    homeReady.value = true;
    // Ask first, schedule after: off Android TV no timer is ever created (a
    // pending timer would also fail every widget test that mounts the home).
    unawaited(
      isSupported().then((ok) {
        if (!ok || !identical(_homeOwner, owner)) return;
        unawaited(_playlistOpened());
        scheduleSync();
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
    homeReady.value = false;
    _debounce?.cancel();
    _artRetry?.cancel();
    _artRetry = null;
    _artRetries = 0;
    _playbackSync?.cancel();
    _playbackSync = null;
    _playbackRows = _playbackWatchNext = false;
    _dueRows = _dueWatchNext = false;
    if (_supported == true) unawaited(_withdrawIfClosed());
  }

  /// The user left the playlist to choose another one (Ajustes › lista de
  /// reproducción), which is as close as Rensi gets to signing out: until one is
  /// open there is nothing to publish. A refresh, or a change of playlist from a
  /// card, also takes the home away but the app still has a playlist to go to.
  Future<void> _withdrawIfClosed() async {
    if (await UserPreferences.getLastPlaylist() != null) return;
    if (_homeOwner == null) await _withdraw({'everything': true});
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
    _debounce = Timer(_away ? const Duration(milliseconds: 200) : delay, () {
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
      final result = await _sync(rows: rows, watchNext: watchNext);
      _failed = false;
      return result;
    } catch (e) {
      _failed = true;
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
    // First of all, and also when nothing is published below: it leaves the
    // answer where the native side reads it (a backup restored with no home
    // on screen may have put the app behind its PIN).
    final locked = await homeScreenLocked();
    final playlist = AppState.currentPlaylist;
    // Without a home on screen, or under a throw-away playlist, there is no
    // statement about what the launcher should hold: leave it exactly as is.
    // (Removing here used to wipe every row each time a cast was received.)
    if (_homeOwner == null ||
        playlist == null ||
        isTemporaryPlaylist(playlist)) {
      return const {};
    }
    // Hidden, PIN-locked and adult categories never reach the launcher.
    final withdrawals = _withdrawals;
    final excluded = await _excludedCategories();
    if (!locked && _closedByLock) {
      _closedByLock = false;
      await _playlistOpened();
    }
    final catalogue = _Catalogue.of(playlist, excluded);
    final launcher = TvHomeLauncher.fromPackage(
      await channel.invokeMethod<String>('launcher'),
    );
    // What is being watched opens the single row: both change together.
    final withRows = rows || launcher.singleRow;
    final resume = watchNext || launcher.singleRow || launcher.resumeRow
        ? await _resumeCards(catalogue, locked: locked)
        : const <Map<String, Object?>>[];
    final items = [
      ...resume.take(
        launcher.singleRow
            ? TvHomePayloads.maxWatchNextGoogleTv
            : TvHomePayloads.maxWatchNext,
      ),
    ];
    final plan = withRows || launcher.resumeRow
        ? await _planRows(
            catalogue,
            launcher,
            resume,
            only: !withRows,
            locked: locked,
          )
        : null;

    // Published right away with the artwork at hand (first Watch Next, because
    // Google asks for it within 5 s of leaving the player) and again when the
    // rest arrives.
    final result = <String, int>{};
    var pending = false;
    Map<String, String>? nextImages, rowImages;
    for (var round = 0; round < _artRounds; round++) {
      final wait = _away ? Duration.zero : _artRound;
      pending = false;
      var loading = false;
      if (watchNext) {
        // The system draws its own bar, tag and title.
        final art = await _prepareArt(items, launcher, wait, plain: true);
        loading |= art.loading;
        if (!mapEquals(art.images, nextImages)) {
          if (withdrawals != _withdrawals ||
              !await _isCurrent(playlist, excluded, locked)) {
            return result;
          }
          nextImages = art.images;
          result['watchNext'] = await _writeWatchNext(
            items,
            art.images,
            purge: locked,
          );
        }
      }
      if (plan != null) {
        // Only the artwork of what is really published is downloaded.
        final art = await _prepareArt(plan.published, launcher, wait);
        loading |= art.loading;
        pending = art.pending;
        if (!mapEquals(art.images, rowImages)) {
          if (withdrawals != _withdrawals ||
              !await _isCurrent(playlist, excluded, locked)) {
            return result;
          }
          rowImages = art.images;
          result.addAll(
            await _writeRows(plan, launcher, art.images, withdrawals),
          );
          _lastRows = {
            'at': _now(),
            'launcher': launcher.name,
            'appLocked': locked,
            'live': plan.live,
            'published': {...result}..remove('watchNext'),
            'images': art.images.length,
            'withoutArt': art.missing,
          };
        }
      }
      // Whoever waits in line has something newer to say than an image.
      if (!loading || _away || _waiting.isNotEmpty) break;
    }
    if (pending) {
      _retryArt();
    } else if (plan != null) {
      _artRetries = 0;
    }
    return result;
  }

  /// About 15 s for the artwork, in steps so as not to keep others waiting.
  static const _artRounds = 10;
  static const _artRound = Duration(milliseconds: 1500);

  /// Whether what was read for [playlist] and [excluded] may still be published:
  /// a category can be locked, or the playlist changed, while artwork downloads.
  /// Whoever does that also asks for a new sync.
  Future<bool> _isCurrent(
    Playlist playlist,
    Set<String> excluded,
    bool locked,
  ) async =>
      _homeOwner != null &&
      AppState.currentPlaylist?.id == playlist.id &&
      setEquals(excluded, await _excludedCategories()) &&
      locked == await homeScreenLocked();

  Future<_RowsPlan> _planRows(
    _Catalogue catalogue,
    TvHomeLauncher launcher,
    List<Map<String, Object?>> resume, {
    required bool only,
    bool locked = false,
  }) async {
    final own = launcher.resumeRow ? resume : null;
    // Playback moves nothing else.
    if (only) return _RowsPlan(want: const {}, cards: const {}, resume: own);
    final want = {
      TvHomeRow.movies: await UserPreferences.getTvHomePublishMovies(),
      TvHomeRow.series: await UserPreferences.getTvHomePublishSeries(),
      TvHomeRow.live: await UserPreferences.getTvHomePublishLive(),
    };
    var live = const <String, Object?>{};
    final cards = <TvHomeRow, List<Map<String, Object?>>>{};
    for (final row in TvHomeRow.values) {
      // Behind the app's PIN the rows are emptied, not deleted: a row that is
      // created again has to be accepted again by the user ([_writeRows]).
      if (want[row] != true || locked) {
        cards[row] = const [];
      } else if (row == TvHomeRow.live) {
        final chosen = await _liveCards(catalogue);
        cards[row] = chosen.cards;
        live = chosen.report;
      } else {
        cards[row] = await _presentable(catalogue, row);
      }
    }
    final mixed = launcher.singleRow
        ? TvHomePayloads.combined(
            resume: resume,
            movies: cards[TvHomeRow.movies]!,
            series: cards[TvHomeRow.series]!,
            live: cards[TvHomeRow.live]!,
          )
        : null;
    return _RowsPlan(
      want: want,
      cards: cards,
      mixed: mixed,
      resume: own,
      live: live,
    );
  }

  /// The live channels to publish ([TvHomePayloads.liveFirst]) and, for
  /// [diagnostics], how many of each kind were found: numbers, no names.
  ///
  /// Everything comes from what the app already has on the device: the
  /// channels watched ([LiveRecents], which a private session never writes
  /// to), the favourites and the local copy of the catalogue. The provider is
  /// not asked for anything.
  static Future<({List<Map<String, Object?>> cards, Map<String, Object?> report})>
      _liveCards(_Catalogue catalogue) async {
    List<Map<String, Object?>> fit(List<Map<String, Object?>> cards) => [
          for (final card in cards)
            if (!TvHomePayloads.forAdults(card)) card,
        ];
    final watched = await catalogue.watchedLive();
    final recents = fit(watched.recents), favourites = fit(watched.favourites);
    final provider = recents.isEmpty && favourites.isEmpty
        ? await _presentable(catalogue, TvHomeRow.live)
        : const <Map<String, Object?>>[];
    return (
      cards: TvHomePayloads.liveFirst(
        recents: recents,
        favourites: favourites,
        provider: provider,
      ),
      report: {
        'recents': recents.length,
        'favourites': favourites.length,
        'fromProvider': provider.length,
      },
    );
  }

  /// The cards of [row] without what is for adults, for the playlists that have
  /// no category to tell and only say it in the title or in the group. A list may
  /// well start with hundreds of those: then it looks further down.
  static Future<List<Map<String, Object?>>> _presentable(
    _Catalogue catalogue,
    TvHomeRow row,
  ) async {
    const max = TvHomePayloads.maxCards;
    for (var read = 3 * max;; read *= 8) {
      final cards = await catalogue.cards(row, read);
      final fit = [
        for (final card in cards)
          if (!TvHomePayloads.forAdults(card)) card,
      ];
      if (fit.length >= max || cards.length < read || read > 3000) {
        return fit.take(max).toList();
      }
    }
  }

  Future<Map<String, int>> _writeRows(
    _RowsPlan plan,
    TvHomeLauncher launcher,
    Map<String, String> images,
    int withdrawals,
  ) async {
    final result = <String, int>{};
    // Something was taken off since these cards were read.
    bool stale() => withdrawals != _withdrawals;
    final mixed = plan.mixed;
    if (mixed != null) {
      // Never deleted, not even with every switch off: it is the app's default
      // row, the only one shown without asking, and once deleted it does not
      // come back on its own. Empty, it is not displayed.
      if (mixed.isEmpty) {
        await channel.invokeMethod('clearChannel', {
          'key': TvHomeRow.combinedKey,
          'replaces': _otherRows,
        });
      } else {
        result[TvHomeRow.combinedKey] = await _publish(
          TvHomeRow.combinedKey,
          _singleRowTitle(TvHomeTexts.current(), mixed),
          TvHomePayloads.withArt(mixed, images),
          replaces: _otherRows,
        );
      }
      for (final row in TvHomeRow.values) {
        result[row.key] = mixed
            .where((c) => '${c['id']}'.startsWith('${row.cardType}:'))
            .length;
      }
      return result;
    }
    // The first one written is the one a launcher shows without asking.
    if (plan.resume case final resume?) {
      const key = TvHomeRow.resumeKey;
      result[key] = 0;
      final on = await UserPreferences.getTvHomeWatchNext();
      if (stale()) return result;
      if (!on) {
        await channel.invokeMethod('removeChannel', {'key': key});
      } else if (resume.isEmpty) {
        await channel.invokeMethod('clearChannel', {'key': key});
      } else {
        result[key] = await _publish(
          key,
          TvHomeTexts.current().loc.gtv_row_resume,
          TvHomePayloads.withArt(resume, images),
          replaces: const [TvHomeRow.combinedKey],
        );
      }
    }
    if (plan.cards.isEmpty) return result;
    final leftOver = [
      TvHomeRow.combinedKey,
      if (!launcher.resumeRow) TvHomeRow.resumeKey,
    ];
    for (final row in TvHomeRow.values) {
      if (stale()) return result;
      final cards = plan.cards[row]!;
      result[row.key] = 0;
      // The launcher row itself is only deleted when the user switched it off.
      // A row that is re-created starts hidden again and needs a new
      // confirmation from the user, so "nothing to show right now" empties it
      // instead (an empty row is not displayed).
      if (plan.want[row] != true) {
        await channel.invokeMethod('removeChannel', {'key': row.key});
      } else if (cards.isEmpty) {
        await channel.invokeMethod('clearChannel', {'key': row.key});
      } else {
        result[row.key] = await _publish(
          row.key,
          rowTitle(row),
          TvHomePayloads.withArt(cards, images),
          replaces: leftOver,
        );
      }
    }
    // Left over from another launcher and not taken over by any row above.
    if (plan.cards.values.every((c) => c.isEmpty)) {
      await channel.invokeMethod('clearChannel', {
        'key': TvHomeRow.combinedKey,
        'replaces': leftOver.skip(1).toList(),
      });
    }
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
    _Catalogue catalogue, {
    bool locked = false,
  }) async {
    final items = <Map<String, Object?>>[];
    final enabled = !locked && await UserPreferences.getTvHomeWatchNext();
    var watched = 0, resumable = 0, dropped = 0;
    if (enabled) {
      final history = await _PrivateTitles.without(
        await catalogue.linkedToShows(
          await WatchHistoryService()
              .getContinueWatching(catalogue.playlist.id),
        ),
      );
      final candidates = TvHomePayloads.watchNextCandidates(history);
      watched = history.length;
      resumable = candidates.length;
      for (final c in candidates) {
        final card = await catalogue.resumeCard(c);
        if (card == null || TvHomePayloads.forAdults(card)) {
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

  Future<int> _writeWatchNext(
    List<Map<String, Object?>> items,
    Map<String, String> images, {
    bool purge = false,
  }) async {
    final written = (await channel.invokeMethod<int>('syncWatchNext', {
          'items': TvHomePayloads.withArt(items, images),
          // Switched off, or the app went behind its PIN: forget everything,
          // including the entries the user removed by hand on the launcher
          // (kept otherwise, see native), which carry titles too.
          'purge': purge || !await UserPreferences.getTvHomeWatchNext(),
        })) ??
        0;
    _lastWatchNext = {..._lastWatchNext, 'written': written};
    return written;
  }

  /// Has the native side make the image of each of [cards]: its artwork,
  /// downloaded by the app because the launcher can't be trusted to load it,
  /// or its title when there is none (see TvCardRenderer.kt). Returns card id →
  /// `content://` address, whether some artwork is missing that could still
  /// come, and whether it is on its way right now.
  Future<
      ({
        Map<String, String> images,
        bool pending,
        bool loading,
        int missing,
      })> _prepareArt(
    List<Map<String, Object?>> cards,
    TvHomeLauncher launcher,
    Duration timeout, {
    bool plain = false,
  }) async {
    const none = (
      images: <String, String>{},
      pending: false,
      loading: false,
      missing: 0,
    );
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
        loading: made.values.any((v) => (v as Map?)?['loading'] == true),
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
    return _scrubbed({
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
    });
  }

  /// It can be copied to the clipboard: whatever a card or an error carries,
  /// no address leaves with it.
  static Map<String, Object?> _scrubbed(Map<Object?, Object?> report) => {
        for (final e in report.entries)
          scrubCredentials(e.key): _scrubbedValue(e.value),
      };

  static Object? _scrubbedValue(Object? value) => switch (value) {
        final String s => scrubCredentials(s),
        final Map<Object?, Object?> m => _scrubbed(m),
        final List<Object?> l => [for (final v in l) _scrubbedValue(v)],
        _ => value,
      };

  /// One at a time, or two quick presses would stack two screens. The last one
  /// wins: those before it are dropped, or closed if already open.
  Future<void> _openSafely(TvHomeLink link) {
    final turn = ++_linkTurn;
    // Also closes a PIN dialog the previous one may be waiting for. Not under
    // the app lock, which watches the route it covers: [_open] will do it.
    if (!AppLock.locked.value) _popToHome();
    return _opening = _opening.then((_) async {
      if (turn != _linkTurn) return;
      // Con la app cerrada con PIN sonaría detrás del bloqueo.
      if (!await AppLock.opened()) return;
      if (turn == _linkTurn) await _openOrTell(link);
    });
  }

  /// Opening a card must never fail in silence: the user pressed OK on it.
  Future<void> _openOrTell(TvHomeLink link) async {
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
    _popToHome();
    for (var i = 0; i < 40 && PlayerState.isPlayerActive; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  /// Para otras entradas de fuera de la app (el Asistente): lo mismo que hace
  /// una tarjeta antes de abrirse.
  Future<void> backToHome() => _backToHome();

  void _popToHome() {
    final owner = _homeOwner;
    final home = owner is State && owner.mounted
        ? ModalRoute.of(owner.context)
        : null;
    // With a home mounted this also leaves it on Inicio, focused.
    if (!AppNavigation.prepareForExternalLink()) {
      appNavigatorKey.currentState
          ?.popUntil((route) => route == home || route.isFirst);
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
    if (playlist.type == PlaylistType.m3u) return _openM3u(db, link, playlist);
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
    if (playlist == null) return false;
    if (!context.mounted) return false;
    await context.read<ActivePlaylistController>().selectPlaylist(playlist);
    _pendingLink = link;
    unawaited(
      appNavigatorKey.currentState?.pushAndRemoveUntil(
        MaterialPageRoute<void>(
          builder: (_) => playlist.type == PlaylistType.m3u
              ? M3UHomeScreen(playlist: playlist)
              : XtreamCodeHomeScreen(playlist: playlist),
        ),
        (route) => false,
      ),
    );
    return true;
  }

  /// Plays an episode from where it was left, with the rest of the show queued
  /// after it. From the local catalogue: no request to the panel in between,
  /// unless the show was watched somewhere else (Trakt, a restored backup) and
  /// its episodes were never read here.
  Future<bool> _openEpisode(
    AppDatabase db,
    TvHomeLink link,
    Playlist playlist,
  ) async {
    final seriesId = link.seriesId;
    if (seriesId == null) return false;
    final series = await db.findSeriesById(seriesId, playlist.id);
    if (series == null) return false;
    var episodes = await db.getEpisodesBySeriesId(seriesId, playlist.id);
    bool isIt(EpisodesData e) => e.episodeId == link.id;
    if (!episodes.any(isIt)) {
      final show = '${playlist.id}:$seriesId';
      final last = _asked[show];
      if (last == null || DateTime.now().difference(last) > _askAgain) {
        _asked[show] = DateTime.now();
        final asked = await _askForEpisodes(seriesId);
        if (asked == null) return true;
        episodes = asked.isEmpty ? episodes : asked;
        if (episodes.any(isIt)) _asked.remove(show);
      }
    }
    final i = episodes.indexWhere(isIt);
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

  /// The episodes of a show according to the panel; none if it does not answer.
  /// Null when there is nothing to open any more: the user went back, pressed
  /// another card, left, or did not unlock the app.
  Future<List<EpisodesData>?> _askForEpisodes(String seriesId) async {
    final navigator = appNavigatorKey.currentState;
    if (navigator == null) return null;
    // Says that something is coming, and tells whether the user is still there.
    final waiting = PageRouteBuilder<void>(
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (context, _, _) =>
          Scaffold(body: buildFullScreenLoadingWidget(context)),
    );
    unawaited(navigator.push(waiting));
    final exits = _exits;
    var episodes = const <EpisodesData>[];
    try {
      final info = await AppState.xtreamCodeRepository
          ?.getSeriesInfo(seriesId, forceRefresh: true)
          .timeout(const Duration(seconds: 15));
      episodes = info?.episodes ?? episodes;
    } catch (e) {
      _lastError = '${_now()} episodes ${_describe(e)}';
    }
    // It was unlocked before the wait, which is long enough to leave and come
    // back. The other checks go after: the PIN may take minutes.
    final open = !(_away && _exits != exits) && await appUnlocked();
    final still = open && !(_away && _exits != exits) && waiting.isCurrent;
    if (waiting.isActive) navigator.removeRoute(waiting);
    return still ? episodes : null;
  }

  Future<bool> _openM3u(
    AppDatabase db,
    TvHomeLink link,
    Playlist playlist,
  ) async {
    BuildContext? context;
    if (link.type == 'movie' || link.type == 'live') {
      final m = await db.getM3uItemsByIdAndPlaylist(playlist.id, link.id);
      context = appNavigatorKey.currentContext;
      if (m == null || context == null || !context.mounted) return false;
      final item = ContentItem(
        m.url,
        m.name ?? '',
        m.tvgLogo ?? '',
        m.contentType,
        m3uItem: m,
      );
      unawaited(
        link.play
            ? playByContentType(context, item)
            : navigateByContentType(context, item),
      );
      return true;
    }
    // A show, or an episode of it.
    final id = link.type == 'episode' ? link.seriesId : link.id;
    final series = id == null ? null : await db.findM3uSeries(playlist.id, id);
    if (series == null) return false;
    final episodes = TvHomePayloads.inOrder(
      await db.getM3uEpisodesBySeriesId(playlist.id, series.seriesId),
    );
    final i = link.type == 'episode'
        ? episodes.indexWhere((e) => TvHomePayloads.m3uEpisodeId(e) == link.id)
        : -1;
    context = appNavigatorKey.currentContext;
    if (context == null || !context.mounted) return false;
    // Pushed directly, so the parental gate is up to us.
    if (!await parentalAllowsCategory(context, series.categoryId)) return true;
    if (!context.mounted) return true;
    unawaited(
      Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => i < 0
              ? M3uSeriesScreen(
                  contentItem: ContentItem(
                    series.seriesId,
                    series.name,
                    series.cover ?? '',
                    ContentType.series,
                  ),
                )
              : M3uEpisodeScreen(
                  seasons: [...{for (final e in episodes) e.seasonNumber}],
                  episodes: episodes,
                  // By address, as in the queue the screen makes: that is how
                  // the player finds where to start, and the saved position.
                  contentItem: ContentItem(
                    episodes[i].url,
                    episodes[i].name,
                    episodes[i].cover ?? series.cover ?? '',
                    ContentType.series,
                    season: episodes[i].seasonNumber,
                    seriesId: series.seriesId,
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
    _playbackRows = _playbackWatchNext = false;
    _away = _failed = false;
    _exits = 0;
    _asked.clear();
    appUnlocked = _alwaysUnlocked;
    _linkTurn = 0;
    _opening = Future.value();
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
    PlayerState.incognito.removeListener(_onIncognito);
    _closedByLock = false;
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

/// Titles that went private in the middle ([TvHomeService.incognitoStarted]):
/// nothing the history knows of them is published. Each is forgotten by rule
/// only, never for lack of room: when the player itself saves some of it
/// without incognito ([savedByPlayer]) and is then closed. History that comes
/// from elsewhere (Trakt, a backup, another device) does not count, however
/// new it says it is: nobody chose here to show that title again.
abstract final class _PrivateTitles {

  static List<Map<String, Object?>> _decode(String json) {
    try {
      return [
        for (final e in jsonDecode(json) as List)
          if (e is Map && e['p'] is String && e['at'] is int && e['ids'] is List)
            {for (final f in e.entries) '${f.key}': f.value},
      ];
    } catch (_) {
      return [];
    }
  }

  static Future<void> add(
    String playlistId,
    Set<String> ids,
    String? seriesId,
  ) async {
    final all = _decode(await tvHomePrivateTitles.read());
    final entry = {
      'p': playlistId,
      'ids': [...ids],
      if (seriesId != null && seriesId.isNotEmpty) 's': seriesId,
      'at': DateTime.now().millisecondsSinceEpoch,
    };
    await tvHomePrivateTitles.write(
      jsonEncode([
        entry,
        for (final e in all)
          if (!_same(e, entry)) e,
      ]),
    );
  }

  static bool _same(Map<String, Object?> a, Map<String, Object?> b) =>
      a['p'] == b['p'] &&
      (a['s'] != null
          ? a['s'] == b['s']
          : b['s'] == null &&
              (a['ids']! as List).any((b['ids']! as List).contains));

  static bool _about(Map<String, Object?> entry, WatchHistory h) =>
      entry['p'] == h.playlistId &&
      ((entry['ids']! as List).contains(h.streamId) ||
          (entry['s'] != null && entry['s'] == h.seriesId));

  /// It is what the player has on screen right now: whatever is saved of it in
  /// this sitting, also after incognito is switched off, is not published.
  static bool _playing(Map<String, Object?> entry) {
    final item = PlayerState.currentContent;
    if (!PlayerState.isPlayerActive || item == null) return false;
    if (entry['p'] != AppState.currentPlaylist?.id) return false;
    final seriesId = item.seriesStream?.seriesId ?? item.seriesId;
    return (entry['ids']! as List).contains(item.id) ||
        (entry['ids']! as List).contains(item.m3uItem?.id) ||
        (entry['s'] != null && entry['s'] == seriesId);
  }

  /// The player has just saved how far it got. If that is one of these titles
  /// and it is not in incognito now, the user is watching it openly again:
  /// marked, to be forgotten once the player is closed ([without]).
  static Future<void> savedByPlayer() async {
    if (!PlayerState.isPlayerActive || PlayerState.incognito.value) return;
    final all = _decode(await tvHomePrivateTitles.read());
    var changed = false;
    for (final entry in all) {
      if (entry['open'] != true && _playing(entry)) {
        entry['open'] = true;
        changed = true;
      }
    }
    if (changed) await tvHomePrivateTitles.write(jsonEncode(all));
  }

  /// [history] without the rows that may not be published.
  static Future<List<WatchHistory>> without(List<WatchHistory> history) async {
    final all = _decode(await tvHomePrivateTitles.read());
    if (all.isEmpty) return history;
    final kept = [
      for (final entry in all)
        if (entry['open'] != true || _playing(entry)) entry,
    ];
    if (kept.length != all.length) {
      await tvHomePrivateTitles.write(jsonEncode(kept));
    }
    return [
      for (final h in history)
        if (!kept.any((entry) => _about(entry, h))) h,
    ];
  }
}

class _ResumeObserver with WidgetsBindingObserver {
  _ResumeObserver({required this.onResumed, required this.onLeft});
  final Future<void> Function() onResumed;
  final void Function(AppLifecycleState) onLeft;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(onResumed());
    } else {
      onLeft(state);
    }
  }
}

/// The rows of one sync, before their images are known.
class _RowsPlan {
  const _RowsPlan({
    required this.want,
    required this.cards,
    this.mixed,
    this.resume,
    this.live = const {},
  });
  final Map<TvHomeRow, bool> want;

  /// Where the live channels came from, in numbers ([TvHomeService._liveCards]).
  final Map<String, Object?> live;

  /// Empty when only [resume] is to be written.
  final Map<TvHomeRow, List<Map<String, Object?>>> cards;

  /// The row of their own, for [TvHomeLauncher.resumeRow].
  final List<Map<String, Object?>>? resume;

  /// The only row, for [TvHomeLauncher.singleRow].
  final List<Map<String, Object?>>? mixed;

  List<Map<String, Object?>> get published =>
      mixed ?? [...?resume, for (final c in cards.values) ...c];
}

/// Where the cards come from: the local copy of the playlist's catalogue,
/// without the categories that may not be shown.
sealed class _Catalogue {
  _Catalogue(this.playlist, this.excluded);

  factory _Catalogue.of(Playlist playlist, Set<String> excluded) =>
      playlist.type == PlaylistType.m3u
          ? _M3uCatalogue(playlist, excluded)
          : _XtreamCatalogue(playlist, excluded);

  final Playlist playlist;
  final Set<String> excluded;
  final db = getIt<AppDatabase>();

  Future<List<Map<String, Object?>>> cards(TvHomeRow row, int limit);

  /// The channels watched last (newest first) and the favourite ones (in the
  /// user's order) that may be shown outside the app: still in the list, in no
  /// hidden, locked or adult category, and neither hidden nor behind the PIN
  /// themselves ([LiveRules]), whether or not the session is unlocked.
  Future<
      ({
        List<Map<String, Object?>> recents,
        List<Map<String, Object?>> favourites,
      })> watchedLive();

  /// Channel keys ([LiveRules.keyOf]) that never leave the app.
  Future<Set<String>> _privateChannels() async {
    final rules = await LiveRules.load(playlist.id);
    return {...rules.hidden, ...rules.locked};
  }

  /// [history] with every episode tied to its show.
  Future<List<WatchHistory>> linkedToShows(List<WatchHistory> history) async =>
      history;

  /// The "Seguir viendo" card of [resume], or null if there is no episode left
  /// to watch or its category may not be shown (the history row does not carry
  /// it, so it is read from the catalogue). A title that left the catalogue is
  /// dropped too: its card could not be opened anyway.
  Future<Map<String, Object?>?> resumeCard(TvHomeResume resume);

  /// Other names of the card of [h], when it is not called like its history.
  Future<List<String>> otherResumeKeys(WatchHistory h) async => const [];
}

class _XtreamCatalogue extends _Catalogue {
  _XtreamCatalogue(super.playlist, super.excluded);

  @override
  Future<List<Map<String, Object?>>> cards(TvHomeRow row, int limit) async {
    final id = playlist.id, skip = excluded.toList();
    return switch (row) {
      TvHomeRow.movies => [
          for (final v in await db.getTvHomeMovies(
            id,
            limit: limit,
            excludedCategoryIds: skip,
          ))
            TvHomePayloads.movie(v, playlist),
        ],
      TvHomeRow.series => [
          for (final s in await db.getTvHomeSeries(
            id,
            limit: limit,
            excludedCategoryIds: skip,
          ))
            TvHomePayloads.series(s, playlist),
        ],
      TvHomeRow.live => [
          for (final l in await LiveRules.publishable(
            id,
            limit,
            (n) => db.getTvHomeLive(id, limit: n, excludedCategoryIds: skip),
            (l) => l.streamId,
          ))
            TvHomePayloads.live(l, playlist),
        ],
    };
  }

  @override
  Future<
      ({
        List<Map<String, Object?>> recents,
        List<Map<String, Object?>> favourites,
      })> watchedLive() async {
    // Here the key of a channel is its id.
    final recents = await LiveRecents.read(playlist.id) ?? const <String>[];
    final favourites = (await LiveFavorites(db, playlist).ids())
        .take(TvHomePayloads.maxLiveFavourites)
        .toList();
    final private = await _privateChannels();
    final found = {
      for (final l in await db.getTvHomeLiveByIds(
        playlist.id,
        [...recents, ...favourites],
        excludedCategoryIds: excluded.toList(),
      ))
        if (!private.contains(l.streamId))
          l.streamId: TvHomePayloads.live(l, playlist),
    };
    return (
      recents: [for (final id in recents) ?found[id]],
      favourites: [for (final id in favourites) ?found[id]],
    );
  }

  static TvHomeEpisode _episode(EpisodesData e) => (
        id: e.episodeId,
        title: e.title,
        season: e.season,
        number: e.episodeNum,
        numbered: false,
      );

  @override
  Future<Map<String, Object?>?> resumeCard(TvHomeResume resume) async {
    final h = resume.history;
    if (h.contentType != ContentType.series) {
      final v = await db.findMovieById(h.streamId, h.playlistId);
      if (v == null || excluded.contains(v.categoryId)) return null;
      return TvHomePayloads.watchNextCard(h, playlist, category: v.categoryId);
    }
    final s = await db.findSeriesById(h.seriesId!, h.playlistId);
    if (s == null || excluded.contains(s.categoryId)) return null;
    EpisodesData? episode;
    if (resume.next) {
      episode = TvHomePayloads.episodeAfter(
        await db.getEpisodesBySeriesId(h.seriesId!, h.playlistId),
        h.streamId,
        (e) => e.episodeId,
      );
      if (episode == null) return null;
    } else {
      try {
        episode = await db.findEpisodesById(h.streamId, h.playlistId);
      } catch (_) {
        // Listed twice by the panel: go without the numbers.
      }
    }
    return TvHomePayloads.watchNextCard(
      h,
      playlist,
      show: (
        id: s.seriesId,
        name: s.name,
        cover: s.cover,
        category: s.categoryId,
      ),
      episode: episode == null ? null : _episode(episode),
      next: resume.next,
    );
  }
}

class _M3uCatalogue extends _Catalogue {
  _M3uCatalogue(super.playlist, super.excluded);

  @override
  Future<List<Map<String, Object?>>> cards(TvHomeRow row, int limit) async {
    if (row == TvHomeRow.series) {
      return [
        for (final (s, group) in await db.getTvHomeM3uSeries(
          playlist.id,
          limit: limit,
          excludedCategoryIds: excluded,
        ))
          {
            ...TvHomePayloads.m3uSeries(s, playlist),
            if (s.categoryId == null) TvHomePayloads.groupKey: group,
          },
      ];
    }
    Future<List<M3uItem>> first(ContentType type, int n) =>
        db.getTvHomeM3uItems(playlist.id, type,
            limit: n, excludedCategoryIds: excluded);
    return [
      for (final item in row == TvHomeRow.movies
          ? await first(ContentType.vod, limit)
          : await LiveRules.publishable(
              playlist.id,
              limit,
              (n) => first(ContentType.liveStream, n),
              (i) => EpgChannelRef.m3uKey(i.tvgId, i.name),
            ))
        TvHomePayloads.m3u(item, playlist),
    ];
  }

  @override
  Future<
      ({
        List<Map<String, Object?>> recents,
        List<Map<String, Object?>> favourites,
      })> watchedLive() async {
    // Recents go by key, which outlives a refresh of the list; favourites by
    // the id they have now (see [LiveFavorites.ids]).
    final recents = await LiveRecents.read(playlist.id) ?? const <String>[];
    final favourites = (await LiveFavorites(db, playlist).ids())
        .take(TvHomePayloads.maxLiveFavourites)
        .toList();
    final private = await _privateChannels();
    final byKey = <String, Map<String, Object?>>{};
    final byId = <String, Map<String, Object?>>{};
    for (final item in await db.getTvHomeM3uLiveBy(
      playlist.id,
      ids: favourites,
      keys: recents,
      excludedCategoryIds: excluded,
    )) {
      final key = EpgChannelRef.m3uKey(item.tvgId, item.name);
      if (private.contains(key)) continue;
      final card = TvHomePayloads.m3u(item, playlist);
      // A list may have the same channel twice: the first one, as in En vivo,
      // also for a favourite that is the second (one card per channel).
      byId[item.id] = byKey.putIfAbsent(key, () => card);
    }
    return (
      recents: [for (final key in recents) ?byKey[key]],
      favourites: [for (final id in favourites) ?byId[id]],
    );
  }

  /// The item of a history row, which the player saves under its id or, when it
  /// comes from a queue, under its address.
  Future<M3uItem?> _itemOf(WatchHistory h) => h.streamId.contains('://')
      ? db.findM3uItemByUrl(h.playlistId, h.streamId)
      : db.getM3uItemsByIdAndPlaylist(h.playlistId, h.streamId);

  /// The group of a show without category: that of its episodes.
  Future<String> _groupOfShow(String seriesId) async {
    final episodes = await db.getM3uEpisodesBySeriesId(playlist.id, seriesId);
    if (episodes.isEmpty) return '';
    return TvHomePayloads.groupOf(
      await db.findM3uItemByUrl(playlist.id, episodes.first.url),
    );
  }

  @override
  Future<List<String>> otherResumeKeys(WatchHistory h) async {
    final item = await _itemOf(h);
    if (h.contentType != ContentType.series) {
      return [
        if (item != null)
          '${TvHomePayloads.resumeIdPrefix}:${h.playlistId}:${item.id}',
      ];
    }
    final url = item?.url ?? h.streamId;
    final episode = await db.findM3uEpisodeByUrl(h.playlistId, url);
    return [if (episode != null) 'series:${episode.seriesId}'];
  }

  /// How far back to look: tying an episode to its show takes two queries.
  static const _maxHistory = 60;

  /// The episode each history row is about, by [linkedToShows].
  final _episodes = Map<WatchHistory, M3uEpisode>.identity();

  @override
  Future<List<WatchHistory>> linkedToShows(List<WatchHistory> history) async {
    final out = <WatchHistory>[];
    for (final h in history.take(_maxHistory)) {
      if (h.contentType != ContentType.series) {
        out.add(h);
        continue;
      }
      final url = h.streamId.contains('://')
          ? h.streamId
          : (await _itemOf(h))?.url;
      final episode =
          url == null ? null : await db.findM3uEpisodeByUrl(h.playlistId, url);
      if (episode == null) continue;
      final linked = WatchHistory(
        playlistId: h.playlistId,
        contentType: h.contentType,
        streamId: h.streamId,
        seriesId: episode.seriesId,
        watchDuration: h.watchDuration,
        totalDuration: h.totalDuration,
        lastWatched: h.lastWatched,
        imagePath: h.imagePath,
        title: h.title,
        watchedAt: h.watchedAt,
      );
      _episodes[linked] = episode;
      out.add(linked);
    }
    return out;
  }

  @override
  Future<Map<String, Object?>?> resumeCard(TvHomeResume resume) async {
    final h = resume.history;
    if (h.contentType != ContentType.series) {
      final item = await _itemOf(h);
      if (item == null || excluded.contains(item.categoryId)) return null;
      return {
        ...TvHomePayloads.watchNextCard(
          h,
          playlist,
          id: item.id,
          category: item.categoryId,
        ),
        TvHomePayloads.groupKey: TvHomePayloads.groupOf(item),
      };
    }
    var episode = _episodes[h];
    final s = await db.findM3uSeries(h.playlistId, h.seriesId!);
    if (episode == null || s == null || excluded.contains(s.categoryId)) {
      return null;
    }
    if (resume.next) {
      episode = TvHomePayloads.episodeAfter(
        TvHomePayloads.inOrder(
          await db.getM3uEpisodesBySeriesId(h.playlistId, s.seriesId),
        ),
        TvHomePayloads.m3uEpisodeId(episode),
        TvHomePayloads.m3uEpisodeId,
      );
      if (episode == null) return null;
    }
    return {
      ...TvHomePayloads.watchNextCard(
        h,
        playlist,
        show: (
          id: s.seriesId,
          name: s.name,
          cover: s.cover ?? episode.cover,
          category: s.categoryId,
        ),
        episode: (
          id: TvHomePayloads.m3uEpisodeId(episode),
          title: episode.name,
          season: episode.seasonNumber,
          number: episode.episodeNumber,
          numbered: true,
        ),
        next: resume.next,
      ),
      if (s.categoryId == null)
        TvHomePayloads.groupKey: await _groupOfShow(s.seriesId),
    };
  }
}
