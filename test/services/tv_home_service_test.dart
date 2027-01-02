import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/controllers/watch_history_controller.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/m3u_series.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/series.dart';
import 'package:rensi_iptv/models/series_response.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/m3u_repository.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/repositories/iptv_repository.dart';
import 'package:rensi_iptv/screens/m3u/series/m3u_episode_screen.dart';
import 'package:rensi_iptv/screens/m3u/series/m3u_series_screen.dart';
import 'package:rensi_iptv/screens/series/episode_screen.dart';
import 'package:rensi_iptv/screens/settings/tv_home_settings_card.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:rensi_iptv/services/live/live_rules.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/tv_home_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/utils/app_themes.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_database.dart';

const _pl = 'pl-1';

Playlist _playlist({
  String id = _pl,
  PlaylistType type = PlaylistType.xtream,
  String? username,
  String? password,
}) =>
    Playlist(
      id: id,
      name: 'Test',
      type: type,
      username: username,
      password: password,
      createdAt: DateTime.utc(2026),
    );

VodStream _vod(String id, {String cat = '1', int day = 1, String? icon}) =>
    VodStream(
      streamId: id,
      name: 'Movie $id',
      streamIcon: icon ?? 'https://img/$id.jpg',
      categoryId: cat,
      rating: '7',
      rating5based: 3.5,
      containerExtension: 'mkv',
      playlistId: _pl,
      createdAt: DateTime.utc(2026, 1, day),
    );

SeriesStream _series(String id, {String cat = '1'}) => SeriesStream(
      playlistId: _pl,
      seriesId: id,
      name: 'Series $id',
      cover: 'https://img/s$id.jpg',
      plot: 'Plot $id',
      categoryId: cat,
    );

LiveStream _live(String id, {String cat = '1'}) => LiveStream(
      streamId: id,
      name: 'Channel $id',
      streamIcon: 'https://img/c$id.png',
      categoryId: cat,
      epgChannelId: 'epg$id',
      playlistId: _pl,
    );

