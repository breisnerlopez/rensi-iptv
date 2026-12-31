import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/screens/detail/detail_player_page.dart';
import 'package:rensi_iptv/screens/detail/detail_services.dart';
import 'package:rensi_iptv/screens/detail/series_detail_model.dart';
import 'package:rensi_iptv/screens/series/episode_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';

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
    await setUpDetail(FakeServices(), tv: true);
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
