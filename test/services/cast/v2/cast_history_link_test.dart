// Historial unificado de la TV: lo enviado cae en la lista real cuando la TV la
// tiene, y nunca queda dos veces.
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/services/cast/cast_history_link.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';

import '../../../helpers/test_database.dart';

Playlist _list(String id, String user) => Playlist(
    id: id,
    name: id,
    type: PlaylistType.xtream,
    createdAt: DateTime(2026),
    url: 'http://h:80',
    username: user,
    password: 'p');

WatchHistory _row(String pid, String id, int min, {DateTime? at, int total = 60}) =>
    WatchHistory(
      playlistId: pid,
      contentType: ContentType.series,
      streamId: id,
      seriesId: 'S',
      watchDuration: Duration(minutes: min),
      totalDuration: Duration(minutes: total),
      lastWatched: at ?? DateTime(2026, 1, 1),
      title: 'T$id',
    );

void main() {
  late AppDatabase db;
  late WatchHistoryService svc;
  setUp(() async {
    await GetIt.instance.reset();
    db = createTestDatabase();
    GetIt.instance.registerSingleton<AppDatabase>(db);
    svc = WatchHistoryService();
  });
  tearDown(() async {
    await GetIt.instance.reset();
    await db.close();
  });

  test('reconoce la lista por id o por cuenta, y no confunde cuentas', () {
    final lists = [_list('a', 'ana'), _list('b', 'berto')];
    expect(matchCastSource(lists, source: '', providerId: 'b')?.id, 'b');
    expect(
        matchCastSource(lists,
                source: castSourceKey(url: 'http://H:80/', username: 'ana'))
            ?.id,
        'a');
    expect(
        matchCastSource(lists,
            source: castSourceKey(url: 'http://h:80', username: 'otro')),
        isNull);
    expect(matchCastSource(lists, source: ''), isNull);
  });

  test('la partición antigua pasa a la lista real: una fila por título y gana '
      'el progreso más avanzado', () async {
    final cast = castHistoryPlaylistId('movil');
    await svc.saveWatchHistory(_row(cast, '1', 20));
    await svc.saveWatchHistory(_row('a', '1', 10));
    await svc.saveWatchHistory(_row(cast, '2', 5));
    await svc.saveWatchHistory(_row('a', '2', 30));
    await svc.saveWatchHistory(_row(cast, '3', 7));
    await migrateCastPartition(svc, 'movil', 'a');
    expect(await svc.getContinueWatching(cast), isEmpty);
    Future<int> min(String id) async =>
        (await svc.getWatchHistory('a', id))!.watchDuration!.inMinutes;
    expect(await min('1'), 20);
    expect(await min('2'), 30);
    expect(await min('3'), 7);
    // Repetirlo no cambia nada.
    expect(await migrateCastPartition(svc, 'movil', 'a'), 0);
  });

  group('arranque: gana el progreso más reciente', () {
    final now = DateTime(2026, 5, 1, 12);
    WatchHistory tv(int min, Duration ago) =>
        _row('a', '1', min, at: now.subtract(ago));
    int start(int phoneMs, int age, WatchHistory? row) => chooseCastStart(
        phoneMs: phoneMs, phoneAgeMs: age, tv: row, now: now);

    test('la TV vio después', () {
      expect(start(60000, 7200000, tv(20, const Duration(hours: 1))),
          20 * 60000);
    });
    test('el móvil vio después', () {
      expect(start(60000, 1000, tv(20, const Duration(hours: 1))), 60000);
    });
    test('el móvil nunca lo vio', () {
      expect(start(0, -1, tv(20, const Duration(hours: 1))), 20 * 60000);
    });
    test('visto entero en la TV: no arranca en los créditos', () {
      expect(start(0, -1, tv(59, Duration.zero)), 0);
    });
    test('reloj de la TV atrasado: el más avanzado', () {
      expect(start(60000, 1000, tv(20, const Duration(hours: -5))), 20 * 60000);
    });
  });
}
