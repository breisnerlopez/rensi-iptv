import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/api_configuration_model.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/series_response.dart';
import 'package:rensi_iptv/repositories/iptv_repository.dart';
import 'package:rensi_iptv/repositories/m3u_repository.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/detail/detail_player_page.dart';
import 'package:rensi_iptv/screens/detail/detail_services.dart';
import 'package:rensi_iptv/screens/detail/series_detail_model.dart';
import 'package:rensi_iptv/screens/series/episode_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'detail_harness.dart';

EpisodesCompanion _row(int season, int number, String title) =>
    EpisodesCompanion.insert(
      seriesId: 'serie1',
      episodeId: 's${season}e$number',
      episodeNum: number,
      title: title,
      season: season,
      playlistId: 'lista',
      durationSecs: const Value(2820),
      containerExtension: const Value('mkv'),
    );

class _RealHttp extends HttpOverrides {}

/// Panel que cuenta las peticiones y responde con lo que hay en la base.
class _Repo extends IptvRepository {
  _Repo()
    : super(
        ApiConfig(baseUrl: 'http://example.test', username: 'u', password: 'p'),
        'lista',
      );
  int calls = 0;
  bool forced = false;

  @override
  Future<SeriesDetailResponse?> getSeriesInfo(
    String seriesId, {
    bool forceRefresh = false,
  }) async {
    calls++;
    forced = forceRefresh;
    return SeriesDetailResponse(
      seriesInfo: const SeriesInfosData(
        id: 1,
        seriesId: 'serie1',
        name: 'La costa',
        playlistId: 'lista',
      ),
      seasons: const [],
      episodes: await harnessDb.getEpisodesBySeriesId('serie1', 'lista'),
      playlistId: 'lista',
      tmdbId: null,
    );
  }
}

