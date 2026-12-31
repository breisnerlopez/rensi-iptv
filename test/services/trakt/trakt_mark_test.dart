import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/detail/detail_services.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/trakt/trakt_endpoints.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../fakes/trakt_harness.dart';
import '../../helpers/test_database.dart';

/// Marcar y desmarcar «visto» en las pantallas ↔ historial de Trakt.
void main() {
  late AppDatabase db;
  late TraktHarness h;
  late CatalogRepository movies, series;
  const detail = DetailServices();

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    TraktConfig.debugClientId = 'app';
    db = createTestDatabase();
    getIt.registerSingleton<AppDatabase>(db);
    PlaylistService.invalidateCache();
    final p = Playlist(
      id: 'p1',
      name: 'Casa',
      type: PlaylistType.xtream,
      url: 'http://127.0.0.1',
      username: 'u',
      password: 'p',
      createdAt: DateTime(2026),
    );
    await db.insertPlaylist(p);
    AppState.currentPlaylist = p;
    movies = CatalogRepository(playlist: p, series: false);
    series = CatalogRepository(playlist: p, series: true);
    h = TraktHarness(db: db);
    // Las pantallas fechan con el reloj de verdad.
    h.clock.value = DateTime.now().subtract(const Duration(minutes: 5));
    await seedMovie(db, '1', 'Matrix ES', tmdb: 603);
    await seedMovie(db, '9', 'Sin identificar');
    await seedSeries(db, 's', 'Dark', tmdb: 70523, episodes: 3);
  });

  tearDown(() async {
    TraktConfig.debugClientId = null;
    AppState.currentPlaylist = null;
    h.service.dispose();
    await getIt.reset();
    await db.close();
  });

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 60));
  Future<void> connect({bool send = true}) async {
    await h.connect();
    await h.service
        .updateSettings(() => UserPreferences.setTraktSend(send));
    h.clock.value = DateTime.now();
    await h.service.start(delay: const Duration(hours: 1));
  }

  final matrix = ContentItem('1', 'Matrix ES', '', ContentType.vod);
  Set<String> plays() => {for (final p in h.server.plays) p.key};
  Future<Set<String>> local() async => {
        for (final r in await WatchHistoryService().getAllWatchHistory())
          r.streamId,
      };
  WatchHistory seen(String id, {double fraction = 1}) =>
      historyRow(id, fraction, DateTime.now(), episode: id != '1');
  const all = {'e:70523:1:1', 'e:70523:1:2', 'e:70523:1:3'};

  test('catálogo: película y serie entera, en los dos sentidos', () async {
    await connect();
    await movies.setMovieWatched(matrix, true);
    await series.setSeriesWatched('s', true);
    await settle();
    expect(plays(), {'m:603', ...all});
    await movies.setMovieWatched(matrix, false, inTrakt: true);
    await settle();
    expect(plays(), all);
    await series.setSeriesWatched('s', false, inTrakt: true);
    await settle();
    expect(plays(), isEmpty);
    await h.service.syncNow();
    expect(await local(), isEmpty);
    expect(plays(), isEmpty, reason: 'ni vuelve a subir');
  });

  test('ficha: película, episodio y temporada, en los dos sentidos', () async {
    await connect();
    Future<void> mark(List<String> ids, bool on) async {
      await detail.applyHistory(
        save: [if (on) for (final id in ids) seen(id)],
        delete: [if (!on) ...ids],
        change: HistoryChange.mark,
        inTrakt: true,
      );
      await settle();
    }

    await mark(['1'], true);
    await mark(['s-e1', 's-e2', 's-e3'], true);
    expect(plays(), {'m:603', ...all});
    await mark(['s-e2'], false);
    expect(plays(), {'m:603', 'e:70523:1:1', 'e:70523:1:3'});
    await mark(['s-e1', 's-e3'], false);
    await mark(['1'], false);
    expect(plays(), isEmpty);
  });

  test('un visto que vino de Trakt también se quita allí', () async {
    h.server.addPlay(603, at: h.clock.value.subtract(const Duration(days: 9)));
    await connect();
    expect(await local(), {'1'});
    await movies.setMovieWatched(matrix, false, inTrakt: true);
    await settle();
    expect(plays(), isEmpty);
    await h.service.syncNow();
    expect(await local(), isEmpty);
  });

  test('envío apagado: no sale nada, y lo desmarcado aquí no vuelve', () async {
    h.server.addPlay(603, at: h.clock.value.subtract(const Duration(days: 9)));
    await connect(send: false);
    expect(await local(), {'1'});
    await movies.setMovieWatched(matrix, false, inTrakt: true);
    await series.setSeriesWatched('s', true);
    await settle();
    expect(plays(), {'m:603'});
    expect(h.service.store.outbox, isEmpty);
    await h.service.syncNow();
    expect(await local(), {'s-e1', 's-e2', 's-e3'});
    // Encenderlo después tampoco lo manda.
    h.clock.value = DateTime.now().add(const Duration(seconds: 5));
    await h.service.updateSettings(() => UserPreferences.setTraktSend(true));
    await h.service.syncNow();
    expect(plays(), {'m:603'});
  });

  test('deshacer deja Trakt como estaba, sin tocar lo de antes', () async {
    h.server.addPlay(603, at: h.clock.value.subtract(const Duration(days: 9)));
    await connect();
    final before = (await WatchHistoryService().getWatchHistory('p1', '1'))!;
    final day = h.server.plays.single.at;
    await detail.applyHistory(
        delete: ['1'], change: HistoryChange.mark, inTrakt: true);
    await settle();
    expect(plays(), isEmpty);
    await detail.applyHistory(save: [before], change: HistoryChange.undo);
    await settle();
    expect(plays(), {'m:603'});
    expect(h.server.plays.single.at.difference(day).inSeconds.abs(),
        lessThan(2), reason: 'con su fecha');

    await detail.applyHistory(save: [seen('s-e1')], change: HistoryChange.mark);
    await settle();
    await detail.applyHistory(delete: ['s-e1'], change: HistoryChange.undo);
    await settle();
    expect(plays(), {'m:603'});

    // Ya estaba en Trakt: marcar y deshacer aquí no lo borra allí.
    await detail.applyHistory(delete: ['1']);
    await detail.applyHistory(save: [seen('1')], change: HistoryChange.mark);
    await settle();
    await detail.applyHistory(delete: ['1'], change: HistoryChange.undo);
    await settle();
    expect(plays(), {'m:603'});
  });

  test('quitar del historial no es desmarcar, y lo no seguro no sale',
      () async {
    await connect();
    await movies.setMovieWatched(matrix, true);
    await movies.setMovieWatched(
        ContentItem('9', 'Sin identificar', '', ContentType.vod), true);
    await settle();
    await detail.applyHistory(delete: ['1']);
    await movies.clearHistory();
    await settle();
    expect(plays(), {'m:603'});
  });

  test('sin red espera en la cola y sale después', () async {
    h.server.addPlay(603, at: h.clock.value.subtract(const Duration(days: 9)));
    await connect();
    h.http.offline = true;
    await movies.setMovieWatched(matrix, false, inTrakt: true);
    await settle();
    expect(plays(), {'m:603'});
    h.http.offline = false;
    h.clock.advance(const Duration(hours: 1));
    await h.service.syncNow();
    expect(plays(), isEmpty);
    expect(await local(), isEmpty);
  });

  int removals() =>
      h.server.log.where((l) => l.contains('/history/remove')).length;
  Future<int?> asks(CatalogRepository repo) async => h.service.playsToRemove(
      repo == movies
          ? await movies.movieRows(matrix)
          : await series.seriesRows('s'));

  test('solo aquí: 0 borrados, nada en cola y no vuelve al sincronizar',
      () async {
    h.server
      ..addPlay(603, at: DateTime(2020, 3, 4))
      ..addPlay(603, at: DateTime(2021, 3, 4));
    await connect();
    expect(await asks(movies), 2);
    await movies.setMovieWatched(matrix, false);
    await settle();
    expect(h.service.store.outbox, isEmpty);
    await h.service.syncNow();
    expect(await local(), isEmpty);
    // Recién visto aquí: Trakt lo devuelve con la fecha redondeada.
    await movies.setMovieWatched(matrix, true);
    await series.setSeriesWatched('s', true);
    await settle();
    await series.setSeriesWatched('s', false);
    await movies.setMovieWatched(matrix, false);
    await settle();
    await h.service.syncNow();
    await h.service.syncNow();
    expect(await local(), isEmpty);
    expect(removals(), 0);
    expect(plays(), {'m:603', ...all});
    // Lo que se vea después en otro aparato, sí llega.
    h.clock.advance(const Duration(hours: 2));
    h.server.addPlay(603);
    await h.service.syncNow();
    expect(await local(), {'1'});
  });

  test('solo aquí y deshacer: Trakt no se entera de ninguna de las dos',
      () async {
    h.server.addPlay(603, at: DateTime(2020, 3, 4));
    await connect();
    final before = (await WatchHistoryService().getWatchHistory('p1', '1'))!;
    await detail.applyHistory(delete: ['1'], change: HistoryChange.mark);
    await settle();
    await detail.applyHistory(save: [before], change: HistoryChange.undo);
    await settle();
    await h.service.syncNow();
    expect(await local(), {'1'});
    expect(h.server.plays, hasLength(1));
    expect(removals(), 0);
  });

  test('cuántas reproducciones se dicen, y cuándo no hay nada que preguntar',
      () async {
    for (final n in [1, 2, 3]) {
      h.server.addPlay(70523, season: 1, number: n, at: DateTime(2020, 1, n));
    }
    h.server.addPlay(70523, season: 1, number: 2, at: DateTime(2021));
    await connect();
    expect(await asks(series), 4);
    // Una copia guardada por la versión anterior no las contaba.
    h.service.store.remote.plays = null;
    await h.service.syncNow();
    expect(await asks(series), 4);
    await movies.setMovieWatched(
        ContentItem('9', 'Sin identificar', '', ContentType.vod), true);
    expect(
        await h.service.playsToRemove(await movies.movieRows(
            ContentItem('9', 'Sin identificar', '', ContentType.vod))),
        isNull);
    await h.service
        .updateSettings(() => UserPreferences.setTraktSend(false));
    expect(await asks(series), isNull);
    await series.setSeriesWatched('s', false, inTrakt: true);
    await settle();
    expect(removals(), 0, reason: 'con el envío apagado, ni pidiéndolo');
  });

  test('deshacer una marca no borra lo que otro aparato vio después',
      () async {
    await connect();
    await detail.applyHistory(save: [seen('1')], change: HistoryChange.mark);
    await settle();
    h.clock.advance(const Duration(hours: 3));
    h.server.addPlay(603);
    await h.service.syncNow();
    await detail.applyHistory(delete: ['1'], change: HistoryChange.undo);
    await settle();
    expect(h.server.plays, hasLength(2));
  });
}
