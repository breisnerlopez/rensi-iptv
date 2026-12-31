import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/api_configuration_model.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/series.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/repositories/iptv_repository.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_database.dart';

/// Answers seen in real Xtream panels, served over real HTTP.
void main() {
  late AppDatabase db;
  late HttpServer server;
  late IptvRepository repo;
  late Map<String, Object?> answers;
  var requests = 0;

  setUp(() async {
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    await getIt.reset();
    db = createTestDatabase();
    getIt.registerSingleton<AppDatabase>(db);
    answers = {};
    requests = 0;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      requests++;
      final action = request.uri.queryParameters['action'] ?? '';
      final body = answers[action];
      if (body is int) {
        request.response.statusCode = body;
      } else if (body is List<int> && body.isNotEmpty) {
        request.response.add(body);
      } else {
        // A String is sent as it is; the rest, as JSON.
        request.response.add(
          utf8.encode(body is String ? body : json.encode(body)),
        );
      }
      await request.response.close();
    });
    repo = IptvRepository(
      ApiConfig(
        baseUrl: 'http://127.0.0.1:${server.port}',
        username: 'u',
        password: 'p',
      ),
      'pl',
    );
  });

  tearDown(() async {
    await server.close(force: true);
    await getIt.reset();
    await db.close();
  });

  const rejected = {
    'user_info': {'auth': 0},
  };

  Map<String, Object?> episode(Object id, Object? n, {Object? season}) => {
        'id': id,
        'episode_num': n,
        'title': 'E$id',
        'container_extension': 'mkv',
        if (season != null) 'season': season,
        'info': {'duration_secs': 600},
      };

  group('get_series_info, episodes', () {
    final cases = <(String, Object?, Object?, List<(String, int, int)>)>[
      (
        'by season, the usual',
        {
          '1': [episode('11', 1, season: 1), episode('12', 2, season: 1)],
          '2': [episode('21', 1, season: 2)],
        },
        null,
        [('11', 1, 1), ('12', 1, 2), ('21', 2, 1)],
      ),
      (
        'a list of seasons',
        [
          [episode('11', 1, season: 1)],
          [episode('21', 1, season: 2)],
        ],
        null,
        [('11', 1, 1), ('21', 2, 1)],
      ),
      (
        'a list of seasons that do not say which',
        [
          [episode('11', 1)],
          [episode('21', 1)],
        ],
        null,
        [('11', 1, 1), ('21', 2, 1)],
      ),
      (
        'a list of seasons that starts at the specials',
        [
          [episode('01', 1)],
          [episode('11', 1)],
        ],
        [
          {'season_number': 0},
          {'season_number': 1},
        ],
        [('01', 0, 1), ('11', 1, 1)],
      ),
      (
        'a list of seasons as objects',
        [
          {
            'season_number': '3',
            'episodes': [episode('31', 1)],
          },
        ],
        null,
        [('31', 3, 1)],
      ),
      (
        'a plain list',
        [episode('11', 1, season: 1), episode('21', 1, season: '2')],
        null,
        [('11', 1, 1), ('21', 2, 1)],
      ),
      (
        'a plain list without seasons or numbers',
        [episode('11', null), episode('12', '')],
        null,
        [('11', 1, 1), ('12', 1, 2)],
      ),
      (
        'objects all the way down',
        {
          '1': {
            '0': episode('11', '1'),
            '2': episode('13', '3'),
          },
        },
        null,
        [('11', 1, 1), ('13', 1, 3)],
      ),
      (
        'numbers as text and as decimals',
        {
          '1': [episode(11, '01', season: '1'), episode(12.0, 2.0, season: 1.0)],
        },
        null,
        [('11', 1, 1), ('12', 1, 2)],
      ),
      (
        'season 0 inside another one',
        {
          '4': [episode('41', 1, season: 0)],
        },
        null,
        [('41', 4, 1)],
      ),
      (
        'null and junk in between',
        {
          '1': [
            null,
            'x',
            {'id': null},
            episode('11', 1),
          ],
          '2': null,
          '3': <Object>[],
        },
        null,
        [('11', 1, 1)],
      ),
    ];
    for (final (what, episodes, seasons, expected) in cases) {
      test(what, () async {
        answers['get_series_info'] = {
          'info': {'name': 'Show', 'last_modified': '1'},
          'seasons': seasons,
          'episodes': episodes,
        };
        final r = await repo.getSeriesInfo('7');
        expect(r, isNotNull);
        expect(
          [for (final e in r!.episodes) (e.episodeId, e.season, e.episodeNum)],
          expected,
        );
        expect(
          r.seasons.map((s) => s.seasonNumber).toSet(),
          expected.map((e) => e.$2).toSet(),
        );
      });
    }
  });

  group('get_series_info, the rest', () {
    test('without info, the catalogue tells the name', () async {
      await db.insertSeriesStreams([
        SeriesStream(
          playlistId: 'pl',
          seriesId: '7',
          name: 'From the list',
          cover: 'http://i/c.jpg',
          tmdbId: 5,
        ),
      ]);
      for (final info in [<Object>[], null, false]) {
        answers['get_series_info'] = {
          'info': info,
          'seasons': <Object>[],
          'episodes': {
            '1': [episode('11', 1)],
          },
        };
        final r = await repo.getSeriesInfo('7', forceRefresh: true);
        expect(r?.seriesInfo.name, 'From the list', reason: 'info: $info');
        expect(r!.seriesInfo.cover, 'http://i/c.jpg');
        expect(r.tmdbId, 5);
        expect(r.episodes, hasLength(1));
      }
    });

    test('odd values in every field', () async {
      answers['get_series_info'] = {
        'info': {
          'name': 'Show',
          'cast': ['Ana', 'Luis'],
          'genre': <Object>[],
          'director': null,
          'rating': 7.5,
          'rating_5based': '3,8',
          'backdrop_path': [null, '', 'http://i/b.jpg'],
          'episode_run_time': 45,
          'category_ids': [4],
          'tmdb_id': '',
          'tmdb': '99',
        },
        'seasons': {
          '1': {'season_number': '1', 'episode_count': '3', 'name': null},
        },
        'episodes': [
          {...episode('11', 1), 'info': <Object>[], 'container_extension': '.mkv'},
        ],
      };
      final r = (await repo.getSeriesInfo('7'))!;
      final i = r.seriesInfo;
      expect((i.cast, i.genre, i.director), ('Ana, Luis', '', ''));
      expect((i.rating, i.rating5based), ('7.5', 3));
      expect(i.backdropPath, 'http://i/b.jpg');
      expect(i.categoryId, '4');
      expect(r.tmdbId, 99);
      expect(r.seasons.single.episodeCount, 3);
      expect(r.episodes.single.containerExtension, 'mkv');
    });

    group('with episodes already stored', () {
      setUp(() async {
        answers['get_series_info'] = {
          'info': {'name': 'Show', 'last_modified': '1'},
          'episodes': {
            '1': [episode('11', 1)],
          },
        };
        expect((await repo.getSeriesInfo('7'))!.episodes, hasLength(1));
        requests = 0;
      });

      Future<void> expectStored({bool forceRefresh = false}) async {
        final r = await repo.getSeriesInfo('7', forceRefresh: forceRefresh);
        expect(r?.seriesInfo.name, 'Show');
        expect(r!.episodes.single.episodeId, '11');
      }

      test('no network', () async {
        await server.close(force: true);
        await expectStored();
        await expectStored(forceRefresh: true);
      });

      for (final (what, answer) in [
        ('an error', 503),
        ('a web page', '<html>Too many connections</html>'),
        ('an empty list', <Object>[]),
        ('null', null),
        ('false', false),
        ('a rejected account', rejected),
        ('empty info and episodes', {'info': [], 'episodes': []}),
      ]) {
        test('$what does not erase them', () async {
          answers['get_series_info'] = answer;
          await expectStored();
          expect(requests, 1);
          await expectStored(forceRefresh: true);
        });
      }

      test('they are not asked for again unless the catalogue changed',
          () async {
        Future<void> announce(String version) => db.insertSeriesStreams([
              SeriesStream(
                playlistId: 'pl',
                seriesId: '7',
                name: 'Show',
                lastModified: version,
              ),
            ]);
        await announce('1');
        await expectStored();
        expect(requests, 0);
        await announce('2');
        await expectStored();
        expect(requests, 1);
      });

      test('two loads at once do not write them twice', () async {
        await Future.wait([
          for (var i = 0; i < 4; i++)
            repo.getSeriesInfo('7', forceRefresh: true),
        ]);
        await expectStored(forceRefresh: true);
        expect(await db.getSeasonsBySeriesId('7', 'pl'), hasLength(1));
      });
    });

    test('nothing stored and nothing useful is null, not an empty series',
        () async {
      answers['get_series_info'] = <Object>[];
      expect(await repo.getSeriesInfo('7'), isNull);
    });
  });

  group('catalogues', () {
    Future<List<String>?> movies() async =>
        (await repo.getMoviesFromApi())?.map((m) => m.streamId).toList();
    Future<List<String>?> series() async =>
        (await repo.getSeriesFromApi())?.map((m) => m.seriesId).toList();
    Future<List<String>?> live() async =>
        (await repo.getLiveChannelsFromApi())?.map((m) => m.streamId).toList();
    Future<List<String>?> categories() async =>
        (await repo.getVodCategories(forceRefresh: true))
            ?.map((c) => c.categoryId)
            .toList();

    final kinds = {
      'get_vod_streams': ('stream_id', movies),
      'get_series': ('series_id', series),
      'get_live_streams': ('stream_id', live),
      'get_vod_categories': ('category_id', categories),
    };
    for (final MapEntry(key: action, value: (id, load)) in kinds.entries) {
      Map<String, Object?> row(Object? v) =>
          {id: v, 'name': null, 'category_name': null};

      group(action, () {
        for (final (what, answer, expected) in [
          ('numbers, text and decimals', [row(1), row('2'), row(3.0)],
              ['1', '2', '3']),
          ('an object with numbers as keys', {'0': row(1), '5': row(2)},
              ['1', '2']),
          ('junk in between', [null, 'x', <Object>[], row(null), row(1)],
              ['1']),
          ('empty', <Object>[], <String>[]),
        ]) {
          test(what, () async {
            answers[action] = answer;
            expect(await load(), expected);
          });
        }

        test('bytes that are not UTF-8', () async {
          answers[action] = [
            ...utf8.encode('[{"$id":1,"name":"Pel'),
            0xED,
            ...utf8.encode('cula"}]'),
          ];
          expect(await load(), ['1']);
        });

        group('an empty answer over a full catalogue', () {
          Future<int> stored() async => switch (action) {
                'get_vod_streams' => await db.select(db.vodStreams).get(),
                'get_series' => await db.select(db.seriesStreams).get(),
                'get_live_streams' => await db.select(db.liveStreams).get(),
                _ => await db.select(db.categories).get(),
              }
                  .length;

          setUp(() async {
            answers[action] = [row(1), row(2)];
            await load();
          });

          for (final empty in [<Object>[], <String, Object>{}]) {
            test('$empty is not believed until it is repeated', () async {
              answers[action] = empty;
              // What is stored, not a failure: the synchronisation goes on.
              expect(await load(), ['1', '2']);
              expect(await stored(), 2);
              await load();
              expect(await stored(), 0);
            });
          }

          test('has to be repeated in a row', () async {
            for (var i = 0; i < 3; i++) {
              answers[action] = <Object>[];
              await load();
              expect(await stored(), 2);
              answers[action] = [row(1), row(2)];
              await load();
            }
          });
        });

        for (final (what, answer) in [
          ('a rejected account', rejected),
          ('null', null),
          ('false', false),
          ('a web page', '<html></html>'),
          ('rows without id', [row(null)]),
        ]) {
          test('$what does not empty what is stored', () async {
            answers[action] = [row(1)];
            expect(await load(), ['1']);
            answers[action] = answer;
            await load();
            final stored = switch (action) {
              'get_vod_streams' => await db.select(db.vodStreams).get(),
              'get_series' => await db.select(db.seriesStreams).get(),
              'get_live_streams' => await db.select(db.liveStreams).get(),
              _ => await db.select(db.categories).get(),
            };
            expect(stored, hasLength(1));
          });
        }
      });
    }

    test('the fields of a film', () {
      final v = VodStream.fromJson({
        'stream_id': 12.0,
        'name': 'Film',
        'stream_icon': null,
        'category_id': null,
        'category_ids': [8, 9],
        'rating': 7,
        'rating_5based': '3,5',
        'container_extension': '.mp4',
        'added': '1700000000000',
        'genre': ['Drama', 'Acción'],
        'youtube_trailer': <Object>[],
      }, 'pl');
      expect((v.streamId, v.streamIcon, v.categoryId), ('12', '', '8'));
      expect((v.rating, v.rating5based), ('7', 3.5));
      expect(v.containerExtension, 'mp4');
      expect(v.createdAt!.toUtc().year, 2023);
      expect((v.genre, v.youtubeTrailer), ('Drama, Acción', ''));
    });

    test('the fields of a series', () {
      final s = SeriesStream.fromJson({
        'series_id': '5',
        'name': 'Show',
        'cover': false == true ? '' : null,
        'cast': <String, Object>{},
        'release_date': '2020-01-01',
        'backdrop_path': '["http://i/1.jpg","http://i/2.jpg"]',
        'rating_5based': 'N/A',
        'category_id': 3.0,
      }, 'pl');
      expect((s.cast, s.releaseDate), ('', '2020-01-01'));
      expect(s.backdropPath, ['http://i/1.jpg', 'http://i/2.jpg']);
      expect((s.rating5based, s.categoryId), (0.0, '3'));
    });
  });

  group('the archive of a channel', () {
    test('is stored, so that there is catch-up', () async {
      answers['get_live_streams'] = [
        {'stream_id': 1, 'name': 'A', 'tv_archive': 1, 'tv_archive_duration': '7'},
        {'stream_id': 2, 'name': 'B', 'tv_archive': '1.0', 'tv_archive_duration': 3.0},
        {'stream_id': 3, 'name': 'C', 'tv_archive': true, 'tv_archive_duration': 2},
        {'stream_id': 4, 'name': 'D', 'tv_archive': null},
      ];
      await repo.getLiveChannelsFromApi();
      final stored = {
        for (final LiveStream c in (await repo.getLiveChannels())!)
          c.streamId: (c.hasArchive, c.tvArchiveDuration),
      };
      expect(stored, {
        '1': (true, 7),
        '2': (true, 3),
        '3': (true, 2),
        '4': (false, 0),
      });
    });
  });

  group('get_short_epg', () {
    Map<String, Object?> programme(Object start) => {
          'id': 1,
          'title': base64.encode(utf8.encode('News')),
          'start_timestamp': start,
          'stop_timestamp': 1700003600,
        };
    for (final (what, answer, count) in [
      ('the usual', {'epg_listings': [programme('1700000000')]}, 1),
      ('the bare list', [programme(1700000000)], 1),
      ('an object with numbers as keys',
          {'epg_listings': {'0': programme(1700000000)}}, 1),
      ('null', {'epg_listings': null}, 0),
      ('false', {'epg_listings': false}, 0),
      ('nothing at all', <Object>[], 0),
      ('junk in between',
          {'epg_listings': [null, 'x', programme(1700000000), programme('')]},
          1),
    ]) {
      test(what, () async {
        answers['get_short_epg'] = answer;
        expect(await repo.getShortEpg('1'), hasLength(count));
      });
    }

    test('a rejected account is a failure, not a channel without a guide',
        () async {
      answers['get_short_epg'] = rejected;
      expect(await repo.getShortEpg('1'), isNull);
    });
  });

  group('get_vod_info', () {
    test('info and movie_data are always objects', () async {
      answers['get_vod_info'] = {
        'info': <Object>[],
        'movie_data': {'stream_id': 1},
      };
      final r = (await repo.getVodInfo('1'))!;
      expect(r['info'], <String, dynamic>{});
      expect((r['movie_data'] as Map)['stream_id'], 1);
    });

    for (final answer in [<Object>[], null, rejected]) {
      test('$answer is no film', () async {
        answers['get_vod_info'] = answer;
        expect(await repo.getVodInfo('1'), isNull);
      });
    }
  });

  group('the account', () {
    test('odd values', () async {
      answers[''] = {
        'user_info': {
          'username': 'u',
          'auth': '1',
          'exp_date': null,
          'max_connections': 2,
          'allowed_output_formats': null,
        },
        'server_info': <Object>[],
      };
      final r = (await repo.getPlayerInfo())!;
      expect((r.userInfo.auth, r.userInfo.maxConnections), (1, '2'));
      expect(r.serverInfo.timezone, '');
    });

    test('something else is not stored as an account', () async {
      for (final answer in [<Object>[], null, {'user_info': <Object>[]}]) {
        answers[''] = answer;
        expect(await repo.getPlayerInfo(), isNull);
      }
      expect(await db.getUserInfoByPlaylistId('pl'), isNull);
    });
  });

  test('a series stored twice by an older version can still be opened',
      () async {
    for (var i = 0; i < 2; i++) {
      await db.insertSeriesInfo(
        const SeriesInfosCompanion(
          seriesId: Value('7'),
          playlistId: Value('pl'),
          name: Value('Show'),
        ),
      );
    }
    answers['get_series_info'] = {
      'info': {'name': 'Show'},
      'episodes': {
        '1': [episode('11', 1)],
      },
    };
    expect((await repo.getSeriesInfo('7'))?.episodes, hasLength(1));
  });
}
