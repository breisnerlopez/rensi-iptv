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
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/tv_home_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_database.dart';

const _pl = 'pl-1';

VodStream _vod(String id, {String cat = '1', int day = 1}) => VodStream(
      streamId: id,
      name: 'Movie $id',
      streamIcon: 'http://img/$id.jpg',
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
      const link =
          TvHomeLink(playlistId: _pl, type: 'movie', id: '42', play: true);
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
      final cards = [
        TvHomePayloads.movie(_vod('1'), _pl),
        TvHomePayloads.series(_series('2'), _pl),
        TvHomePayloads.live(_live('3'), _pl),
      ];
      for (final c in cards) {
        expect(c['link'], startsWith('rensi://open?'));
        expect(c['link'], isNot(contains('http')));
        expect(c.keys, isNot(contains('url')));
      }
      expect(cards[0]['type'], 'movie');
      expect(cards[1]['description'], 'Plot 2');
      expect(cards[2]['type'], 'live');
    });

    test('watchNext keeps resumable titles, one card per series', () {
      final items = TvHomePayloads.watchNext([
        _wh('ep2',
            type: ContentType.series, seriesId: 'S', minute: 9, title: 'E2'),
        _wh('ep1',
            type: ContentType.series, seriesId: 'S', minute: 8, title: 'E1'),
        _wh('m1', minute: 7, title: 'Film'),
        _wh('done', watchedMs: 5990000, minute: 6), // 99.8% → finished
        _wh('tap', watchedMs: 3000, minute: 5), // 3 s → accidental
        _wh('live', type: ContentType.liveStream, minute: 4),
        _wh('orphan', type: ContentType.series, minute: 3), // no seriesId
      ]);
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
      expect(TvHomePayloads.watchNext(many).length, TvHomePayloads.maxWatchNext);
    });
  });

  group('TvHomeService.sync', () {
    late AppDatabase db;
    final calls = <MethodCall>[];

    Map<String, dynamic> argsOf(String method, [String? key]) => calls
        .where((c) =>
            c.method == method &&
            (key == null || (c.arguments as Map)['key'] == key))
        .map((c) => Map<String, dynamic>.from(c.arguments as Map))
        .single;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await getIt.reset();
      db = createTestDatabase();
      getIt.registerSingleton<AppDatabase>(db);
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(TvHomeService.channel, (call) async {
        calls.add(call);
        switch (call.method) {
          case 'syncChannel':
            return ((call.arguments as Map)['programs'] as List).length;
          case 'syncWatchNext':
            return ((call.arguments as Map)['items'] as List).length;
          case 'removeChannel':
            return true;
        }
        return null;
      });
      TvHomeService.instance.resetForTest();
      TvHomeService.instance.supportedForTest = true;
      AppState.currentPlaylist = Playlist(
        id: _pl,
        name: 'Test',
        type: PlaylistType.xtream,
        createdAt: DateTime.utc(2026),
      );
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
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(TvHomeService.channel, null);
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
      expect(
        calls.where((c) => c.method == 'syncChannel').length,
        1,
      );
    });

    test('hidden and PIN-locked categories never reach the launcher',
        () async {
      await UserPreferences.setHiddenCategories(['H']);
      await UserPreferences.setLockedCategories(['X']);
      await TvHomeService.instance.sync();
      List<String> ids(String key) => [
            for (final p in argsOf('syncChannel', key)['programs'] as List)
              p['id'] as String,
          ];
      expect(ids('rensi.movies'), ['movie:new', 'movie:old']);
      expect(ids('rensi.series'), ['series:s1']);
      expect(ids('rensi.live'), ['live:c1']);
    });

    test('Watch Next follows its own switch', () async {
      await WatchHistoryService().saveWatchHistory(_wh('new', title: 'Film'));
      var result = await TvHomeService.instance.sync();
      expect(result['watchNext'], 1);
      expect(
        (argsOf('syncWatchNext')['items'] as List).single['title'],
        'Film',
      );

      calls.clear();
      await UserPreferences.setTvHomeWatchNext(false);
      result = await TvHomeService.instance.sync();
      expect(result['watchNext'], 0);
      // Still called, with an empty list, so stale entries are cleared.
      expect(argsOf('syncWatchNext')['items'], isEmpty);
    });

    test('without an Xtream playlist every row is removed', () async {
      AppState.currentPlaylist = null;
      final result = await TvHomeService.instance.sync();
      expect(result.values.every((n) => n == 0), isTrue);
      expect(calls.where((c) => c.method == 'removeChannel').length, 3);
      expect(calls.where((c) => c.method == 'syncChannel'), isEmpty);
    });

    test('on an unsupported device nothing is sent', () async {
      TvHomeService.instance.supportedForTest = false;
      expect(await TvHomeService.instance.sync(), isEmpty);
      expect(calls, isEmpty);
    });

    test('off Android TV the home screen leaves no pending timer', () async {
      TvHomeService.instance.supportedForTest = false;
      TvHomeService.instance.onHomeReady();
      TvHomeService.instance.scheduleSync();
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(calls, isEmpty);
    });

    test('on a TV, home-ready publishes after the debounce', () async {
      TvHomeService.instance.onHomeReady();
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(calls.where((c) => c.method == 'syncChannel').length, 3);
      TvHomeService.instance.onHomeGone();
    });

    test('a native failure does not throw', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(TvHomeService.channel, (call) async {
        throw PlatformException(code: 'tvhome');
      });
      expect(await TvHomeService.instance.sync(), isEmpty);
    });
  });
}
