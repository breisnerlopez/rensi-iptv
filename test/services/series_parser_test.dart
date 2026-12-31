import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/controllers/m3u_controller.dart';
import 'package:rensi_iptv/database/database.dart'
    hide Category, M3uEpisodes, M3uSeries;
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/favorite.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/m3u_series.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/m3u_parser.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_database.dart';

M3uItem _item(String name, {String? tvgName, String? group}) => M3uItem(
      id: 'i',
      playlistId: 'p',
      url: 'https://h/series/u/p/1.mkv',
      contentType: ContentType.series,
      name: name,
      tvgName: tvgName,
      groupTitle: group,
    );

void main() {
  group('an episode by its name', () {
    for (final (name, show, season, episode) in [
      // The one that was already read.
      ('The Show S02 E011', 'The Show', 2, 11),
      ('The Show Season 3 Episode 7', 'The Show', 3, 7),
      // Together, the most common of all.
      ('The Show S01E01', 'The Show', 1, 1),
      ('The Show s1e2', 'The Show', 1, 2),
      ('The Show S01E01E02', 'The Show', 1, 1),
      ('The Show S01E01 - Pilot (1080p)', 'The Show', 1, 1),
      ('The Show (2020) S10E123', 'The Show (2020)', 10, 123),
      ('The Show S2019E05', 'The Show', 2019, 5),
      ('ES: The Show 4K S01E03', 'ES: The Show 4K', 1, 3),
      ('1899 S01E04', '1899', 1, 4),
      ('9-1-1 S05E06', '9-1-1', 5, 6),
      ('24 S01E01', '24', 1, 1),
      // Separated.
      ('The Show S1 E1', 'The Show', 1, 1),
      ('The Show - S01.E02', 'The Show', 1, 2),
      ('The Show | S01 | E02', 'The Show', 1, 2),
      ('The Show [S01][E02]', 'The Show', 1, 2),
      ('The Show (S01 - E02)', 'The Show', 1, 2),
      ('The Show S01_E02', 'The Show', 1, 2),
      ('The Show S01xE02', 'The Show', 1, 2),
      ('The Show S01EP02', 'The Show', 1, 2),
      ('The Show S01 Ep. 2', 'The Show', 1, 2),
      // File names.
      ('The.Show.S01E02.1080p.WEB', 'The Show', 1, 2),
      ('the_show_1x02', 'the show', 1, 2),
      // 1x01.
      ('The Show 1x01', 'The Show', 1, 1),
      ('The Show 12x103 Title', 'The Show', 12, 103),
      ('The Show - 2×05', 'The Show', 2, 5),
      ('The Show [1X09]', 'The Show', 1, 9),
      // Spanish.
      ('La Serie T1 E1', 'La Serie', 1, 1),
      ('La Serie T01E09', 'La Serie', 1, 9),
      ('La Serie T1:E3', 'La Serie', 1, 3),
      ('La Serie T2 Cap 4', 'La Serie', 2, 4),
      ('La Serie Temporada 1 Capítulo 1', 'La Serie', 1, 1),
      ('La Serie - Temporada 1 - Capitulo 12', 'La Serie', 1, 12),
      ('La Serie temporada 3, episodio 5', 'La Serie', 3, 5),
      ('La Serie Temp. 2 Ep. 8', 'La Serie', 2, 8),
      ('La Serie 1ª Temporada 2º Episodio', 'La Serie', 1, 2),
      ('La Novela Capítulo 87', 'La Novela', 1, 87),
      ('La Novela Cap. 5', 'La Novela', 1, 5),
      ('La Novela Ep 12', 'La Novela', 1, 12),
      ('La Novela E05', 'La Novela', 1, 5),
      // The other languages of the app.
      ('A Série Temporada 2 Episódio 3', 'A Série', 2, 3),
      ('La Série Saison 1 Épisode 4', 'La Série', 1, 4),
      ('Die Serie Staffel 2 Folge 10', 'Die Serie', 2, 10),
      ('La Serie Stagione 1 Puntata 6', 'La Serie', 1, 6),
      ('Dizi 1. Sezon 2. Bölüm', 'Dizi', 1, 2),
      ('Dizi Sezon 1 Bölüm 2', 'Dizi', 1, 2),
      ('Сериал 1 сезон 2 серия', 'Сериал', 1, 2),
      ('Сериал Сезон 3 Серия 4', 'Сериал', 3, 4),
      ('المسلسل الموسم 1 الحلقة 7', 'المسلسل', 1, 7),
      ('剧名 第1季第2集', '剧名', 1, 2),
    ]) {
      test(name, () {
        final p = SeriesParser.parse(_item(name));
        expect(p, isNotNull);
        expect((p!.name, p.seasonNumber, p.episodeNumber),
            (show, season, episode));
      });
    }
  });

  group('not an episode', () {
    for (final name in [
      'Plain Movie',
      'Movie 1920x1080',
      'Movie 16x9',
      'Movie 4x4',
      'Movie 2 (2019)',
      'Apollo 13',
      'Los4 Esteros',
      'Canal E',
      'ESPN 2',
      'T5 HD',
      '',
    ]) {
      test('"$name"', () => expect(SeriesParser.parse(_item(name)), isNull));
    }
  });

  test('a name with only the number takes the show from elsewhere', () {
    String? show(M3uItem i) => SeriesParser.parse(i)?.name;
    expect(show(_item('S01E01', tvgName: 'The Show S01E01')), 'The Show');
    expect(show(_item('1x01 - Pilot', group: 'The Show')), 'The Show');
    expect(show(_item('S01E01 - The Show')), 'The Show');
    expect(show(_item('S01E01')), isNull);
    // And the number itself, when only tvg-name has it.
    expect(show(_item('Pilot', tvgName: 'The Show S01E01')), 'The Show');
  });

  group('what an address is', () {
    for (final (url, name, type) in [
      ('http://h/live/u/p/1.ts', 'Channel', ContentType.liveStream),
      ('http://h/movie/u/p/1.mkv', 'Film', ContentType.vod),
      ('http://h/series/u/p/1.mkv', 'Whatever', ContentType.series),
      // The host is not the content.
      ('http://movies.example/live/u/p/1.ts', 'Ch', ContentType.liveStream),
      ('http://movies.example/series/u/p/1.mkv', 'S', ContentType.series),
      // Files without any of those marks.
      ('http://h/files/a.mkv', 'The Show S01E01', ContentType.series),
      ('http://h/files/a.MP4?token=x', 'The Show 1x02', ContentType.series),
      ('http://h/files/a.mkv', 'Film (2020)', ContentType.vod),
      ('http://h/files/a.mkv', 'Episode 4', ContentType.vod),
      ('http://h/files/a.mkv', '10x10', ContentType.vod),
      ('http://h/u/p/1234', 'Channel', ContentType.liveStream),
      ('http://h/ch/index.m3u8', 'Channel S01E01', ContentType.liveStream),
    ]) {
      test('$url «$name»', () {
        final item = M3uParser.parseM3u('p', '#EXTINF:-1,$name\n$url').single;
        expect(item.contentType, type);
      });
    }
  });

  group('importing a list', () {
    late AppDatabase db;

    setUp(() async {
      await getIt.reset();
      SharedPreferences.setMockInitialValues({});
      db = createTestDatabase();
      getIt.registerSingleton<AppDatabase>(db);
    });

    tearDown(() async {
      await getIt.reset();
      await db.close();
    });

    Future<void> import(String m3u) async {
      final c = M3uController(
        playlistId: 'p',
        m3uItems: M3uParser.parseM3u('p', m3u),
      );
      expect(await c.loadAllData(), isTrue, reason: '${c.errorKey}');
    }

    String entry(String name, int id) =>
        '#EXTINF:-1 group-title="Drama",$name\nhttp://h/series/u/p/$id.mkv\n';

    test('S01E01 ends up as a series with its episodes', () async {
      await import('#EXTM3U\n${entry('The Show S01E01', 1)}'
          '${entry('The Show S01E02', 2)}');
      final series = await db.select(db.m3uSeries).get();
      expect(series.map((s) => s.name), ['The Show']);
      final episodes =
          await db.getM3uEpisodesBySeriesId('p', series.single.seriesId);
      expect(episodes.map((e) => e.episodeNumber), [1, 2]);
    });

    test('a refresh keeps the ids and drops what is gone', () async {
      await import('${entry('The Show S01E01', 1)}${entry('Gone S01E01', 9)}');
      final before = {
        for (final s in await db.select(db.m3uSeries).get()) s.name: s.seriesId,
      };
      final category =
          (await db.getAllCategoriesByPlaylist('p'))[CategoryType.series]!;

      await import('${entry('The Show S01E01', 1)}'
          '${entry('The Show S01E02', 2)}');
      final after = await db.select(db.m3uSeries).get();
      expect(after.single.seriesId, before['The Show']);
      expect(await db.select(db.m3uEpisodes).get(), hasLength(2));
      // A PIN-locked category is remembered by its id.
      expect(
        (await db.getAllCategoriesByPlaylist('p'))[CategoryType.series]!
            .map((c) => c.categoryId),
        category.map((c) => c.categoryId),
      );
    });

    test('an episode without a name does not take the others with it',
        () async {
      await import('#EXTINF:-1 tvg-name="Otra S01E02" group-title="S"\n'
          'http://h/series/u/p/5.mkv\n${entry('The Show S01E01', 1)}');
      final series = await db.select(db.m3uSeries).get();
      expect(series.map((s) => s.name), unorderedEquals(['Otra', 'The Show']));
      final other = series.firstWhere((s) => s.name == 'Otra').seriesId;
      expect(
        (await db.getM3uEpisodesBySeriesId('p', other)).single.name,
        'Otra S01E02',
      );
    });

    group('series stored several times by older refreshes', () {
      Future<void> store(List<String> ids) => db.insertM3uSeries([
            for (final id in ids)
              M3uSerie(playlistId: 'p', seriesId: id, name: 'The Show')
                  .toCompanion(),
          ]);
      Future<void> mark(String id, {String playlist = 'p'}) =>
          db.insertFavorite(Favorite(
            id: 'fav-$playlist-$id',
            playlistId: playlist,
            contentType: ContentType.series,
            streamId: id,
            name: 'The Show',
            createdAt: DateTime(2026),
            updatedAt: DateTime(2026),
          ));
      Future<void> watch(String id, int day) =>
          WatchHistoryService().saveWatchHistory(WatchHistory(
            playlistId: 'p',
            contentType: ContentType.series,
            streamId: 'episode-of-$id',
            seriesId: id,
            lastWatched: DateTime(2026, 1, day),
            title: 'x',
          ));
      Future<String> kept() async =>
          (await db.select(db.m3uSeries).get()).single.seriesId;
      Future<List<String>> marked([String playlist = 'p']) async => [
            for (final f in await db.getFavoritesByPlaylist(playlist))
              f.streamId,
          ];
      Future<Set<String?>> watched() async => {
            for (final h in await db.select(db.watchHistories).get())
              h.seriesId,
          };
      final show = entry('The Show S01E01', 1);

      test('the favourite one stays, and the history moves to it', () async {
        await store(['a', 'b', 'c']);
        await mark('b');
        await watch('c', 9);
        await watch('a', 1);
        await import(show);
        expect(await kept(), 'b');
        expect(await marked(), ['b']);
        expect(await watched(), {'b'});
      });

      test('several favourites become one', () async {
        await store(['a', 'b', 'c']);
        await mark('a');
        await mark('b');
        // The same id in another playlist is another series.
        await mark('a', playlist: 'other');
        await import(show);
        expect(await marked(), [await kept()]);
        expect(await marked('other'), ['a']);
      });

      test('without favourites, the last one watched', () async {
        await store(['a', 'b', 'c']);
        await watch('a', 9);
        await watch('b', 1);
        await import(show);
        expect(await kept(), 'a');
        expect(await watched(), {'a'});
      });

      test('without either, the newest', () async {
        await store(['a', 'c', 'b']);
        await import(show);
        expect(await kept(), 'b');
      });
    });

    test('a category stored twice stays hidden and locked', () async {
      await db.insertCategories([
        for (final id in ['a', 'b', 'c'])
          Category(
            categoryId: id,
            categoryName: 'Drama',
            parentId: 0,
            playlistId: 'p',
            type: CategoryType.series,
          ),
      ]);
      await UserPreferences.setHiddenCategories(['b', 'else']);
      await UserPreferences.setLockedCategories(['c']);
      await import(entry('The Show S01E01', 1));
      final id = (await db.getAllCategoriesByPlaylist('p'))[CategoryType.series]!
          .single
          .categoryId;
      expect(await UserPreferences.getHiddenCategories(),
          containsAll([id, 'else']));
      expect(await UserPreferences.getLockedCategories(), contains(id));
    });
  });

  group('the group', () {
    for (final (what, lines, group, name) in [
      ('with a comma', '#EXTINF:-1 group-title="Adultos, +18",Peli',
          'Adultos, +18', 'Peli'),
      ('in its own line', '#EXTINF:-1,Peli\n#EXTGRP:XXX', 'XXX', 'Peli'),
      ('in the line before', '#EXTGRP:XXX\n#EXTINF:-1,Peli', 'XXX', 'Peli'),
      ('empty, and in its own line',
          '#EXTINF:-1 group-title="",Peli\n#EXTGRP:XXX', 'XXX', 'Peli'),
      ('said twice', '#EXTINF:-1 group-title="A",Peli\n#EXTGRP:B', 'A', 'Peli'),
      ('a name with commas and quotes',
          '#EXTINF:-1 group-title="A",Uno, "dos, tres"', 'A',
          'Uno, "dos, tres"'),
      ('quotes left open', '#EXTINF:-1 tvg-name="5" TV" group-title="A",Peli',
          'A', 'Peli'),
    ]) {
      test(what, () {
        final item = M3uParser.parseM3u('p', '$lines\nhttp://h/1.mkv').single;
        expect((item.groupTitle, item.name), (group, name));
      });
    }

    test('does not pass on to the next one', () {
      final items = M3uParser.parseM3u(
          'p', '#EXTINF:-1,A\n#EXTGRP:XXX\nhttp://h/1\n#EXTINF:-1,B\nhttp://h/2');
      expect(items.map((i) => i.groupTitle), ['XXX', null]);
    });
  });
}
