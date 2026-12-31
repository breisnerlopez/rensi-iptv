import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_database.dart';

void main() {
  late AppDatabase database;

  setUp(() async {
    await getIt.reset();
    database = createTestDatabase();
    getIt.registerSingleton<AppDatabase>(database);
  });

  tearDown(() async {
    await getIt.reset();
    await database.close();
  });

  group('WatchHistoryService', () {
    test('saves and retrieves a history row', () async {
      final service = WatchHistoryService();
      await service.saveWatchHistory(
        WatchHistory(
          playlistId: 'playlist-1',
          contentType: ContentType.vod,
          streamId: 'stream-1',
          watchDuration: const Duration(minutes: 3),
          totalDuration: const Duration(minutes: 90),
          lastWatched: DateTime(2026),
          title: 'Movie',
        ),
      );

      final history = await service.getWatchHistory('playlist-1', 'stream-1');

      expect(history, isNotNull);
      expect(history!.watchDuration, const Duration(minutes: 3));
      expect(history.totalDuration, const Duration(minutes: 90));
    });

    group('position 0', () {
      WatchHistory row(Duration? at, {Duration? total, int day = 1}) =>
          WatchHistory(
            playlistId: 'p',
            contentType: ContentType.vod,
            streamId: 's',
            watchDuration: at,
            totalDuration: total,
            lastWatched: DateTime(2026, 1, day),
            title: 'Movie',
          );
      const at = Duration(minutes: 10), total = Duration(minutes: 90);

      test('of a retry that does not load does not erase where one was',
          () async {
        final service = WatchHistoryService();
        await service.saveWatchHistory(row(at, total: total));
        for (final failed in [
          row(Duration.zero, total: Duration.zero, day: 2),
          row(null, day: 3),
        ]) {
          await service.saveWatchHistory(failed);
          final saved = (await service.getWatchHistory('p', 's'))!;
          expect((saved.watchDuration, saved.totalDuration), (at, total));
          expect(saved.lastWatched, failed.lastWatched);
        }
      });

      test('is kept for what was never watched', () async {
        final service = WatchHistoryService();
        await service.saveWatchHistory(row(Duration.zero, total: total));
        final saved = (await service.getWatchHistory('p', 's'))!;
        expect(saved.watchDuration, Duration.zero);
      });

      test('starting over counts from the first second', () async {
        final service = WatchHistoryService();
        await service.saveWatchHistory(row(at, total: total));
        await service.saveWatchHistory(
          row(const Duration(seconds: 1), total: total, day: 2),
        );
        final saved = (await service.getWatchHistory('p', 's'))!;
        expect(saved.watchDuration, const Duration(seconds: 1));
      });
    });

    // Was written against getRecentlyWatched, which had no caller in lib/ and
    // is now gone. The ordering guarantee still matters — it decides the order
    // of the "Continue watching" rail — so it is asserted against the query
    // that actually feeds it.
    test('orders continue-watching by last watched descending', () async {
      final service = WatchHistoryService();
      await service.saveWatchHistory(
        WatchHistory(
          playlistId: 'playlist-1',
          contentType: ContentType.vod,
          streamId: 'old',
          lastWatched: DateTime(2026),
          watchDuration: const Duration(minutes: 10),
          totalDuration: const Duration(minutes: 90),
          title: 'Old',
        ),
      );
      await service.saveWatchHistory(
        WatchHistory(
          playlistId: 'playlist-1',
          contentType: ContentType.vod,
          streamId: 'new',
          lastWatched: DateTime(2026, 1, 2),
          watchDuration: const Duration(minutes: 5),
          totalDuration: const Duration(minutes: 90),
          title: 'New',
        ),
      );

      final history = await service.getContinueWatching('playlist-1');

      expect(history.map((item) => item.streamId), ['new', 'old']);
    });

    test('a row from another playlist is not returned', () async {
      final service = WatchHistoryService();
      await service.saveWatchHistory(
        WatchHistory(
          playlistId: 'playlist-2',
          contentType: ContentType.vod,
          streamId: 'foreign',
          lastWatched: DateTime(2026, 6),
          watchDuration: const Duration(minutes: 5),
          totalDuration: const Duration(minutes: 90),
          title: 'Foreign',
        ),
      );

      expect(await service.getContinueWatching('playlist-1'), isEmpty);
    });
  });
}
