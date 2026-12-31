import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/repositories/iptv_repository.dart';
import 'package:rensi_iptv/models/api_configuration_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/series.dart';
import 'package:rensi_iptv/models/view_state.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/navigation/home/home_rows.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/controllers/xtream_code_home_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_database.dart';
import '../integration/seed.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase database;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await getIt.reset();
    database = createTestDatabase();
    getIt.registerSingleton<AppDatabase>(database);
  });

  tearDown(() async {
    AppState.m3uRepository = null;
    AppState.xtreamCodeRepository = null;
    AppState.currentPlaylist = null;
    await getIt.reset();
    await database.close();
  });

  group('XtreamCodeHomeController default index', () {
    late XtreamCodeHomeController controller;

    setUp(() {
      AppState.currentPlaylist = Playlist(
        id: 'xtream-playlist',
        name: 'Xtream Test',
        type: PlaylistType.xtream,
        url: 'https://example.com',
        username: 'u',
        password: 'p',
        createdAt: DateTime(2026),
      );
      AppState.xtreamCodeRepository = IptvRepository(
        ApiConfig(baseUrl: 'https://example.com', username: 'u', password: 'p'),
        'xtream-playlist',
      );
    });

    tearDown(() {
      controller.dispose();
    });

    // Redesign tab layout: 0=Home, 1=Browse, 2=Live, 3=My list, 4=Settings.
    test('starts at index 0 (Home) by default', () {
      controller = XtreamCodeHomeController(false, autoLoad: false);
      expect(controller.currentIndex, 0);
    });

    test('respects explicit initialIndex', () {
      controller = XtreamCodeHomeController(false, autoLoad: false, initialIndex: 0);
      expect(controller.currentIndex, 0);
    });

    test('clamps index to valid range', () {
      controller = XtreamCodeHomeController(false, autoLoad: false, initialIndex: 99);
      expect(controller.currentIndex, 4);
    });
  });

  // Regression: refreshInBackground re-runs _loadCategories on an already-loaded
  // controller. Before the fix the rails only ever grew (.add / .insert, no
  // clear), so every successful background refresh duplicated the whole
  // catalogue on screen. A second load must REPLACE, not append.
  group('XtreamCodeHomeController catalogue reload is idempotent', () {
    late XtreamCodeHomeController controller;

    tearDown(() {
      controller.dispose();
    });

    test('a second reload rebuilds the rails instead of appending', () async {
      final playlist = await seedXtreamHome(database);
      AppState.currentPlaylist = playlist;
      AppState.xtreamCodeRepository = IptvRepository(
        ApiConfig(
          baseUrl: playlist.url!,
          username: playlist.username!,
          password: playlist.password!,
        ),
        playlist.id,
      );

      controller = XtreamCodeHomeController(false, autoLoad: false);

      await controller.debugReloadCategories();
      final liveAfterFirst = controller.liveCategories?.length ?? 0;
      final movieAfterFirst = controller.movieCategories.length;
      final seriesAfterFirst = controller.seriesCategories.length;

      // Sanity: the seed actually populated the rails.
      expect(liveAfterFirst, greaterThan(0));
      expect(movieAfterFirst, greaterThan(0));
      expect(seriesAfterFirst, greaterThan(0));

      await controller.debugReloadCategories();

      expect(controller.liveCategories?.length ?? 0, liveAfterFirst);
      expect(controller.movieCategories.length, movieAfterFirst);
      expect(controller.seriesCategories.length, seriesAfterFirst);
    });
  });

  group('la primera lectura enseña las filas según llegan', () {
    const cats = 40;
    late _SlowRepository repo;
    late XtreamCodeHomeController c;

    Future<void> start() async {
      final playlist = await seedXtreamHome(database);
      await database.customStatement('DELETE FROM categories');
      await database.customStatement('DELETE FROM vod_streams');
      await database.customStatement('DELETE FROM series_streams');
      for (final (type, table) in [('vod', 0), ('series', 1)]) {
        for (var i = 0; i < cats; i++) {
          await database.customStatement(
              'INSERT INTO categories (category_id, category_name, parent_id, '
              "playlist_id, type) VALUES ('$table$i', 'C$table $i', 0, "
              "'${playlist.id}', '$type')");
          await database.customStatement(table == 0
              ? 'INSERT INTO vod_streams (stream_id, name, stream_icon, '
                  'category_id, rating, rating5based, container_extension, '
                  "playlist_id) VALUES ('m$i', 'Peli $i', '', '$table$i', '5', "
                  "2.5, 'mp4', '${playlist.id}')"
              : 'INSERT INTO series_streams (series_id, name, category_id, '
                  "playlist_id, last_modified, added_at) VALUES ('s$i', "
                  "'Serie $i', '$table$i', '${playlist.id}', '${1700000000 + i}', "
                  '${1700000000 + i})');
        }
      }
      AppState.currentPlaylist = playlist;
      AppState.xtreamCodeRepository = repo = _SlowRepository(playlist.id);
      c = XtreamCodeHomeController(false, autoLoad: false);
      addTearDown(c.dispose);
    }

    List<String> rows() => [
          for (final x in homeCategories(c.movieCategories, c.seriesCategories))
            '${x.category.type.name}:${x.category.categoryId}',
        ];

    test('la primera tanda sale pronto y las demás van siempre debajo',
        () async {
      await start();
      final seen = <List<String>>[];
      int? readsAtFirst;
      c.addListener(() {
        if (rows().isEmpty) return;
        readsAtFirst ??= repo.reads;
        seen.add(rows());
      });
      await c.debugReloadCategories();
      expect(readsAtFirst, lessThan(5), reason: 'antes, tras las 80');
      expect(seen.first.length, 3);
      expect(seen.last.length, 2 * cats + 2);
      for (var i = 1; i < seen.length; i++) {
        expect(seen[i].take(seen[i - 1].length), seen[i - 1]);
      }
      expect(seen.length, inInclusiveRange(3, 30),
          reason: 'por tandas, no un aviso por fila');
      expect(c.viewState, ViewState.success);
    });

    test('la segunda lectura cambia todo de una vez', () async {
      await start();
      await c.debugReloadCategories();
      final all = rows();
      var notices = 0;
      c.addListener(() {
        notices++;
        expect(rows(), all);
      });
      await c.debugReloadCategories();
      expect(notices, 1);
    });

    test('una lectura adelantada por otra no pisa lo suyo', () async {
      await start();
      final first = c.debugReloadCategories();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      final second = c.debugReloadCategories();
      await first;
      expect(c.viewState, isNot(ViewState.success));
      await second;
      expect(rows().length, 2 * cats + 2);
    });

    test('«Todas las series» no trae la tabla entera y sale lo último', () async {
      await start();
      await c.debugReloadCategories();
      expect(repo.wholeTables, 0);
      expect(c.seriesCategories.first.contentItems.first.name,
          'Serie ${cats - 1}');
    });
  });
}

class _SlowRepository extends IptvRepository {
  _SlowRepository(String id)
      : super(
            ApiConfig(
                baseUrl: 'http://127.0.0.1:9', username: 'u', password: 'p'),
            id);
  int reads = 0, wholeTables = 0;

  Future<void> _read(String? category) async {
    reads++;
    if (category == null) wholeTables++;
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }

  @override
  Future<List<VodStream>?> getMovies(
      {String? categoryId, bool forceRefresh = false, int? top}) async {
    await _read(categoryId);
    return super.getMovies(categoryId: categoryId, top: top);
  }

  @override
  Future<List<SeriesStream>?> getSeries(
      {String? categoryId, bool forceRefresh = false, int? top}) async {
    await _read(categoryId);
    return super.getSeries(categoryId: categoryId, top: top);
  }
}