void main() {
  tearDown(tearDownDetail);

  group('con la base de datos real', () {
    testWidgets('serie Xtream guardada: orden, títulos y nombre', (
      tester,
    ) async {
      await setUpDetail(FakeServices(), tv: true);
      const real = DetailServices();
      await tester.runAsync(() async {
        await harnessDb.insertEpisode(_row(2, 1, 'La costa - S02E01'));
        await harnessDb.insertEpisode(
          _row(1, 2, 'La costa - S01E02 - El regreso'),
        );
        await harnessDb.insertEpisode(_row(1, 1, 'Episodio 1'));
        await harnessDb.insertEpisode(_row(0, 1, 'Detrás de las cámaras'));
        final d = (await real.cachedSeries(seriesItem()))!;
        expect(d.episodes.map((e) => e.id), ['s1e1', 's1e2', 's2e1', 's0e1']);
        expect(d.episodes.map((e) => e.title), [
          null,
          'El regreso',
          null,
          'Detrás de las cámaras',
        ]);
        expect(d.episodes.first.duration, const Duration(minutes: 47));
        expect(d.name, 'La costa');
      });
    });

    testWidgets('el historial se escribe, avisa y se borra', (tester) async {
      await setUpDetail(FakeServices(), tv: true);
      const real = DetailServices();
      await tester.runAsync(() async {
        var events = 0;
        final sub = EventBus()
            .on<dynamic>('history_changed')
            .listen((_) => events++);
        await real.applyHistory(
          save: [seen('s1e1', 47, 47), seen('s1e2', 10, 47)],
        );
        expect(
          (await real.seriesHistory()).map((h) => h.streamId),
          unorderedEquals(['s1e1', 's1e2']),
        );
        expect(
          (await real.history('s1e2'))!.watchDuration,
          const Duration(minutes: 10),
        );
        await real.applyHistory(delete: ['s1e1']);
        expect(await real.history('s1e1'), isNull);
        await Future<void>.delayed(Duration.zero);
        expect(events, 2);
        await sub.cancel();
      });
    });

    testWidgets('serie M3U: la clave del historial es la del elemento', (
      tester,
    ) async {
      await setUpDetail(FakeServices(), tv: true);
      AppState.currentPlaylist = Playlist(
        id: 'm3u',
        name: 'M3U',
        type: PlaylistType.m3u,
        createdAt: DateTime(2026),
      );
      const real = DetailServices();
      await tester.runAsync(() async {
        await harnessDb.insertM3uItems([
          M3uItem(
            id: 'item-1',
            playlistId: 'm3u',
            url: 'http://example.test/1.mkv',
            contentType: ContentType.series,
            name: 'La costa S01E01',
          ),
        ]);
        await harnessDb.insertM3uEpisodes([
          M3uEpisodesCompanion.insert(
            playlistId: 'm3u',
            seriesId: 'serie1',
            seasonNumber: 1,
            episodeNumber: 1,
            name: 'La costa S01E01',
            url: 'http://example.test/1.mkv',
          ),
        ]);
        final d = (await real.cachedSeries(seriesItem()))!;
        final e = d.episodes.single;
        expect(e.historyKey, 'item-1');
        expect(DetailPlayerPage.historyKeyOf(e.content), 'item-1');
        expect(e.content.url, 'http://example.test/1.mkv');
      });
    });
  });

  group('servicios de la segunda ronda', () {
    VodStreamsCompanion movie(String id, String name, {int? tmdb}) =>
        VodStreamsCompanion.insert(
          streamId: id,
          name: name,
          streamIcon: '',
          categoryId: 'c1',
          rating: '7',
          rating5based: 3.5,
          containerExtension: 'mkv',
          playlistId: 'lista',
          tmdbId: Value(tmdb),
        );

    testWidgets('otras versiones: mismo título, sin remakes ni parecidos', (
      tester,
    ) async {
      await setUpDetail(FakeServices(), tv: true);
      const real = DetailServices();
      await tester.runAsync(() async {
        await harnessDb.batch(
          (b) => b.insertAll(harnessDb.vodStreams, [
            movie('m1', 'ES| El faro 4K (2021)'),
            movie('m2', 'El faro LATINO (2021)'),
            movie('m3', 'EL FARO VOSE'),
            movie('m4', 'El faro (1994)'),
            movie('m5', 'El faro del fin del mundo'),
          ]),
        );
        final v = await real.otherVersions(movieItem());
        expect(v.map((i) => i.id), unorderedEquals(['m2', 'm3']));
      });
    });

    testWidgets('serie: vale un día; luego, o al reintentar, se pide otra vez', (
      tester,
    ) async {
      await setUpDetail(FakeServices(), tv: true);
      final repo = _Repo();
      AppState.xtreamCodeRepository = repo;
      addTearDown(() => AppState.xtreamCodeRepository = null);
      const real = DetailServices();
      await tester.runAsync(() async {
        await harnessDb.insertEpisode(_row(1, 1, 'Episodio 1'));
        await real.fetchSeries(seriesItem());
        await real.fetchSeries(seriesItem());
        expect(repo.calls, 1);
        await real.fetchSeries(seriesItem(), force: true);
        expect(repo.calls, 2);
        expect(repo.forced, isTrue, reason: 'sin leer la tabla entera');

        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          'fichas.series_fetched',
          '{"lista|serie1": '
              '${DateTime.now().subtract(const Duration(hours: 25)).millisecondsSinceEpoch ~/ 1000}}',
        );
        await real.fetchSeries(seriesItem());
        expect(repo.calls, 3);
      });
    });

    testWidgets('series M3U: parecidas de su categoría', (tester) async {
      await setUpDetail(FakeServices(), tv: true);
      AppState.currentPlaylist = Playlist(
        id: 'm3u',
        name: 'M3U',
        type: PlaylistType.m3u,
        createdAt: DateTime(2026),
      );
      AppState.m3uRepository = M3uRepository();
      addTearDown(() => AppState.m3uRepository = null);
      const real = DetailServices();
      await tester.runAsync(() async {
        await harnessDb.insertM3uSeries([
          for (final (id, name, c) in [
            ('serie1', 'La costa', 'a'),
            ('serie2', 'La bahía', 'a'),
            ('serie3', 'Otra cosa', 'b'),
          ])
            M3uSeriesCompanion.insert(
              playlistId: 'm3u',
              seriesId: id,
              name: name,
              categoryId: Value(c),
            ),
        ]);
        final r = await real.similarSeries(seriesItem());
        expect(r.map((i) => i.id), ['serie2']);
      });
    });

    testWidgets('la coincidencia manual se guarda y viaja en la copia', (
      tester,
    ) async {
      await setUpDetail(FakeServices(), tv: true);
      const real = DetailServices();
      expect(await real.manualMatch(movieItem()), isNull);
      await real.setManualMatch(movieItem(), 21);
      await real.setManualMatch(seriesItem(), 0);
      expect(await real.manualMatch(movieItem()), 21);
      expect(await real.manualMatch(seriesItem()), 0);

      final copy = await UserPreferences.exportSettings();
      SharedPreferences.setMockInitialValues({});
      await UserPreferences.importSettings(copy);
      expect(await real.manualMatch(movieItem()), 21);
      await real.setManualMatch(movieItem(), null);
      expect(await real.manualMatch(movieItem()), isNull);
    });

    testWidgets('404: solo si falla con todas las extensiones', (tester) async {
      await setUpDetail(FakeServices(), tv: true);
      const real = DetailServices();
      await tester.runAsync(
        () => HttpOverrides.runZoned(() async {
          final server = await HttpServer.bind(
            InternetAddress.loopbackIPv4,
            0,
          );
          final present = <String>{};
          final asked = <String>[];
          var status = 404;
          server.listen((r) {
            asked.add('${r.method} ${r.uri.path.split('/').last}');
            r.response.statusCode = present.contains(r.uri.path.split('/').last)
                ? 200
                : status;
            r.response.close();
          });
          AppState.currentPlaylist = Playlist(
            id: 'lista',
            name: 'Prueba',
            type: PlaylistType.xtream,
            url: 'http://127.0.0.1:${server.port}',
            username: 'u',
            password: 'p',
            createdAt: DateTime(2026),
          );
          expect(await real.isGone(movieItem()), isTrue);
          present.add('m1.mp4');
          expect(await real.isGone(movieItem()), isFalse);
          asked.clear();
          present.add('m1.mkv');
          expect(await real.isGone(movieItem()), isFalse);
          expect(asked, ['HEAD m1.mkv'], reason: 'si está, no se abre nada');
          present.clear();
          status = 403; // tope de conexiones: no es que falte
          expect(await real.isGone(movieItem()), isFalse);
          await server.close(force: true);
          expect(await real.isGone(movieItem()), isFalse);
        }, createHttpClient: (c) => _RealHttp().createHttpClient(c)),
      );
    });
  });

  testWidgets('EpisodeScreen: cola en orden, sin especiales y con nombre', (
    tester,
  ) async {
    final s = FakeServices()..rows['s1e2'] = seen('s1e2', 47, 47);
    await setUpDetail(s, tv: true);
    final rows = await tester.runAsync(() async {
      for (final r in [
        _row(2, 1, 'Episodio 1'),
        _row(1, 2, 'El regreso'),
        _row(1, 1, 'Episodio 1'),
        _row(0, 1, 'Extra'),
      ]) {
        await harnessDb.insertEpisode(r);
      }
      return harnessDb.getEpisodesBySeriesId('serie1', 'lista');
    });
    await openDetail(
      tester,
      EpisodeScreen(
        seriesInfo: null,
        seasons: const [],
        episodes: rows!,
        contentItem: ContentItem('s1e2', 'x', '', ContentType.series),
      ),
    );
    final p = s.played.single;
    expect(p.queue.map((q) => q.id), ['s1e1', 's1e2', 's2e1']);
    expect(p.item.name, 'T1 E2 · El regreso');
    expect(p.start, Duration.zero, reason: 'ya visto: desde el principio');
    await atras(tester);
    expect(find.text('ORIGEN'), findsOneWidget);
  });

  testWidgets('la cola gigante se recorta alrededor del elegido', (
    tester,
  ) async {
    await setUpDetail(FakeServices(), tv: true);
    final d = seriesDetail({1: 900});
    final q = playbackQueue(d.episodes, d.episodes[499]);
    expect(q.length, kMaxQueue);
    expect(q.any((e) => e.number == 500), isTrue);
    expect(q.last.number, greaterThan(600));
  });

  testWidgets('acabar enseguida (fallo de red) no cierra el reproductor', (
    tester,
  ) async {
    await setUpDetail(FakeServices(), tv: true);
    final item = movieItem();
    await openDetail(tester, DetailPlayerPage(item: item, queue: [item]));
    expect(find.text('REPRODUCTOR'), findsOneWidget);
    EventBus().emit('cast_player_completed', 'm1');
    await calm(tester);
    expect(find.text('REPRODUCTOR'), findsOneWidget);
  });

  testWidgets('al terminar el último de la cola vuelve; antes, no', (
    tester,
  ) async {
    DetailPlayerPage.minWatch = Duration.zero;
    addTearDown(
      () => DetailPlayerPage.minWatch = const Duration(seconds: 60),
    );
    await setUpDetail(
      FakeServices()..rows['m2'] = seen('m2', 125, 125),
      tv: true,
    );
    final queue = [movieItem(id: 'm1'), movieItem(id: 'm2')];
    await openDetail(tester, DetailPlayerPage(item: queue[0], queue: queue));
    EventBus().emit('cast_player_completed', 'm1');
    await calm(tester);
    expect(find.text('REPRODUCTOR'), findsOneWidget);
    EventBus().emit('cast_player_completed', 'm2');
    await calm(tester);
    expect(find.text('ORIGEN'), findsOneWidget);
  });
}
