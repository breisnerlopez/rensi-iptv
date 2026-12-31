import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/series.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/screens/settings/tv_home_settings_card.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';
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
      streamIcon: icon ?? 'http://img/$id.jpg',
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
      cover: 'http://img/s$id.jpg',
      plot: 'Plot $id',
      categoryId: cat,
    );

LiveStream _live(String id, {String cat = '1'}) => LiveStream(
      streamId: id,
      name: 'Channel $id',
      streamIcon: 'http://img/c$id.png',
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
      imagePath: 'http://img/$stream.jpg',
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
          _vod('4', icon: 'http://sub-user:x@img/4.jpg'),
          pl,
        ),
        TvHomePayloads.movie(
          _vod('5', icon: 'http://img/images/sub-user/abc/5.jpg'),
          pl,
        ),
        TvHomePayloads.movie(
          _vod('6', icon: 'http://img/6.jpg?u=x&p=p%40ss+w0rd'),
          pl,
        ),
        TvHomePayloads.movie(
          _vod('7', icon: 'http://img/p%40ss%20w0rd/7.jpg'),
          pl,
        ),
        TvHomePayloads.movie(_vod('8', icon: 'http://anyone:pw@img/8.jpg'), pl),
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
      expect(cards[0]['poster'], 'http://img/1.jpg');
      expect(cards[1]['description'], 'Plot 2');
      expect(cards[2]['type'], 'live');
      expect(cards[2]['poster'], 'http://img/c3.png');
      for (final leaky in cards.sublist(3)) {
        expect(leaky['poster'], '', reason: '${leaky['id']}');
      }
    });

    test('a playlist without credentials keeps every clean poster', () {
      final card = TvHomePayloads.movie(_vod('1'), _playlist(username: ''));
      expect(card['poster'], 'http://img/1.jpg');
    });

    test('watchNext keeps resumable titles, one card per series', () {
      final items = TvHomePayloads.watchNext([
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
      ], _playlist());
      expect(items.map((e) => e['title']), ['E2', 'Film']);
      final series = TvHomeLink.tryParse(items[0]['link'] as String)!;
      expect(series.type, 'series');
      expect(series.id, 'S');
      expect(series.play, isFalse);
      final movie = TvHomeLink.tryParse(items[1]['link'] as String)!;
      expect(movie.id, 'm1');
      expect(movie.play, isTrue);
      expect(items[1]['positionMs'], 600000);
      expect(items[1]['durationMs'], 6000000);
    });

    test('watchNext is capped', () {
      final many = [
        for (var i = 0; i < 30; i++) _wh('m$i', minute: 59 - i, title: 'M$i'),
      ];
      expect(
        TvHomePayloads.watchNext(many, _playlist()).length,
        TvHomePayloads.maxWatchNext,
      );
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

    Future<Object?> answer(MethodCall call) async {
      calls.add(call);
      switch (call.method) {
        case 'syncChannel':
          return ((call.arguments as Map)['programs'] as List).length;
        case 'syncWatchNext':
          return ((call.arguments as Map)['items'] as List).length;
        case 'removeChannel':
        case 'clearChannel':
          return true;
      }
      return null;
    }

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await getIt.reset();
      db = createTestDatabase();
      getIt.registerSingleton<AppDatabase>(db);
      calls.clear();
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
        ['Open series', 'Film'],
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

    test('an M3U playlist empties the rows but keeps them', () async {
      await WatchHistoryService().saveWatchHistory(_wh('new', title: 'Film'));
      await UserPreferences.setTvHomePublishLive(false);
      AppState.currentPlaylist = _playlist(type: PlaylistType.m3u);
      final result = await TvHomeService.instance.sync();
      expect(result.values.every((n) => n == 0), isTrue);
      expect(sent().where((m) => m == 'syncChannel'), isEmpty);
      expect(
        calls
            .where((c) => c.method == 'clearChannel')
            .map((c) => (c.arguments as Map)['key']),
        ['rensi.movies', 'rensi.series'],
      );
      // Deleting is reserved for the row the user switched off.
      expect(argsOf('removeChannel')['key'], 'rensi.live');
      expect(argsOf('syncWatchNext')['items'], isEmpty);
      expect(argsOf('syncWatchNext')['purge'], isFalse);
    });

    test('a row with nothing to show is emptied, not deleted', () async {
      await UserPreferences.setHiddenCategories(['1', 'H']);
      final result = await TvHomeService.instance.sync(watchNext: false);
      expect(result['rensi.live'], 0);
      expect(argsOf('clearChannel')['key'], 'rensi.live');
      expect(sent(), isNot(contains('removeChannel')));
      expect(sent(), isNot(contains('syncWatchNext')));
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
          'syncChannel',
          'syncChannel',
          'syncChannel',
          'syncWatchNext',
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
          'syncChannel',
          'syncChannel',
          'syncChannel',
          'syncWatchNext',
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

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      calls.clear();
      accept = false;
      browsable = {
        'rensi.movies': true,
        'rensi.series': false,
        'rensi.live': false,
      };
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
  });
}