WatchHistory _wh(
  String stream, {
  ContentType type = ContentType.vod,
  String? seriesId,
  int watchedMs = 600000,
  int totalMs = 6000000,
  int minute = 0,
  String title = 'T',
}) =>
    WatchHistory(
      playlistId: _pl,
      contentType: type,
      streamId: stream,
      seriesId: seriesId,
      watchDuration: Duration(milliseconds: watchedMs),
      totalDuration: Duration(milliseconds: totalMs),
      lastWatched: DateTime.utc(2026, 3, 4, 5, minute),
      imagePath: 'https://img/$stream.jpg',
      title: title,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TvHomeLink', () {
    test('round-trips and carries ids only', () {
      const link = TvHomeLink(
        playlistId: _pl,
        type: 'movie',
        id: '42',
        play: true,
      );
      final uri = link.toUri();
      expect(uri, startsWith('rensi://open?'));
      final parsed = TvHomeLink.tryParse(uri)!;
      expect(parsed.playlistId, _pl);
      expect(parsed.type, 'movie');
      expect(parsed.id, '42');
      expect(parsed.play, isTrue);
    });

    test('rejects anything that is not a well-formed link of ours', () {
      for (final bad in <String?>[
        null,
        '',
        'https://open?p=a&t=movie&id=1',
        'rensi://other?p=a&t=movie&id=1',
        'rensi://open?p=a&t=shell&id=1',
        'rensi://open?t=movie&id=1',
        'rensi://open?p=a&t=movie',
        'rensi://open?p=a&t=movie&id=${'9' * 600}',
      ]) {
        expect(TvHomeLink.tryParse(bad), isNull, reason: '$bad');
      }
    });
  });

  group('TvHomePayloads', () {
    test('cards never contain a stream URL or credentials', () {
      final pl = _playlist(username: 'sub-user', password: 'p@ss w0rd');
      final cards = [
        TvHomePayloads.movie(_vod('1'), pl),
        TvHomePayloads.series(_series('2'), pl),
        TvHomePayloads.live(_live('3'), pl),
        // Artwork served from URLs that embed the subscription.
        TvHomePayloads.movie(
          _vod('4', icon: 'https://sub-user:x@img/4.jpg'),
          pl,
        ),
        TvHomePayloads.movie(
          _vod('5', icon: 'https://img/images/sub-user/abc/5.jpg'),
          pl,
        ),
        TvHomePayloads.movie(
          _vod('6', icon: 'https://img/6.jpg?u=x&p=p%40ss+w0rd'),
          pl,
        ),
        TvHomePayloads.movie(
          _vod('7', icon: 'https://img/p%40ss%20w0rd/7.jpg'),
          pl,
        ),
        TvHomePayloads.movie(_vod('8', icon: 'https://anyone:pw@img/8.jpg'), pl),
        TvHomePayloads.watchNextCard(_wh('sub-user'), pl),
      ];
      for (final c in cards) {
        expect(c['link'], startsWith('rensi://open?'));
        expect(c['link'], isNot(contains('http')));
        expect(c.keys, isNot(contains('url')));
        final poster = c['poster'] as String;
        expect(poster, isNot(contains('sub-user')), reason: poster);
        expect(poster, isNot(contains('w0rd')), reason: poster);
        expect(Uri.parse(poster).userInfo, isEmpty, reason: poster);
      }
      expect(cards[0]['type'], 'movie');
      expect(cards[0]['poster'], 'https://img/1.jpg');
      expect(cards[1]['description'], 'Plot 2');
      // The launcher can't load clear-text addresses: no point in sending them.
      expect(TvHomePayloads.safePoster('http://img/1.jpg', pl), '');
      expect(cards[2]['type'], 'live');
      expect(cards[2]['poster'], 'https://img/c3.png');
      for (final leaky in cards.sublist(3)) {
        expect(leaky['poster'], '', reason: '${leaky['id']}');
      }
    });

    test('a playlist without credentials keeps every clean poster', () {
      final card = TvHomePayloads.movie(_vod('1'), _playlist(username: ''));
      expect(card['poster'], 'https://img/1.jpg');
    });

    test('watchNext keeps resumable titles, one card per series', () {
      final items = TvHomePayloads.watchNextCandidates([
        _wh(
          'ep2',
          type: ContentType.series,
          seriesId: 'S',
          minute: 9,
          title: 'E2',
        ),
        _wh(
          'ep1',
          type: ContentType.series,
          seriesId: 'S',
          minute: 8,
          title: 'E1',
        ),
        _wh('m1', minute: 7, title: 'Film'),
        _wh('done', watchedMs: 5990000, minute: 6), // 99.8% → finished
        _wh('tap', watchedMs: 3000, minute: 5), // 3 s → accidental
        _wh('live', type: ContentType.liveStream, minute: 4),
        _wh('orphan', type: ContentType.series, minute: 3), // no seriesId
      ]);
      expect(items.map((e) => e.history.title), ['E2', 'Film']);
      expect(items.any((e) => e.next), isFalse);
      final series = TvHomeLink.tryParse(
        TvHomePayloads.watchNextCard(items[0].history, _playlist())['link']!
            as String,
      )!;
      expect(series.type, 'episode');
      expect(series.id, 'ep2');
      expect(series.seriesId, 'S');
      expect(series.play, isTrue);
      final card = TvHomePayloads.watchNextCard(items[1].history, _playlist());
      final movie = TvHomeLink.tryParse(card['link']! as String)!;
      expect(movie.type, 'movie');
      expect(movie.id, 'm1');
      expect(movie.play, isTrue);
      expect(card['positionMs'], 600000);
      expect(card['durationMs'], 6000000);
    });

    test('a finished episode gives way to the next, a finished film does not',
        () {
      final items = TvHomePayloads.watchNextCandidates([
        _wh('m', watchedMs: 5900000, minute: 9),
        _wh(
          'ep2',
          type: ContentType.series,
          seriesId: 'S',
          watchedMs: 5900000,
          minute: 8,
        ),
        // Older and half watched: the user is already past it.
        _wh('ep1', type: ContentType.series, seriesId: 'S', minute: 7),
      ]);
      expect(items.single.history.streamId, 'ep2');
      expect(items.single.next, isTrue);
    });

    test('the mixed row is capped and fills the gaps', () {
      List<Map<String, Object?>> cards(String type, int n) => [
            for (var i = 0; i < n; i++) {'id': '$type$i'},
          ];
      List<Object?> mix({int resume = 0, int m = 0, int s = 0, int l = 0}) => [
            for (final c in TvHomePayloads.combined(
              resume: [
                for (var i = 0; i < resume; i++) {'id': 'wn$i', 'about': 'm$i'},
              ],
              movies: cards('m', m),
              series: cards('s', s),
              live: cards('l', l),
            ))
              c['id'],
          ];
      // Live first, then films, then series (test/services/
      // tv_home_fila_inicio_test.dart has the order in detail).
      final full = mix(m: 20, s: 20, l: 20);
      expect(full.length, TvHomePayloads.maxCards);
      expect(full.take(6), ['l0', 'l1', 'l2', 'l3', 'l4', 'l5']);
      expect(full.skip(6).take(7), ['m0', 'm1', 'm2', 'm3', 'm4', 'm5', 'm6']);
      expect(full.skip(13), ['s0', 's1', 's2', 's3', 's4', 's5', 's6']);

      final short = mix(s: 1, l: 30);
      expect(short.length, TvHomePayloads.maxCards);
      expect(short.take(2), ['l0', 'l1']);
      expect(short.last, 's0');
      expect(mix(m: 30).length, TvHomePayloads.maxCards);
      expect(mix(m: 1, s: 1, l: 1), ['l0', 'm0', 's0']);
      expect(mix(), isEmpty);

      // What is being watched goes first and is not repeated as new.
      final watching = mix(resume: 9, m: 20, s: 20, l: 20);
      expect(watching.length, TvHomePayloads.maxCards);
      expect(watching.take(8), [
        for (var i = 0; i < TvHomePayloads.maxResume; i++) 'wn$i',
        'l0',
        'l1',
      ]);
      expect(watching.skip(12).take(5), ['m6', 'm7', 'm8', 'm9', 's0']);
      expect(mix(resume: 2), ['wn0', 'wn1']);
    });
  });

  group('TvHomeService.sync', () {
    late AppDatabase db;
    final calls = <MethodCall>[];
    final home = Object();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    Map<String, dynamic> argsOf(String method, [String? key]) => calls
        .where(
          (c) =>
              c.method == method &&
              (key == null || (c.arguments as Map)['key'] == key),
        )
        .map((c) => Map<String, dynamic>.from(c.arguments as Map))
        .single;

    Iterable<String> sent() => calls.map((c) => c.method);

    /// Calls that write to the launcher.
    Iterable<String> writes() => sent().where(
          (m) => const {
            'syncChannel',
            'removeChannel',
            'clearChannel',
            'syncWatchNext',
          }.contains(m),
        );

    // The home app in use, and the artwork that can't be downloaded.
    String? launcher;
    final broken = <String>{};
    String cachedUri(String url) =>
        'content://app.tvhome.posters/${Uri.parse(url).pathSegments.last}';
    // Not even the native side answers: no image at all.
    var noImages = false;

    /// What the last sync asked to be drawn, by card id.
    Map<Object?, Map<Object?, Object?>> drawn() => {
          for (final c in calls.where((c) => c.method == 'prepareCards'))
            for (final card in (c.arguments as Map)['cards'] as List)
              (card as Map)['id']: card,
        };

    Future<Object?> answer(MethodCall call) async {
      calls.add(call);
      switch (call.method) {
        case 'syncChannel':
          return ((call.arguments as Map)['programs'] as List).length;
        case 'syncWatchNext':
          return ((call.arguments as Map)['items'] as List).length;
        case 'removeChannel':
        case 'clearChannel':
        case 'withdraw':
          return true;
        case 'launcher':
          return launcher;
        case 'prepareCards':
          if (noImages) return null;
          return {
            for (final card in (call.arguments as Map)['cards'] as List)
              (card as Map)['id']: switch (card['art']) {
                final String url when !broken.contains(url) => {
                    'uri': cachedUri(url),
                    'art': true,
                  },
                _ => {'uri': 'content://app.tvhome.posters/title', 'art': false},
              },
          };
      }
      return null;
    }

    List<Map<Object?, Object?>> programsOf(String key) => [
          for (final p in argsOf('syncChannel', key)['programs'] as List)
            p as Map<Object?, Object?>,
        ];

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await getIt.reset();
      db = createTestDatabase();
      getIt.registerSingleton<AppDatabase>(db);
      calls.clear();
      launcher = 'com.google.android.tvlauncher';
      broken.clear();
      noImages = false;
      messenger.setMockMethodCallHandler(TvHomeService.channel, answer);
      TvHomeService.instance.resetForTest();
      TvHomeService.instance.supportedForTest = true;
      TvHomeService.instance.homeOwnerForTest = home;
      AppState.currentPlaylist = _playlist();
      await db.insertVodStreams([
        _vod('old', day: 1),
        _vod('new', day: 9),
        _vod('hidden', cat: 'H', day: 20),
        _vod('adult', cat: 'X', day: 21),
      ]);
      await db.insertSeriesStreams([_series('s1'), _series('s2', cat: 'X')]);
      await db.insertLiveStreams([_live('c1'), _live('c2', cat: 'H')]);
    });

    tearDown(() async {
      TvHomeService.instance.resetForTest();
      messenger.setMockMethodCallHandler(TvHomeService.channel, null);
      AppState.currentPlaylist = null;
      await db.close();
      await getIt.reset();
    });

    test('publishes all rows by default, newest movie first', () async {
      final result = await TvHomeService.instance.sync();
      expect(result['rensi.movies'], 4);
      expect(result['rensi.series'], 2);
      expect(result['rensi.live'], 2);
      final movies = argsOf('syncChannel', 'rensi.movies');
      expect(movies['name'], 'Rensi · Películas');
      expect((movies['programs'] as List).first['id'], 'movie:adult');
    });

    test('a row switched off is removed, the others stay', () async {
      await UserPreferences.setTvHomePublishLive(false);
      await UserPreferences.setTvHomePublishSeries(false);
      final result = await TvHomeService.instance.sync();
      expect(result['rensi.movies'], 4);
      expect(result['rensi.series'], 0);
      expect(result['rensi.live'], 0);
      expect(argsOf('removeChannel', 'rensi.live')['key'], 'rensi.live');
      expect(argsOf('removeChannel', 'rensi.series')['key'], 'rensi.series');
      expect(calls.where((c) => c.method == 'syncChannel').length, 1);
    });

    test('hidden and PIN-locked categories never reach the launcher', () async {
      await UserPreferences.setHiddenCategories(['H']);
      await UserPreferences.setLockedCategories(['X']);
      // Watched before being locked/hidden, or behind the PIN: still private.
      final history = WatchHistoryService();
      await history.saveWatchHistory(_wh('adult', minute: 9, title: 'Adult'));
      await history.saveWatchHistory(_wh('hidden', minute: 8, title: 'Hidden'));
      await history.saveWatchHistory(
        _wh(
          'ep9',
          type: ContentType.series,
          seriesId: 's2',
          minute: 7,
          title: 'Locked series',
        ),
      );
      await history.saveWatchHistory(
        _wh(
          'ep1',
          type: ContentType.series,
          seriesId: 's1',
          minute: 6,
          title: 'Open series',
        ),
      );
      await history.saveWatchHistory(_wh('new', minute: 5, title: 'Film'));
      // No longer in the catalogue: its card could not be opened.
      await history.saveWatchHistory(_wh('gone', minute: 4, title: 'Gone'));

      await TvHomeService.instance.sync();
      List<String> ids(String key) => [
            for (final p in argsOf('syncChannel', key)['programs'] as List)
              p['id'] as String,
          ];
      expect(ids('rensi.movies'), ['movie:new', 'movie:old']);
      expect(ids('rensi.series'), ['series:s1']);
      expect(ids('rensi.live'), ['live:c1']);
      expect(
        [for (final i in argsOf('syncWatchNext')['items'] as List) i['title']],
        ['Series s1', 'Film'],
      );
    });

    test(
      'titles of locked categories do not use up the Watch Next cap',
      () async {
        await UserPreferences.setLockedCategories(['X']);
        await db.insertVodStreams([
          for (var i = 0; i < 12; i++) _vod('x$i', cat: 'X'),
          for (var i = 0; i < 12; i++) _vod('ok$i'),
        ]);
        final history = WatchHistoryService();
        for (var i = 0; i < 12; i++) {
          await history.saveWatchHistory(_wh('x$i', minute: 50 - i));
          await history.saveWatchHistory(_wh('ok$i', minute: 30 - i));
        }
        final result = await TvHomeService.instance.sync(rows: false);
        expect(result['watchNext'], TvHomePayloads.maxWatchNext);
        expect(
          (argsOf('syncWatchNext')['items'] as List).every(
            (i) => (i['id'] as String).startsWith('wn:$_pl:ok'),
          ),
          isTrue,
        );
      },
    );

    test('Watch Next follows its own switch', () async {
      await WatchHistoryService().saveWatchHistory(_wh('new', title: 'Film'));
      var result = await TvHomeService.instance.sync();
      expect(result['watchNext'], 1);
      final sentItems = argsOf('syncWatchNext');
      expect((sentItems['items'] as List).single['title'], 'Film');
      // Entries are matched natively by id and compared by engagement time, so
      // one the user removed on the launcher is not brought back.
      expect((sentItems['items'] as List).single['id'], 'wn:$_pl:new');
      expect(
        (sentItems['items'] as List).single['lastEngagementMs'],
        DateTime.utc(2026, 3, 4, 5).millisecondsSinceEpoch,
      );
      expect(sentItems['purge'], isFalse);

      calls.clear();
      await UserPreferences.setTvHomeWatchNext(false);
      result = await TvHomeService.instance.sync();
      expect(result['watchNext'], 0);
      // Switched off: everything goes, removed-by-user markers included.
      expect(argsOf('syncWatchNext')['items'], isEmpty);
      expect(argsOf('syncWatchNext')['purge'], isTrue);
    });

    test('a cast or a download playing never touches the launcher', () async {
      await TvHomeService.instance.start();
      calls.clear();
      for (final id in ['__cast__', '__cast__:device-1', '__offline__']) {
        AppState.currentPlaylist = _playlist(id: id, type: PlaylistType.m3u);
        expect(await TvHomeService.instance.sync(), isEmpty, reason: id);
        // What the player emits every ~20 s while it plays.
        EventBus().emit('history_changed', null);
      }
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(writes(), isEmpty);
    });

    test('with no home on screen nothing is published or removed', () async {
      TvHomeService.instance.homeOwnerForTest = null;
      expect(await TvHomeService.instance.sync(), isEmpty);
      AppState.currentPlaylist = null;
      TvHomeService.instance.homeOwnerForTest = home;
      expect(await TvHomeService.instance.sync(), isEmpty);
      expect(writes(), isEmpty);
    });

    group('an M3U playlist', () {
      const base = 'https://host/user1/pass1';
      M3uItem item(
        String id,
        ContentType type, {
        String cat = 'g1',
        String? url,
      }) =>
          M3uItem(
            id: id,
            playlistId: _pl,
            url: url ?? '$base/$id.mkv',
            contentType: type,
            name: 'M3U $id',
            tvgLogo: 'https://img/$id.png',
            groupTitle: 'Group',
            categoryId: cat,
          );

      setUp(() async {
        AppState.currentPlaylist = Playlist(
          id: _pl,
          name: 'M3U',
          type: PlaylistType.m3u,
          url: 'https://host/get.php?username=user1&password=pass1',
          createdAt: DateTime.utc(2026),
        );
        await db.insertM3uItems([
          item('m1', ContentType.vod),
          item('m2', ContentType.vod),
          item('mx', ContentType.vod, cat: 'X'),
          item('c1', ContentType.liveStream),
          for (final e in ['e1', 'e2', 'e3']) item(e, ContentType.series),
        ]);
        await db.insertM3uSeries([
          // Left by an earlier import of the same list.
          for (final id in ['old-uuid', 'show-uuid'])
            M3uSerie(
              playlistId: _pl,
              seriesId: id,
              name: 'The show',
              categoryId: 'g1',
            ).toCompanion(),
        ]);
        await db.insertM3uEpisodes([
          for (final (id, season, n) in [
            ('e2', 1, 10),
            ('e1', 1, 9),
            ('e3', 2, 1),
          ])
            M3uEpisode(
              playlistId: _pl,
              seriesId: 'show-uuid',
              seasonNumber: season,
              episodeNumber: n,
              name: 'Chapter $id',
              url: '$base/$id.mkv',
              cover: 'https://img/show.png',
            ).toCompanion(),
        ]);
      });

      /// Everything sent, for looking for what must not be in it. Artwork
      /// addresses go to the app's own cache and are looked at elsewhere.
      String published() => [
            for (final c in calls)
              if (c.method.startsWith('sync')) '${c.arguments}',
          ].join();

      test('a channel hidden or locked on its own is not published', () async {
        final key = EpgChannelRef.m3uKey(null,
            (await db.getTvHomeM3uItems(_pl, ContentType.liveStream)).single.name);
        await LiveRules.setLocked(_pl, [key], true);
        final result = await TvHomeService.instance.sync();
        expect(result['rensi.live'], 0);
        expect(published(), isNot(contains('live:c1')));
      });

      test('fills the rows, in the order of the file', () async {
        await UserPreferences.setLockedCategories(['X']);
        launcher = 'com.google.android.apps.tv.launcherx';
        final result = await TvHomeService.instance.sync();
        expect(
          programsOf('rensi.home').map((p) => p['id']),
          ['live:c1', 'movie:m1', 'movie:m2', 'series:show-uuid'],
        );
        expect(result['rensi.movies'], 2);
        expect(drawn()['series:show-uuid']!['art'], 'https://img/show.png');
        expect(published(), isNot(contains('pass1')));
        expect(published(), isNot(contains('host')));
      });

      test('what is for adults stays out without having to ask', () async {
        Category group(String id, String name, CategoryType type) => Category(
              categoryId: id,
              categoryName: name,
              parentId: 0,
              playlistId: _pl,
              type: type,
            );
        await db.insertCategories([
          group('X', 'VOD | XXX', CategoryType.vod),
          group('XL', 'Adultos +18', CategoryType.live),
          group('g1', 'Group', CategoryType.vod),
        ]);
        await db.insertM3uItems([
          item('cx', ContentType.liveStream, cat: 'XL'),
          // No group to tell.
          M3uItem(
            id: 'loose',
            playlistId: _pl,
            url: '$base/loose.mkv',
            contentType: ContentType.vod,
            name: 'Loose XXX',
          ),
        ]);
        await WatchHistoryService().saveWatchHistory(_wh('mx', title: 'Seen'));
        for (final app in [
          'com.google.android.apps.tv.launcherx',
          'com.google.android.tvlauncher',
        ]) {
          calls.clear();
          launcher = app;
          await TvHomeService.instance.sync();
          final all = published();
          for (final id in ['mx', 'cx', 'loose']) {
            expect(all, isNot(contains(':$id,')), reason: '$id in $app');
          }
          expect(all, contains('movie:m1'));
          expect(all, contains('live:c1'));
        }
      });

      test('a group for adults counts even if it is not a category', () async {
        await db.insertM3uItems([
          for (var i = 0; i < 70; i++)
            M3uItem(
              id: 'grp$i',
              playlistId: _pl,
              url: '$base/grp$i.mkv',
              contentType: ContentType.vod,
              name: 'Neutral $i',
              groupName: 'XXX',
            ),
          // Further down than what is read at first.
          item('m9', ContentType.vod),
        ]);
        await db.insertM3uSeries([
          M3uSerie(playlistId: _pl, seriesId: 'grp-show', name: 'Neutral')
              .toCompanion(),
        ]);
        await db.insertM3uEpisodes([
          M3uEpisode(
            playlistId: _pl,
            seriesId: 'grp-show',
            seasonNumber: 1,
            episodeNumber: 1,
            name: 'One',
            url: '$base/grp1.mkv',
          ).toCompanion(),
        ]);
        final history = WatchHistoryService();
        await history.saveWatchHistory(_wh('grp1', minute: 3));
        await history.saveWatchHistory(
          _wh('$base/grp1.mkv', type: ContentType.series, minute: 4),
        );
        await TvHomeService.instance.sync();
        expect(
          programsOf('rensi.movies').map((p) => p['id']),
          ['movie:m1', 'movie:m2', 'movie:mx', 'movie:m9'],
        );
        expect(
          programsOf('rensi.series').map((p) => p['id']),
          ['series:show-uuid'],
        );
        expect(argsOf('syncWatchNext')['items'], isEmpty);
        // Nor is the group told to the launcher.
        expect(published(), isNot(contains('group:')));
      });

      test('removing a title from the history names its card', () async {
        Future<Object?> named(WatchHistory h) async {
          calls.clear();
          await TvHomeService.instance.historyDeleted(h);
          return argsOf('withdraw')['resume'];
        }

        expect(await named(_wh('$base/m2.mkv')), contains('wn:$_pl:m2'));
        for (final stream in ['e1', '$base/e1.mkv']) {
          expect(
            await named(_wh(stream, type: ContentType.series)),
            contains('series:show-uuid'),
          );
        }
      });

      test('goes on with films and episodes, without their address', () async {
        final history = WatchHistoryService();
        await history.saveWatchHistory(_wh('m1', minute: 1, title: 'By id'));
        // What the player saves for anything that comes from a queue.
        await history.saveWatchHistory(
          _wh('$base/m2.mkv', minute: 2, title: 'By address'),
        );
        await history.saveWatchHistory(
          _wh(
            '$base/e1.mkv',
            type: ContentType.series,
            seriesId: 'show-uuid',
            minute: 3,
            title: 'Chapter e1',
          ),
        );
        await TvHomeService.instance.sync();
        final items = [
          for (final i in argsOf('syncWatchNext')['items'] as List) i as Map,
        ];
        expect(items.map((i) => i['id']), [
          'wn:$_pl:show-uuid:1.9',
          'wn:$_pl:m2',
          'wn:$_pl:m1',
        ]);
        expect(items[0]['title'], 'The show');
        expect((items[0]['season'], items[0]['episode']), (1, 9));
        expect(items[1]['about'], 'movie:m2');
        final link = TvHomeLink.tryParse(items[0]['link'] as String)!;
        expect((link.type, link.id, link.seriesId, link.play),
            ('episode', '1.9', 'show-uuid', true));
        expect(published(), isNot(contains('pass1')));

        // Finished: the next one by number, not by place in the list.
        calls.clear();
        await history.saveWatchHistory(
          _wh(
            // Saved by its id, and with no show, when resumed from the home.
            'e2',
            type: ContentType.series,
            watchedMs: 5900000,
            minute: 9,
          ),
        );
        await TvHomeService.instance.sync();
        final next = (argsOf('syncWatchNext')['items'] as List).first as Map;
        expect(next['id'], 'wn:$_pl:show-uuid:2.1');
        expect(next['next'], isTrue);
        expect(next['episodeTitle'], 'Chapter e3');
      });
    });

    test('a row with nothing to show is emptied, not deleted', () async {
      await UserPreferences.setHiddenCategories(['1', 'H']);
      final result = await TvHomeService.instance.sync(watchNext: false);
      expect(result['rensi.live'], 0);
      expect(argsOf('clearChannel')['key'], 'rensi.live');
      expect(sent(), isNot(contains('removeChannel')));
      expect(sent(), isNot(contains('syncWatchNext')));
    });

    test('un canal oculto o con candado no sale, y su hueco lo ocupa otro',
        () async {
      await db.insertLiveStreams(
          [for (var i = 0; i < 40; i++) _live('n$i')]);
      Future<List<Object?>> ids() async {
        await TvHomeService.instance.sync();
        return [
          for (final p
              in argsOf('syncChannel', 'rensi.live')['programs'] as List)
            p['id'],
        ];
      }

      final before = await ids();
      await LiveRules.setHidden(_pl, ['c1'], true);
      await LiveRules.setLocked(_pl, ['n0', 'n3'], true);
      calls.clear();
      final after = await ids();
      expect(after, hasLength(before.length));
      for (final id in ['live:c1', 'live:n0', 'live:n3']) {
        expect(before, contains(id));
        expect(after, isNot(contains(id)));
      }
    });

    test('live channels keep the provider order', () async {
      await db.insertLiveStreams([_live('zz'), _live('aa'), _live('mm')]);
      // A refresh rewrites existing rows; it must not reshuffle them.
      await db.insertLiveStreams([_live('aa'), _live('c1')]);
      await TvHomeService.instance.sync(watchNext: false);
      expect(
        [
          for (final p
              in argsOf('syncChannel', 'rensi.live')['programs'] as List)
            p['id'],
        ],
        ['live:c1', 'live:c2', 'live:zz', 'live:aa', 'live:mm'],
      );
    });

    test(
      'watching refreshes only Watch Next; a catalogue refresh, the rows',
      () async {
        await TvHomeService.instance.start();
        calls.clear();
        EventBus().emit('history_changed', null);
        EventBus().emit('history_changed', null);
        await Future<void>.delayed(const Duration(seconds: 3));
        expect(writes(), ['syncWatchNext']);

        calls.clear();
        EventBus().emit('catalogue_changed', null);
        await Future<void>.delayed(const Duration(seconds: 3));
        expect(writes(), ['syncChannel', 'syncChannel', 'syncChannel']);

        // Both inside one debounce window: a single run that covers both.
        calls.clear();
        EventBus().emit('catalogue_changed', null);
        EventBus().emit('history_changed', null);
        await Future<void>.delayed(const Duration(seconds: 3));
        expect(writes(), [
          'syncWatchNext',
          'syncChannel',
          'syncChannel',
          'syncChannel',
        ]);
      },
    );

    test('concurrent syncs run one after another', () async {
      var active = 0, worst = 0;
      messenger.setMockMethodCallHandler(TvHomeService.channel, (call) async {
        active++;
        if (active > worst) worst = active;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        active--;
        return answer(call);
      });
      final results = await Future.wait([
        for (var i = 0; i < 4; i++) TvHomeService.instance.sync(),
      ]);
      expect(worst, 1);
      expect(results.every((r) => r['rensi.movies'] == 4), isTrue);
      // Whole runs, never interleaved: 3 rows + Watch Next, four times over.
      expect(writes().length, 16);
      for (var i = 0; i < 16; i += 4) {
        expect(writes().skip(i).take(4), [
          'syncWatchNext',
          'syncChannel',
          'syncChannel',
          'syncChannel',
        ]);
      }
    });

    test('a failed sync does not block the ones queued behind it', () async {
      var fail = true;
      messenger.setMockMethodCallHandler(TvHomeService.channel, (call) async {
        if (fail) throw PlatformException(code: 'tvhome');
        return answer(call);
      });
      final first = TvHomeService.instance.sync();
      final second = TvHomeService.instance.sync();
      expect(await first, isEmpty);
      expect(await second, isEmpty);
      fail = false;
      expect((await TvHomeService.instance.sync())['rensi.movies'], 4);
    });

    test('on an unsupported device nothing is sent', () async {
      TvHomeService.instance.supportedForTest = false;
      expect(await TvHomeService.instance.sync(), isEmpty);
      expect(calls, isEmpty);
    });

    test('off Android TV the home screen leaves no pending timer', () async {
      TvHomeService.instance.supportedForTest = false;
      TvHomeService.instance.onHomeReady(home);
      TvHomeService.instance.scheduleSync();
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(calls, isEmpty);
    });

    test('on a TV, home-ready publishes after the debounce', () async {
      TvHomeService.instance.homeOwnerForTest = null;
      TvHomeService.instance.onHomeReady(home);
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(calls.where((c) => c.method == 'syncChannel').length, 3);
      TvHomeService.instance.onHomeGone(home);
    });

    test(
      'switching playlist: the outgoing home does not switch the new one off',
      () async {
        // pushAndRemoveUntil mounts the new home first and disposes the old one
        // afterwards.
        final oldHome = Object(), newHome = Object();
        TvHomeService.instance.onHomeReady(oldHome);
        TvHomeService.instance.onHomeReady(newHome);
        TvHomeService.instance.onHomeGone(oldHome);
        await Future<void>.delayed(const Duration(seconds: 3));
        expect(calls.where((c) => c.method == 'syncChannel').length, 3);

        // …while the home that is really leaving does cancel what was pending.
        calls.clear();
        TvHomeService.instance.scheduleSync();
        TvHomeService.instance.onHomeGone(newHome);
        await Future<void>.delayed(const Duration(seconds: 3));
        expect(writes(), isEmpty);
        expect(await TvHomeService.instance.sync(), isEmpty);
      },
    );

    group('on Google TV', () {
      setUp(() => launcher = 'com.google.android.apps.tv.launcherx');

      List<String> ids() => [
            for (final p in programsOf('rensi.home')) p['id']! as String,
          ];

      test('everything goes in one row that takes over the old ones', () async {
        final result = await TvHomeService.instance.sync();
        expect(ids(), [
          'live:c1',
          'live:c2',
          'movie:adult',
          'movie:hidden',
          'movie:new',
          'movie:old',
          'series:s1',
          'series:s2',
        ]);
        final sent = argsOf('syncChannel');
        expect(sent['name'], 'Rensi · Para ti');
        expect(sent['replaces'], [
          'rensi.movies',
          'rensi.series',
          'rensi.live',
          'rensi.resume',
        ]);
        // Deleting the app's default row would lose its place for good.
        expect(writes(), ['syncWatchNext', 'syncChannel']);
        expect(result['rensi.home'], 8);
        expect(result['rensi.movies'], 4);
        expect(result['rensi.series'], 2);
        expect(result['rensi.live'], 2);
      });

      test('the switches choose what the row includes', () async {
        await UserPreferences.setTvHomePublishMovies(false);
        await TvHomeService.instance.sync(watchNext: false);
        expect(ids(), ['live:c1', 'live:c2', 'series:s1', 'series:s2']);

        calls.clear();
        await UserPreferences.setTvHomePublishSeries(false);
        await UserPreferences.setTvHomePublishLive(false);
        await TvHomeService.instance.sync(watchNext: false);
        // Emptied, never deleted.
        expect(writes(), ['clearChannel']);
        expect(argsOf('clearChannel')['key'], 'rensi.home');
        expect(
          argsOf('clearChannel')['replaces'],
          [...TvHomeRow.keys, TvHomeRow.resumeKey],
        );
      });

      test('with only what was left unfinished, the row says so', () async {
        await WatchHistoryService().saveWatchHistory(_wh('new', title: 'Film'));
        await UserPreferences.setTvHomePublishMovies(false);
        await UserPreferences.setTvHomePublishSeries(false);
        await UserPreferences.setTvHomePublishLive(false);
        await TvHomeService.instance.sync();
        expect(ids(), ['wn:$_pl:new']);
        expect(argsOf('syncChannel')['name'], 'Rensi · Seguir viendo');
      });

      test('hidden and locked categories stay out of the mixed row', () async {
        await UserPreferences.setHiddenCategories(['H']);
        await UserPreferences.setLockedCategories(['X']);
        await TvHomeService.instance.sync(watchNext: false);
        expect(ids(), ['live:c1', 'movie:new', 'movie:old', 'series:s1']);
      });
    });

    test('another launcher gets the row per type back', () async {
      launcher = 'com.example.launcher';
      await TvHomeService.instance.sync(watchNext: false);
      expect(
        writes(),
        ['clearChannel', 'syncChannel', 'syncChannel', 'syncChannel'],
      );
      expect(argsOf('clearChannel')['key'], 'rensi.resume');
      expect(argsOf('syncChannel', 'rensi.movies')['replaces'], ['rensi.home']);
    });

    group('a launcher that may not show Watch Next', () {
      setUp(() async {
        launcher = 'com.example.launcher';
        await WatchHistoryService().saveWatchHistory(
          _wh('ep1', type: ContentType.series, seriesId: 's1', title: 'Pilot'),
        );
      });

      test('gets a first row with what was left unfinished', () async {
        final result = await TvHomeService.instance.sync();
        final rows = calls.where((c) => c.method == 'syncChannel');
        expect((rows.first.arguments as Map)['key'], 'rensi.resume');
        expect(argsOf('syncChannel', 'rensi.resume')['name'],
            'Rensi · Seguir viendo');
        final card = programsOf('rensi.resume').single;
        expect(card['positionMs'], 600000);
        final link = TvHomeLink.tryParse(card['link']! as String)!;
        expect((link.type, link.id, link.seriesId, link.play),
            ('episode', 'ep1', 's1', true));
        expect(result['rensi.resume'], 1);
        // Its artwork is drawn like that of any other row.
        expect(drawn()['wn:$_pl:ep1']!['tag'], 'Reanudar');
      });

      test('playback rewrites that row and no other', () async {
        await TvHomeService.instance.sync(rows: false);
        expect(writes(), ['syncWatchNext', 'syncChannel']);
        expect(argsOf('syncChannel')['key'], 'rensi.resume');
      });

      test('the switch takes it away', () async {
        await UserPreferences.setTvHomeWatchNext(false);
        await TvHomeService.instance.sync();
        expect(argsOf('removeChannel')['key'], 'rensi.resume');
      });

      test('the classic launcher does not get it', () async {
        launcher = 'com.google.android.tvlauncher';
        await TvHomeService.instance.sync();
        expect(
          calls
              .where((c) => c.method == 'syncChannel')
              .map((c) => (c.arguments as Map)['key']),
          TvHomeRow.keys,
        );
        expect(argsOf('syncChannel', 'rensi.movies')['replaces'],
            ['rensi.home', 'rensi.resume']);
      });
    });

    test('every card names its content, the same one in both places', () async {
      final history = WatchHistoryService();
      await history.saveWatchHistory(_wh('new', minute: 2));
      await history.saveWatchHistory(
        _wh('ep1', type: ContentType.series, seriesId: 's1', minute: 1),
      );
      for (final app in [
        'com.google.android.apps.tv.launcherx',
        'com.google.android.tvlauncher',
        'com.example.launcher',
      ]) {
        calls.clear();
        launcher = app;
        await TvHomeService.instance.sync();
        for (final c in calls.where((c) => c.method == 'syncChannel')) {
          for (final p in (c.arguments as Map)['programs'] as List) {
            expect((p as Map)['contentId'], contains(':$_pl:'), reason: '$p');
          }
        }
        expect(
          [
            for (final i in argsOf('syncWatchNext')['items'] as List)
              (i as Map)['contentId'],
          ],
          ['movie:$_pl:new', 'episode:$_pl:s1:ep1'],
        );
      }
      expect(
        TvHomePayloads.movie(_vod('new'), _playlist())['contentId'],
        'movie:$_pl:new',
      );
    });

    test('publishing twice sends exactly the same', () async {
      await WatchHistoryService().saveWatchHistory(_wh('new', title: 'Film'));
      for (final app in [
        'com.google.android.apps.tv.launcherx',
        'com.example.launcher',
      ]) {
        launcher = app;
        final runs = <String>[];
        for (var i = 0; i < 2; i++) {
          calls.clear();
          await TvHomeService.instance.sync();
          runs.add([
            for (final c in calls)
              if (c.method != 'prepareCards') '${c.method} ${c.arguments}',
          ].join('\n'));
        }
        expect(runs[1], runs[0]);
      }
    });

    group('the periodic job', () {
      Future<Object?> resync() async {
        final reply = await messenger.handlePlatformMessage(
          TvHomeService.channel.name,
          TvHomeService.channel.codec
              .encodeMethodCall(const MethodCall('resync')),
          (_) {},
        );
        return TvHomeService.channel.codec.decodeEnvelope(reply!);
      }

      test('has the live app read its database again', () async {
        await TvHomeService.instance.start();
        calls.clear();
        await db.insertVodStreams([_vod('newest', day: 28)]);
        expect(await resync(), isTrue);
        expect(programsOf('rensi.movies').first['id'], 'movie:newest');
      });

      test('is told when that can not be done', () async {
        await TvHomeService.instance.start();
        calls.clear();
        messenger.setMockMethodCallHandler(TvHomeService.channel, (call) async {
          await answer(call);
          throw PlatformException(code: 'tvhome');
        });
        expect(await resync(), isFalse);
        messenger.setMockMethodCallHandler(TvHomeService.channel, answer);
        calls.clear();
        TvHomeService.instance.homeOwnerForTest = null;
        expect(await resync(), isFalse);
        expect(calls, isEmpty);
      });
    });

    test('posters are published as the cached copy, when there is one',
        () async {
      broken.add('https://img/new.jpg');
      await db.insertVodStreams([
        _vod('own', day: 30, icon: 'https://img/user1/pass1/own.jpg'),
        _vod('none', day: 29, icon: 'not a url'),
      ]);
      AppState.currentPlaylist =
          _playlist(username: 'user1', password: 'pass1');
      await TvHomeService.instance.sync(watchNext: false);
      final posters = {
        for (final p in programsOf('rensi.movies')) p['id']: p['poster'],
      };
      expect(posters['movie:old'], 'content://app.tvhome.posters/old.jpg');
      // Not downloaded, or nothing to download: a card with the title on it.
      expect(posters['movie:new'], 'content://app.tvhome.posters/title');
      // Artwork behind the subscription can now be shown without leaking it.
      expect(posters['movie:own'], 'content://app.tvhome.posters/own.jpg');
      expect(posters['movie:none'], 'content://app.tvhome.posters/title');
      for (final call in calls.where((c) => c.method == 'syncChannel')) {
        expect('${call.arguments}', isNot(contains('pass1')));
        for (final p in (call.arguments as Map)['programs'] as List) {
          expect((p as Map).keys, isNot(contains(TvHomePayloads.artKey)));
        }
      }

      // Without an image of ours, the address still never leaks.
      calls.clear();
      noImages = true;
      await TvHomeService.instance.sync(watchNext: false);
      expect(
        programsOf('rensi.movies').first,
        containsPair('poster', ''),
      );
    });

    test('a failing poster cache does not stop the rows', () async {
      messenger.setMockMethodCallHandler(TvHomeService.channel, (call) async {
        if (call.method == 'prepareCards') {
          throw PlatformException(code: 'tvhome', message: 'IOException');
        }
        return answer(call);
      });
      final result = await TvHomeService.instance.sync();
      expect(result['rensi.movies'], 4);
      final app = (await TvHomeService.instance.diagnostics())['app']! as Map;
      expect(app['lastError'], contains('prepareCards'));
      expect(app['lastError'], contains('IOException'));
    });

    test('five minutes of a film reach Watch Next, end to end', () async {
      launcher = 'com.google.android.apps.tv.launcherx';
      await TvHomeService.instance.start();
      calls.clear();
      // What the player does every 20 s: save, then announce.
      final history = WatchHistoryService();
      await history.saveWatchHistory(
        _wh('new', title: 'Film', watchedMs: 300000, totalMs: 5400000),
      );
      await history.saveWatchHistory(
        _wh('old', title: 'Opened', watchedMs: 5000, totalMs: 5400000),
      );
      EventBus().emit('history_changed', null);
      await Future<void>.delayed(const Duration(seconds: 3));

      // Google TV does not show the first one, so the row starts with it too.
      expect(writes(), ['syncWatchNext', 'syncChannel']);
      final first = programsOf('rensi.home').first;
      expect(first['id'], 'wn:$_pl:new');
      expect(first['positionMs'], 300000);
      expect(programsOf('rensi.home').map((p) => p['id']),
          isNot(contains('movie:new')));
      expect(drawn()['wn:$_pl:new'], containsPair('tag', 'Reanudar'));
      expect(
        drawn()['wn:$_pl:new']!['progress'],
        closeTo(300000 / 5400000, 1e-9),
      );
      expect(drawn()['series:s1'], containsPair('tag', 'Serie'));
      final card = (argsOf('syncWatchNext')['items'] as List).single as Map;
      expect(card['title'], 'Film');
      expect(card['type'], 'movie');
      expect(card['positionMs'], 300000);
      expect(card['durationMs'], 5400000);
      expect(card['poster'], 'content://app.tvhome.posters/new.jpg');
      expect(TvHomeLink.tryParse(card['link'] as String)!.play, isTrue);

      final report = await TvHomeService.instance.diagnostics();
      expect((report['app']! as Map)['historyEvents'], 1);
      final last = report['lastWatchNextSync']! as Map;
      expect(last['history'], 2);
      expect(last['resumable'], 1);
      expect(last['sent'], ['wn:$_pl:new']);
      expect(last['written'], 1);
    });

    test('an episode goes to Watch Next under the name of its show', () async {
      await db.into(db.episodes).insert(
            EpisodesCompanion.insert(
              seriesId: 's1',
              episodeId: 'ep3',
              episodeNum: 3,
              title: 'The one',
              season: 2,
              playlistId: _pl,
            ),
          );
      await WatchHistoryService().saveWatchHistory(
        _wh('ep3', type: ContentType.series, seriesId: 's1', title: 'The one'),
      );
      await TvHomeService.instance.sync(rows: false);
      final card = (argsOf('syncWatchNext')['items'] as List).single as Map;
      expect(card['title'], 'Series s1');
      expect(card['episodeTitle'], 'The one');
      expect(card['season'], 2);
      expect(card['episode'], 3);
      expect(card['poster'], 'content://app.tvhome.posters/ss1.jpg');
    });

    Future<void> addEpisodes() => db.batch((b) {
          for (final (season, n) in [(1, 1), (1, 2), (2, 1)]) {
            b.insert(
              db.episodes,
              EpisodesCompanion.insert(
                seriesId: 's1',
                episodeId: 'e$season$n',
                episodeNum: n,
                title: 'Part $season.$n',
                season: season,
                playlistId: _pl,
              ),
            );
          }
        });

    test('after an episode comes the next one, across seasons', () async {
      launcher = 'com.google.android.apps.tv.launcherx';
      await addEpisodes();
      final history = WatchHistoryService();
      WatchHistory finished(String id) => _wh(
            id,
            type: ContentType.series,
            seriesId: 's1',
            watchedMs: 5900000,
          );
      await history.saveWatchHistory(finished('e12'));
      await TvHomeService.instance.sync();
      final card = (argsOf('syncWatchNext')['items'] as List).single as Map;
      expect(card['id'], 'wn:$_pl:e21');
      expect(card['next'], isTrue);
      expect(card['season'], 2);
      expect(card['episode'], 1);
      expect(card.keys, isNot(contains('positionMs')));
      final link = TvHomeLink.tryParse(card['link'] as String)!;
      expect((link.type, link.id, link.seriesId, link.play),
          ('episode', 'e21', 's1', true));
      expect(drawn()[card['id']], containsPair('tag', 'Siguiente episodio'));
      expect(drawn()[card['id']], containsPair('subtitle', 'T2 E1 · Part 2.1'));

      // The last one there is: nothing left to go on with.
      calls.clear();
      await history.saveWatchHistory(finished('e21'));
      await db.customStatement(
        "DELETE FROM watch_histories WHERE stream_id = 'e12'",
      );
      await TvHomeService.instance.sync();
      expect(argsOf('syncWatchNext')['items'], isEmpty);
      expect(programsOf('rensi.home').first['id'], isNot(startsWith('wn:')));
    });

    test('while a film plays the launcher is not rewritten at every save',
        () async {
      addTearDown(() => PlayerState.isPlayerActive = false);
      await TvHomeService.instance.start();
      calls.clear();
      PlayerState.isPlayerActive = true;
      void saved() => EventBus().emit('history_changed', null);
      saved();
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      expect(writes(), ['syncWatchNext']);
      calls.clear();
      saved();
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      expect(writes(), isEmpty);
      // HOME: now it can be seen, so it is written at once.
      final binding = TestWidgetsFlutterBinding.instance;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      saved();
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      expect(writes(), ['syncWatchNext']);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });

    group('what must leave the home screen', () {
      Iterable<Map<String, dynamic>> withdrawn() => calls
          .where((c) => c.method == 'withdraw')
          .map((c) => Map<String, dynamic>.from(c.arguments as Map));

      setUp(() async {
        launcher = 'com.google.android.apps.tv.launcherx';
        final history = WatchHistoryService();
        await history.saveWatchHistory(_wh('new', minute: 9, title: 'Film'));
        await history.saveWatchHistory(_wh('old', minute: 8, title: 'Older'));
        await TvHomeService.instance.sync();
        expect(programsOf('rensi.home').first['id'], 'wn:$_pl:new');
        calls.clear();
      });

      test('deleting the history, before it is confirmed', () async {
        await WatchHistoryController().clearAllHistory();
        expect(withdrawn(), [
          {'allResume': true},
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 2500));
        expect(argsOf('syncWatchNext')['items'], isEmpty);
        expect(
          programsOf('rensi.home').map((p) => p['id']),
          everyElement(isNot(startsWith('wn:'))),
        );
      });

      test('removing one title', () async {
        await WatchHistoryController().removeHistory(_wh('new'));
        expect(withdrawn().single['resume'], ['wn:$_pl:new']);
        await Future<void>.delayed(const Duration(milliseconds: 2500));
        final ids = programsOf('rensi.home').map((p) => p['id']);
        expect(ids.first, 'wn:$_pl:old');
        expect(ids, contains('movie:new'));
      });

      test('locking a category, without waiting for the sync', () async {
        await UserPreferences.setLockedCategories(['X']);
        await UserPreferences.setHiddenCategories(['H']);
        await TvHomeService.instance.categoriesChanged();
        // Already done, with the app closing this very moment.
        expect(sent(), ['withdraw']);
        expect(withdrawn().single['categories'], unorderedEquals(['X', 'H']));
        for (final p in [
          TvHomePayloads.movie(_vod('1', cat: 'X'), _playlist()),
          TvHomePayloads.series(_series('1', cat: 'X'), _playlist()),
          TvHomePayloads.live(_live('1', cat: 'X'), _playlist()),
        ]) {
          expect((p['category'], p['playlist']), ('X', _pl));
        }
      });

      test('a restored backup brings its locks', () async {
        FlutterSecureStorage.setMockInitialValues({});
        // The restore saves the current state first, to be able to undo it.
        const paths = MethodChannel('plugins.flutter.io/path_provider');
        final dir = Directory.systemTemp.createTempSync('rensi_tvhome');
        messenger.setMockMethodCallHandler(paths, (_) async => dir.path);
        addTearDown(() {
          messenger.setMockMethodCallHandler(paths, null);
          dir.deleteSync(recursive: true);
        });
        await TvHomeService.instance.start();
        calls.clear();
        await BackupService.importBytes(
          utf8.encode(jsonEncode({
            'schemaVersion': 1,
            'playlists': <Object>[],
            'settings': {
              'locked_categories': ['X'],
            },
          })),
        );
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(withdrawn().single['categories'], ['X']);
      });

      test('a category locked while the artwork downloads is not published',
          () async {
        messenger.setMockMethodCallHandler(TvHomeService.channel, (call) async {
          final out = await answer(call);
          if (call.method == 'prepareCards') {
            await UserPreferences.setLockedCategories(['X']);
          }
          return out;
        });
        await TvHomeService.instance.sync();
        expect(writes(), isEmpty);
        // The one that locking asks for.
        await TvHomeService.instance.sync();
        expect(
          programsOf('rensi.home').map((p) => p['id']),
          isNot(contains('movie:adult')),
        );
      });

      test('stops what was being published', () async {
        // Row by row, and the playlist is left after the first one.
        launcher = 'com.google.android.tvlauncher';
        messenger.setMockMethodCallHandler(TvHomeService.channel, (call) async {
          final out = await answer(call);
          if (call.method == 'syncChannel') {
            unawaited(TvHomeService.instance.playlistDeleted(_pl));
          }
          return out;
        });
        await TvHomeService.instance.sync();
        await pumpEventQueue();
        expect(sent().where((m) => m == 'syncChannel'), hasLength(1));
        expect(sent().last, 'withdraw');
      });

      test('an open playlist is welcome again, before its cards', () async {
        TvHomeService.instance.onHomeReady(home);
        await Future<void>.delayed(const Duration(milliseconds: 2500));
        expect(sent().first, 'playlistOpened');
        expect(calls.first.arguments, {'playlist': _pl});
        expect(sent(), contains('syncChannel'));
      });

      test('leaving the playlist to choose another', () async {
        final service = TvHomeService.instance;
        // A refresh: the home goes, the playlist stays.
        await UserPreferences.setLastPlaylist(_pl);
        service.onHomeGone(home);
        await pumpEventQueue();
        expect(sent(), isEmpty);

        service.homeOwnerForTest = home;
        await UserPreferences.removeLastPlaylist();
        service.onHomeGone(home);
        await pumpEventQueue();
        expect(withdrawn().single, {'everything': true});
      });

      test('deleting the playlist, with no home on screen', () async {
        FlutterSecureStorage.setMockInitialValues({});
        TvHomeService.instance.homeOwnerForTest = null;
        await PlaylistService.deletePlaylist(_pl);
        expect(sent(), ['withdraw']);
        expect(withdrawn().single, {'playlist': _pl});
      });
    });

    test('what failed is published when the app comes back', () async {
      await TvHomeService.instance.start();
      messenger.setMockMethodCallHandler(TvHomeService.channel, (call) async {
        throw PlatformException(code: 'tvhome');
      });
      expect(await TvHomeService.instance.sync(), isEmpty);
      messenger.setMockMethodCallHandler(TvHomeService.channel, answer);
      calls.clear();
      final binding = TestWidgetsFlutterBinding.instance;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      expect(writes(), contains('syncWatchNext'));
      expect(writes(), contains('syncChannel'));

      // Only then: coming back is not a reason to write.
      calls.clear();
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      expect(writes(), isEmpty);
    });

    test('leaving the app does not wait for the usual delay', () async {
      await TvHomeService.instance.start();
      calls.clear();
      TvHomeService.instance.scheduleSync(rows: false);
      final binding = TestWidgetsFlutterBinding.instance;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(writes(), ['syncWatchNext']);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });

    test('the row does not wait for artwork, which is added as it comes',
        () async {
      launcher = 'com.google.android.apps.tv.launcherx';
      var rounds = 0;
      messenger.setMockMethodCallHandler(TvHomeService.channel, (call) async {
        final out = await answer(call);
        if (call.method != 'prepareCards') return out;
        final ready = ++rounds > 2;
        return {
          for (final e in (out! as Map).entries)
            e.key: ready
                ? e.value
                : {'uri': 'content://title', 'art': false, 'loading': true},
        };
      });
      await TvHomeService.instance.sync(watchNext: false);
      final posters = [
        for (final c in calls)
          if (c.method == 'syncChannel')
            (((c.arguments as Map)['programs'] as List).first as Map)['poster'],
      ];
      // The round in which nothing new came is not written. The first card is
      // a channel: live goes before films.
      expect(posters, [
        'content://title',
        'content://app.tvhome.posters/cc1.png',
      ]);
    });

    test('a native failure does not throw', () async {
      messenger.setMockMethodCallHandler(TvHomeService.channel, (call) async {
        throw PlatformException(code: 'tvhome');
      });
      expect(await TvHomeService.instance.sync(), isEmpty);
    });
  });

  group('TvHomeService links', () {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final link = const TvHomeLink(
      playlistId: _pl,
      type: 'movie',
      id: '42',
    ).toUri();
    // What MainActivity holds: handed out once, then gone.
    String? parked;
    var taken = 0;

    setUp(() {
      parked = null;
      taken = 0;
      messenger.setMockMethodCallHandler(TvHomeService.channel, (call) async {
        if (call.method != 'takeInitialLink') return null;
        taken++;
        final out = parked;
        parked = null;
        return out;
      });
      TvHomeService.instance.resetForTest();
      TvHomeService.instance.supportedForTest = true;
    });

    tearDown(() {
      TvHomeService.instance.resetForTest();
      messenger.setMockMethodCallHandler(TvHomeService.channel, null);
    });

    void lifecycle(AppLifecycleState state) =>
        TestWidgetsFlutterBinding.instance
            .handleAppLifecycleStateChanged(state);

    test(
      'a card that relaunches the Activity into a live isolate is opened',
      () async {
        await TvHomeService.instance.start();
        expect(taken, 1);
        expect(TvHomeService.instance.pendingLinkForTest, isNull);

        // BACK destroyed the Activity; the engine (and this isolate) lived on.
        lifecycle(AppLifecycleState.paused);
        parked = link;
        lifecycle(AppLifecycleState.resumed);
        await pumpEventQueue();
        expect(taken, 2);
        expect(TvHomeService.instance.pendingLinkForTest?.id, '42');

        // Delivered once: the home consumes it and later resumes find nothing.
        TvHomeService.instance.supportedForTest = false; // no publish timer
        TvHomeService.instance.onHomeReady(Object());
        expect(TvHomeService.instance.pendingLinkForTest, isNull);
        lifecycle(AppLifecycleState.paused);
        lifecycle(AppLifecycleState.resumed);
        await pumpEventQueue();
        expect(taken, 3);
        expect(TvHomeService.instance.pendingLinkForTest, isNull);
        lifecycle(AppLifecycleState.resumed);
      },
    );

    testWidgets(
      'a card pressed with the player open closes it first, and says so when '
      'the title is gone',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        await tester.runAsync(() async {
          await getIt.reset();
          getIt.registerSingleton<AppDatabase>(createTestDatabase());
        });
        AppState.currentPlaylist = _playlist();
        addTearDown(() async {
          AppState.currentPlaylist = null;
          PlayerState.isPlayerActive = false;
          await tester.runAsync(() async {
            await getIt<AppDatabase>().close();
            await getIt.reset();
          });
        });
        await tester.runAsync(TvHomeService.instance.start);
        // No publish timer: this is about opening.
        TvHomeService.instance.supportedForTest = false;
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: appNavigatorKey,
            theme: AppThemes.darkTheme,
            locale: const Locale('es'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const _FakeHome(),
          ),
        );
        await tester.pumpAndSettle();
        // A detail with the player on top, as when a film is playing.
        for (final name in ['ficha', 'reproductor']) {
          unawaited(
            appNavigatorKey.currentState!.push(
              MaterialPageRoute<void>(
                builder: (_) => name == 'reproductor'
                    ? const _FakePlayer()
                    : Text(name),
              ),
            ),
          );
          await tester.pumpAndSettle();
        }
        expect(PlayerState.isPlayerActive, isTrue);

        await tester.runAsync(
          () => messenger.handlePlatformMessage(
            TvHomeService.channel.name,
            TvHomeService.channel.codec
                .encodeMethodCall(MethodCall('onLink', link)),
            (_) {},
          ),
        );
        for (var i = 0; i < 20; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(PlayerState.isPlayerActive, isFalse);
        expect(find.byType(_FakePlayer), findsNothing);
        expect(find.text('ficha'), findsNothing);
        expect(find.text('inicio'), findsOneWidget);
        expect(
          find.text('Este título ya no está en tu lista'),
          findsOneWidget,
        );
        await tester.pumpAndSettle(const Duration(seconds: 1));
      },
    );

    testWidgets('of two cards pressed in a row only the last one is opened', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final m3u = _playlist(type: PlaylistType.m3u);
      AppState.currentPlaylist = m3u;
      await tester.runAsync(() async {
        await getIt.reset();
        final db = createTestDatabase();
        getIt.registerSingleton<AppDatabase>(db);
        AppState.m3uRepository = M3uRepository();
        for (final id in ['one', 'two']) {
          await db.insertM3uSeries([
            M3uSerie(playlistId: _pl, seriesId: id, name: 'Show $id')
                .toCompanion(),
          ]);
          await db.insertM3uEpisodes([
            M3uEpisode(
              playlistId: _pl,
              seriesId: id,
              seasonNumber: 1,
              episodeNumber: 1,
              name: 'Ep',
              url: 'https://host/$id',
            ).toCompanion(),
          ]);
        }
        await TvHomeService.instance.start();
      });
      addTearDown(() async {
        AppState.currentPlaylist = null;
        AppState.m3uRepository = null;
        await tester.runAsync(() async {
          await getIt<AppDatabase>().close();
          await getIt.reset();
        });
      });
      TvHomeService.instance.supportedForTest = false;
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: appNavigatorKey,
          theme: AppThemes.darkTheme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const _FakeHome(),
        ),
      );
      await tester.pump();
      for (final id in ['one', 'two']) {
        await tester.runAsync(
          () => messenger.handlePlatformMessage(
            TvHomeService.channel.name,
            TvHomeService.channel.codec.encodeMethodCall(
              MethodCall(
                'onLink',
                TvHomeLink(playlistId: _pl, type: 'series', id: id).toUri(),
              ),
            ),
            (_) {},
          ),
        );
      }
      for (var i = 0; i < 15; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(
        tester
            .widgetList<M3uSeriesScreen>(
              find.byType(M3uSeriesScreen, skipOffstage: false),
            )
            .map((w) => w.contentItem.name),
        ['Show two'],
      );
    });

    // Looked at when pushed and never drawn: that would start the player.
    group('the card of an episode plays it', () {
      late AppDatabase db;
      final pushed = <Route<dynamic>>[];

      /// One screen, the player's: nothing left to press.
      T player<T extends Widget>() => pushed
          .whereType<MaterialPageRoute<void>>()
          .single
          .builder(appNavigatorKey.currentContext!) as T;

      Future<T> open<T extends Widget>(
        WidgetTester tester,
        Playlist playlist,
        TvHomeLink link,
        Future<void> Function() seed,
      ) async {
        SharedPreferences.setMockInitialValues({});
        pushed.clear();
        AppState.currentPlaylist = playlist;
        await tester.runAsync(() async {
          await getIt.reset();
          db = createTestDatabase();
          getIt.registerSingleton<AppDatabase>(db);
          await seed();
          await TvHomeService.instance.start();
        });
        addTearDown(() async {
          AppState.currentPlaylist = null;
          AppState.xtreamCodeRepository = null;
          await tester.runAsync(() async {
            await db.close();
            await getIt.reset();
          });
        });
        TvHomeService.instance.supportedForTest = false;
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: appNavigatorKey,
            navigatorObservers: [_Pushes(pushed)],
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const _FakeHome(),
          ),
        );
        await tester.pump();
        pushed.clear();
        await tester.runAsync(() async {
          await messenger.handlePlatformMessage(
            TvHomeService.channel.name,
            TvHomeService.channel.codec
                .encodeMethodCall(MethodCall('onLink', link.toUri())),
            (_) {},
          );
          for (var i = 0;
              i < 100 && !pushed.any((r) => r is MaterialPageRoute<void>);
              i++) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
        });
        return player<T>();
      }


      EpisodesCompanion episode(String id, int n) => EpisodesCompanion.insert(
            seriesId: 's1',
            playlistId: _pl,
            episodeId: id,
            episodeNum: n,
            title: 'Chapter $n',
            season: 1,
          );

      const link = TvHomeLink(
        playlistId: _pl,
        type: 'episode',
        id: 'ep2',
        seriesId: 's1',
        play: true,
      );

      Future<void> wait() =>
          Future<void>.delayed(const Duration(milliseconds: 200));

      Future<void> send(WidgetTester tester) => tester.runAsync(() async {
            await messenger.handlePlatformMessage(
              TvHomeService.channel.name,
              TvHomeService.channel.codec
                  .encodeMethodCall(MethodCall('onLink', link.toUri())),
              (_) {},
            );
            await wait();
          });

      testWidgets('from an Xtream list', (tester) async {
        final screen = await open<EpisodeScreen>(
          tester,
          _playlist(),
          link,
          () async {
            await db.insertSeriesStreams([_series('s1')]);
            await db.batch((b) => b.insertAll(db.episodes, [
                  for (var n = 1; n < 4; n++) episode('ep$n', n),
                ]));
          },
        );
        expect(screen.contentItem.id, 'ep2');
        expect(screen.contentItem.seriesId, 's1');
        expect(screen.episodes.map((e) => e.episodeId), ['ep1', 'ep2', 'ep3']);
      });

      testWidgets('even if its show was never opened here', (tester) async {
        final panel = _FakePanel();
        final screen = await open<EpisodeScreen>(
          tester,
          _playlist(),
          link,
          () async {
            await db.insertSeriesStreams([_series('s1')]);
            panel.read = () async {
              await db.batch((b) => b.insertAll(db.episodes, [
                    for (var n = 1; n < 4; n++) episode('ep$n', n),
                  ]));
              return db.getEpisodesBySeriesId('s1', _pl);
            };
            AppState.xtreamCodeRepository = panel;
          },
        );
        expect(panel.asked, ['s1']);
        expect(screen.contentItem.id, 'ep2');
      });

      group('that has to be asked for', () {
        late Completer<List<EpisodesData>> answer;
        late _FakePanel panel;

        final ready = EpisodesData(
          id: 1,
          seriesId: 's1',
          playlistId: _pl,
          episodeId: 'ep2',
          episodeNum: 2,
          title: 'Chapter 2',
          season: 1,
        );

        /// Presses the card and stays waiting for the panel.
        Future<void> press(WidgetTester tester) async {
          SharedPreferences.setMockInitialValues({});
          pushed.clear();
          answer = Completer();
          panel = _FakePanel()..read = () => answer.future;
          AppState.currentPlaylist = _playlist();
          AppState.xtreamCodeRepository = panel;
          await tester.runAsync(() async {
            await getIt.reset();
            db = createTestDatabase();
            getIt.registerSingleton<AppDatabase>(db);
            await db.insertSeriesStreams([_series('s1')]);
            await TvHomeService.instance.start();
          });
          addTearDown(() async {
            AppState.currentPlaylist = null;
            AppState.xtreamCodeRepository = null;
            await tester.runAsync(() async {
              await db.close();
              await getIt.reset();
            });
          });
          TvHomeService.instance.supportedForTest = false;
          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: appNavigatorKey,
              navigatorObservers: [_Pushes(pushed)],
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const _FakeHome(),
            ),
          );
          await tester.pump();
          pushed.clear();
          await send(tester);
          await tester.pump();
        }

        bool playing() => pushed.any((r) => r is MaterialPageRoute<void>);

        testWidgets('says that it is loading, and then plays', (tester) async {
          await press(tester);
          expect(find.byType(CircularProgressIndicator), findsOneWidget);
          expect(playing(), isFalse);
          await tester.runAsync(() async {
            answer.complete([ready]);
            await wait();
          });
          expect(player<EpisodeScreen>().contentItem.id, 'ep2');
        });

        testWidgets('waits for the app to be unlocked again', (tester) async {
          for (final unlocks in [true, false]) {
            await press(tester);
            final pin = Completer<bool>();
            TvHomeService.instance.appUnlocked = () => pin.future;
            lifecycle(AppLifecycleState.paused);
            lifecycle(AppLifecycleState.resumed);
            await tester.runAsync(() async {
              answer.complete([ready]);
              await wait();
            });
            expect(playing(), isFalse, reason: 'under the lock');
            await tester.runAsync(() async {
              pin.complete(unlocks);
              await wait();
            });
            expect(playing(), unlocks);
            TvHomeService.instance.resetForTest();
            TvHomeService.instance.supportedForTest = true;
            await tester.pumpWidget(const SizedBox());
          }
        });

        testWidgets('is forgotten if the user goes back or leaves',
            (tester) async {
          for (final leave in <void Function()>[
            () => appNavigatorKey.currentState!.pop(),
            () => lifecycle(AppLifecycleState.paused),
          ]) {
            await press(tester);
            leave();
            await tester.runAsync(() async {
              answer.complete([ready]);
              await wait();
            });
            expect(playing(), isFalse);
            lifecycle(AppLifecycleState.resumed);
            await tester.pump();
            expect(find.byType(CircularProgressIndicator), findsNothing);
            expect(find.byType(SnackBar), findsNothing);
            TvHomeService.instance.resetForTest();
            TvHomeService.instance.supportedForTest = true;
            await tester.pumpWidget(const SizedBox());
          }
        });

        testWidgets('is not asked for again and again', (tester) async {
          await press(tester);
          await tester.runAsync(() async {
            answer.complete([]);
            await wait();
          });
          await send(tester);
          await send(tester);
          expect(panel.asked, ['s1']);
        });
      });

      testWidgets('from an M3U list', (tester) async {
        final screen = await open<M3uEpisodeScreen>(
          tester,
          _playlist(type: PlaylistType.m3u),
          const TvHomeLink(
            playlistId: _pl,
            type: 'episode',
            id: '1.2',
            seriesId: 's1',
            play: true,
          ),
          () async {
            await db.insertM3uSeries([
              M3uSerie(playlistId: _pl, seriesId: 's1', name: 'Show')
                  .toCompanion(),
            ]);
            await db.insertM3uEpisodes([
              for (final (id, n) in [('e3', 3), ('e2', 2), ('e1', 1)])
                M3uEpisode(
                  playlistId: _pl,
                  seriesId: 's1',
                  seasonNumber: 1,
                  episodeNumber: n,
                  name: id,
                  url: 'https://host/$id',
                ).toCompanion(),
            ]);
          },
        );
        expect(screen.contentItem.id, 'https://host/e2');
        expect(screen.episodes.map((e) => e.name), ['e1', 'e2', 'e3']);
      });
    });

    test('after a reset no resume observer is left behind', () async {
      await TvHomeService.instance.start();
      TvHomeService.instance.resetForTest();
      lifecycle(AppLifecycleState.paused);
      lifecycle(AppLifecycleState.resumed);
      await pumpEventQueue();
      expect(taken, 1);
    });
  });

  group('TvHomeSettingsCard', () {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    // What the TV does with the "add this row?" dialog.
    var accept = false;
    late Map<String, bool> browsable;
    String? launcher, requestHandler;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      calls.clear();
      accept = false;
      browsable = {
        'rensi.movies': true,
        'rensi.series': false,
        'rensi.live': false,
      };
      launcher = 'com.google.android.tvlauncher';
      requestHandler = 'com.google.android.tvrecommendations';
      messenger.setMockMethodCallHandler(TvHomeService.channel, (call) async {
        calls.add(call);
        switch (call.method) {
          case 'status':
            return {
              'supported': true,
              'channels': {
                'rensi.movies': 20,
                'rensi.series': 7,
                'rensi.live': 0,
              },
              'cards': {
                'rensi.home': {'movie': 8, 'series': 8, 'live': 4, 'wn': 3},
              },
              'launcher': launcher,
              'requestHandler': requestHandler,
              'browsable': browsable,
              'watchNext': 0,
            };
          case 'requestBrowsable':
            final key = (call.arguments as Map)['key'] as String;
            if (accept) browsable[key] = true;
            return accept;
        }
        return null;
      });
      TvHomeService.instance.resetForTest();
      TvHomeService.instance.supportedForTest = true;
    });

    tearDown(() {
      TvHomeService.instance.resetForTest();
      messenger.setMockMethodCallHandler(TvHomeService.channel, null);
    });

    Future<void> pumpCard(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          // The settings card reads Rensi's theme extension.
          theme: AppThemes.darkTheme,
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(
            body: SingleChildScrollView(child: TvHomeSettingsCard()),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Iterable<Object?> requested() => calls
        .where((c) => c.method == 'requestBrowsable')
        .map((c) => (c.arguments as Map)['key']);

    testWidgets('tells a published row from one the TV actually shows', (
      tester,
    ) async {
      await pumpCard(tester);
      expect(find.text('Published: 20 cards'), findsOneWidget);
      expect(find.text('7 cards · not on the home screen yet'), findsOneWidget);
      // Only the row that is published and hidden offers the way out.
      expect(find.byKey(const ValueKey('tvHomeShowSeries')), findsOneWidget);
      expect(find.byKey(const ValueKey('tvHomeShowMovies')), findsNothing);
      expect(find.byKey(const ValueKey('tvHomeShowLive')), findsNothing);
      // Nothing is asked of the TV without a user action.
      expect(requested(), isEmpty);
    });

    testWidgets('the hidden row can be asked for again until it is shown', (
      tester,
    ) async {
      await pumpCard(tester);
      await tester.tap(find.byKey(const ValueKey('tvHomeShowSeries')));
      await tester.pumpAndSettle();
      expect(requested(), ['rensi.series']);
      // Declined: still hidden, still offered.
      expect(find.byKey(const ValueKey('tvHomeShowSeries')), findsOneWidget);

      accept = true;
      await tester.tap(find.byKey(const ValueKey('tvHomeShowSeries')));
      await tester.pumpAndSettle();
      expect(requested(), ['rensi.series', 'rensi.series']);
      expect(find.byKey(const ValueKey('tvHomeShowSeries')), findsNothing);
      expect(find.text('Published: 7 cards'), findsOneWidget);
    });

    testWidgets('turning a hidden row on asks the TV to show it', (
      tester,
    ) async {
      await UserPreferences.setTvHomePublishSeries(false);
      await pumpCard(tester);
      expect(find.byKey(const ValueKey('tvHomeShowSeries')), findsNothing);
      accept = true;
      await tester.tap(find.byKey(const ValueKey('tvHomeSeries')));
      await tester.pumpAndSettle();
      expect(await UserPreferences.getTvHomePublishSeries(), isTrue);
      expect(requested(), ['rensi.series']);
      expect(find.text('Published: 7 cards'), findsOneWidget);

      // Switching a row off, or one already shown on, asks nothing.
      calls.clear();
      await tester.tap(find.byKey(const ValueKey('tvHomeSeries')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('tvHomeMovies')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('tvHomeMovies')));
      await tester.pumpAndSettle();
      expect(requested(), isEmpty);
    });

    testWidgets('on Google TV the switches choose what the one row includes', (
      tester,
    ) async {
      launcher = 'com.google.android.apps.tv.launcherx';
      await pumpCard(tester);
      expect(
        find.text(
          "Google TV shows a single row per app. Rensi's starts with what you "
          'left unfinished; choose what follows',
        ),
        findsOneWidget,
      );
      expect(find.text('Include movies'), findsOneWidget);
      expect(find.text("8 cards in Rensi's row"), findsNWidgets(2));
      expect(find.text("4 cards in Rensi's row"), findsOneWidget);
      expect(find.textContaining("3 in Rensi's row"), findsOneWidget);
      // Its "shown" mark means nothing and there is no dialog to offer.
      expect(find.textContaining('not on the home screen'), findsNothing);
      expect(find.byIcon(Icons.add_to_home_screen), findsNothing);
      await tester.tap(find.byKey(const ValueKey('tvHomeSeries')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('tvHomeSeries')));
      await tester.pumpAndSettle();
      expect(requested(), isEmpty);
    });

    for (final (name, size, dpr) in [
      ('a TV', const Size(1920, 1080), 2.0),
      ('a phone', const Size(1170, 2532), 3.0),
    ]) {
      testWidgets('it fits and works with the keys on $name', (tester) async {
        tester.view
          ..physicalSize = size
          ..devicePixelRatio = dpr;
        addTearDown(tester.view.reset);
        launcher = 'com.google.android.apps.tv.launcherx';
        await pumpCard(tester);
        // Any overflow has already failed the test here.
        Future<void> press(LogicalKeyboardKey key) async {
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
        }

        bool focused(String key) => find
            .descendant(
              of: find.byKey(ValueKey(key)),
              matching: find.byWidgetPredicate(
                (w) => w is Focus && (w.focusNode?.hasFocus ?? false),
              ),
              matchRoot: true,
            )
            .evaluate()
            .isNotEmpty ||
            Focus.of(
                  tester.element(
                    find
                        .descendant(
                          of: find.byKey(ValueKey(key)),
                          matching: find.byType(Text),
                        )
                        .first,
                  ),
                ).hasFocus;

        await press(LogicalKeyboardKey.arrowDown);
        for (final key in [
          'tvHomeMovies',
          'tvHomeSeries',
          'tvHomeLive',
          'tvHomeWatchNext',
          'tvHomeDiagnostics',
        ]) {
          expect(focused(key), isTrue, reason: key);
          if (key == 'tvHomeWatchNext') {
            await press(LogicalKeyboardKey.select);
            expect(await UserPreferences.getTvHomeWatchNext(), isFalse);
          }
          if (key != 'tvHomeDiagnostics') {
            await press(LogicalKeyboardKey.arrowDown);
          }
        }
        await press(LogicalKeyboardKey.select);
        expect(find.text('lastWatchNextSync'), findsOneWidget);
        // The focus starts on "close".
        await press(LogicalKeyboardKey.select);
        expect(find.text('lastWatchNextSync'), findsNothing);
      });
    }

    testWidgets('an unknown launcher is not made to say more than it does', (
      tester,
    ) async {
      launcher = 'com.example.launcher';
      await pumpCard(tester);
      expect(find.text('Published: 20 cards'), findsOneWidget);
      expect(find.textContaining('7 cards sent'), findsOneWidget);
      expect(find.byIcon(Icons.add_to_home_screen), findsNothing);
    });

    testWidgets('no offer to show a row when nothing answers it', (
      tester,
    ) async {
      requestHandler = null;
      await pumpCard(tester);
      expect(find.text('7 cards · not on the home screen yet'), findsOneWidget);
      expect(find.byKey(const ValueKey('tvHomeShowSeries')), findsNothing);
    });

    testWidgets('the diagnostics can be read and copied', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      await pumpCard(tester);
      final tile = find.byKey(const ValueKey('tvHomeDiagnostics'));
      await tester.ensureVisible(tile);
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(find.text('lastWatchNextSync'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('tvHomeDiagnosticsCopy')));
      await tester.pumpAndSettle();
      expect(copied, contains('com.google.android.tvlauncher'));
      expect(copied, contains('historyEvents'));
    });
  });
}

