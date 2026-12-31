import 'dart:ffi';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/qa/qa_catalogue.dart';
import 'package:rensi_iptv/qa/qa_commands.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/discovery/discovery_library.dart';
import 'package:rensi_iptv/services/discovery/discovery_service.dart';
import 'package:rensi_iptv/services/discovery/discovery_storage.dart';
import 'package:rensi_iptv/services/discovery/discovery_tmdb.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/open.dart';

import '../../../scripts/fake_panel/tmdb_server.dart' show FakeTmdb;
import 'discovery_harness.dart' show FakeNotifier, xtream;

/// El catálogo por defecto de `seed-db` (40 000 películas, 5000 series) en un
/// archivo, con 60 000 episodios y un historial de 2000. Los topes son holgados:
/// están para cazar una consulta que recorra el catálogo, no para medir la TV.
/// Con `DISCOVERY_TIMES=1` escribe los tiempos.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('catálogo grande', () async {
    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('descubrir_perf');
    open.overrideFor(OperatingSystem.linux,
        () => DynamicLibrary.open('libsqlite3.so.0'));
    final db = AppDatabase(NativeDatabase(File('${dir.path}/db.sqlite')));
    getIt.registerSingleton<AppDatabase>(db);
    final Playlist p = xtream('p1');
    AppState.currentPlaylist = p;
    addTearDown(() async {
      AppState.currentPlaylist = null;
      await getIt.reset();
      await db.close();
      await dir.delete(recursive: true);
    });
    await QaCatalogue.write(
        db, p, const QaSeedDb(movies: 40000, series: 5000, live: 0));
    await db.transaction(() async {
      // 1000 series con ficha abierta: 6 temporadas de 10.
      await db.customStatement(
          'WITH RECURSIVE n(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM n '
          'WHERE i < 59999) INSERT INTO episodes (series_id, episode_id, '
          'episode_num, title, season, playlist_id, duration_secs) '
          "SELECT CAST(5001 + i / 60 AS TEXT), 'e' || i, i % 10 + 1, "
          "'Episodio', (i % 60) / 10 + 1, 'p1', 2700 FROM n");
      // 200 series empezadas, diez episodios cada una; 150 están terminadas.
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      await db.customStatement(
          'WITH RECURSIVE n(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM n '
          'WHERE i < 1999) INSERT INTO watch_histories (playlist_id, '
          'content_type, stream_id, series_id, watch_duration, total_duration, '
          'last_watched, title) SELECT '
          "'p1', 2, 'e' || (i / 10 * 60 + CASE WHEN i / 10 < 150 THEN 50 "
          "ELSE 10 END + i % 10), CAST(5001 + i / 10 AS TEXT), 2700000, "
          "2700000, $now - i * 60 - (9 - i % 10), 'Episodio' FROM n");
    });

    final times = <String, int>{};
    Future<T> timed<T>(String name, Future<T> Function() f) async {
      final w = Stopwatch()..start();
      final r = await f();
      times[name] = w.elapsedMilliseconds;
      return r;
    }

    final disk = MemoryDiscoveryStorage();
    final s = DiscoveryService(
      database: db,
      storage: disk,
      notifier: FakeNotifier(),
      tmdb: DiscoveryTmdb(storage: disk, credential: () async => null),
      playlists: () async => [p],
      trakt: () async => TraktKnowledge.none,
      isTelevision: () => true,
    );
    addTearDown(s.dispose);
    await timed('primera vuelta (con línea base)', s.refresh);
    expect(s.upNext, hasLength(DiscoveryService.limit));
    expect(s.upNext.first.episode, isNotNull);
    await timed('tras ver un episodio', s.refresh);
    s.debugCatalogueChanged();
    await timed('tras actualizar el catálogo', s.refresh);

    final scope = await s.scope();
    final have = await timed(
        'casar 60 recomendados',
        () => s.library.find([
              for (var i = 0; i < 60; i++)
                WantedTitle(
                    tmdb: FakeTmdb.movie0 + i * 600,
                    title: FakeTmdb.title(i * 600),
                    year: 1980 + i * 600 % 45),
            ], scope, TraktKnowledge.none, series: false));
    expect(have.length, greaterThan(50));

    if (Platform.environment['DISCOVERY_TIMES'] == '1') {
      debugPrint('TIEMPOS $times · seguimiento '
          '${disk.data['episodes']?.length} bytes');
    }
    for (final e in times.entries) {
      expect(e.value, lessThan(4000), reason: e.key);
    }
  });
}