class _FakeHome extends StatefulWidget {
  const _FakeHome();
  @override
  State<_FakeHome> createState() => _FakeHomeState();
}

class _FakeHomeState extends State<_FakeHome> {
  @override
  void initState() {
    super.initState();
    TvHomeService.instance.onHomeReady(this);
  }

  @override
  void dispose() {
    TvHomeService.instance.onHomeGone(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: Text('inicio'));
}

/// Holds the audio session until it is disposed, like the real one.
class _FakePlayer extends StatefulWidget {
  const _FakePlayer();
  @override
  State<_FakePlayer> createState() => _FakePlayerState();
}

class _FakePlayerState extends State<_FakePlayer> {
  @override
  void initState() {
    super.initState();
    PlayerState.isPlayerActive = true;
  }

  @override
  void dispose() {
    PlayerState.isPlayerActive = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Text('vídeo');
}

class _Pushes extends NavigatorObserver {
  _Pushes(this.routes);
  final List<Route<dynamic>> routes;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      routes.add(route);
}

class _FakePanel implements IptvRepository {
  late Future<List<EpisodesData>> Function() read;
  final asked = <String>[];

  @override
  Future<SeriesDetailResponse?> getSeriesInfo(
    String seriesId, {
    bool forceRefresh = false,
  }) async {
    asked.add(seriesId);
    return SeriesDetailResponse(
      seriesInfo: const SeriesInfosData(
        id: 1,
        seriesId: 's1',
        name: 'Series s1',
        playlistId: _pl,
      ),
      seasons: const [],
      episodes: await read(),
      playlistId: _pl,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
