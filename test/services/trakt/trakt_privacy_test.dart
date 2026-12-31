import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/tmdb_wishlist_service.dart';
import 'package:rensi_iptv/services/trakt/playback_events.dart';
import 'package:rensi_iptv/services/trakt/trakt_cast.dart';
import 'package:rensi_iptv/services/trakt/trakt_endpoints.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../fakes/trakt_harness.dart';
import '../../helpers/test_database.dart';

/// Nada de categorías ocultas, bloqueadas o de adultos, ni visto en incógnito,
/// sale hacia Trakt: ni registro, ni historial, ni posiciones, ni lista.
void main() {
  late AppDatabase db;
  late TraktHarness h;

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    TraktConfig.debugClientId = 'app';
    db = createTestDatabase();
    getIt.registerSingleton<AppDatabase>(db);
    AppState.currentPlaylist = Playlist(
      id: 'p1',
      name: 'Lista',
      type: PlaylistType.xtream,
      url: 'http://127.0.0.1',
      username: 'u',
      password: 'p',
      createdAt: DateTime(2026),
    );
    h = TraktHarness(db: db);
  });

  tearDown(() async {
    PlayerState.isPlayerActive = false;
    PlayerState.incognito.value = false;
    AppState.currentPlaylist = null;
    TraktConfig.debugClientId = null;
    h.service.dispose();
    await getIt.reset();
    await db.close();
  });

  Future<void> category(String id, String name, String type) =>
      db.customStatement(
        'INSERT INTO categories (category_id, category_name, parent_id, '
        'playlist_id, type) VALUES (?, ?, 0, ?, ?)',
        [id, name, 'p1', type],
      );
  Future<void> move(String table, String column, String id, String category) =>
      db.customStatement(
          'UPDATE $table SET category_id = ? WHERE $column = ?', [category, id]);
  Future<void> save(String id, double f, {bool episode = false, int days = 1}) =>
      WatchHistoryService().saveWatchHistory(historyRow(
          id, f, h.clock.value.subtract(Duration(days: days)),
          episode: episode));
  Set<String> plays() => {for (final p in h.server.plays) p.key};
  Iterable<String> sent() => h.server.log.where((l) =>
      l.startsWith('POST /sync') || l.startsWith('POST /scrobble'));

  Future<void> settle([int ms = 80]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  /// Ve el título [id] entero en el reproductor; [midway], a los 15 s.
  Future<void> watch(
    String id, {
    ContentType type = ContentType.vod,
    void Function()? midway,
  }) async {
    PlayerState.isPlayerActive = true;
    await h.service.start(
      delay: Duration.zero,
      events: LegacyPlaybackEvents(
        now: h.clock.call,
        elapsed: h.clock.elapsed,
        tick: const Duration(milliseconds: 20),
      ),
    );
    EventBus().emit('player_content_item', ContentItem(id, 'T', '', type));
    for (var s = 5750; s < 5780; s++) {
      if (s == 5765) midway?.call();
      EventBus().emit('cast_player_position',
          <String, dynamic>{'pos': s * 1000, 'dur': 6000 * 1000});
      await Future<void>.delayed(Duration.zero);
      h.clock.advance(const Duration(seconds: 1));
    }
    await settle();
    PlayerState.isPlayerActive = false;
    await settle();
  }

  group('al reproducir', () {
    test('una categoría normal sí se registra', () async {
      await seedMovie(db, 'x1', 'Pública', tmdb: 603);
      await h.connect();
      await watch('x1');
      expect(plays(), {'m:603'});
    });

    for (final pref in ['locked_categories', 'hidden_categories']) {
      test('$pref: ni «viendo ahora» ni visto', () async {
        await seedMovie(db, 'x1', 'Privada', tmdb: 603);
        await seedSeries(db, 's1', 'Serie privada', tmdb: 1399, episodes: 1);
        await move('series_streams', 'series_id', 's1', '1');
        (await SharedPreferences.getInstance()).setStringList(pref, ['1']);
        await h.connect();
        await watch('x1');
        await watch('s1-e1', type: ContentType.series);
        expect(sent(), isEmpty);
        expect(plays(), isEmpty);
      });
    }

    test('adultos, por el nombre de su categoría o el título', () async {
      await category('1', 'Adultos +18', 'vod');
      await seedMovie(db, 'x1', 'Cualquiera', tmdb: 603);
      await seedMovie(db, 'x2', 'Algo XXX', tmdb: 604);
      await move('vod_streams', 'stream_id', 'x2', '2');
      await h.connect();
      await watch('x1');
      await watch('x2');
      expect(sent(), isEmpty);
    });

    test('incógnito desde el principio', () async {
      await seedMovie(db, 'x1', 'Pública', tmdb: 603);
      await h.connect();
      PlayerState.incognito.value = true;
      await watch('x1');
      expect(sent(), isEmpty);
    });

    test('incógnito a mitad: se retira «viendo ahora» y nada más, aunque se quite', () async {
      await seedMovie(db, 'x1', 'Pública', tmdb: 603);
      await h.connect();
      await watch('x1', midway: () {
        PlayerState.incognito.value = true;
        PlayerState.incognito.value = false;
      });
      expect(plays(), isEmpty);
      expect(sent(), ['POST /scrobble/start', 'POST /scrobble/pause']);
      expect(h.server.watchingNow, isEmpty);
    });
  });

  group('casting, contado por el teléfono', () {
    late StreamController<TraktCastEvent> tv;

    Future<void> play({required bool Function(int minute) private}) async {
      tv = StreamController<TraktCastEvent>.broadcast(sync: true);
      addTearDown(tv.close);
      await h.connect();
      await h.service.start(
          delay: Duration.zero, cast: _Cast(tv.stream));
      TraktCastEvent event(TraktCastEventType type, int minute) =>
          TraktCastEvent(
            type: type,
            streamId: 'x1',
            contentType: 'vod',
            playlistId: 'p1',
            position: Duration(minutes: minute),
            duration: const Duration(minutes: 100),
            at: h.clock.value,
            reports: !private(minute),
            private: private(minute),
            onThisDevice: false,
          );
      for (var m = 1; m <= 100; m++) {
        h.clock.advance(const Duration(minutes: 1));
        tv.add(event(TraktCastEventType.playing, m));
      }
      tv.add(event(TraktCastEventType.completed, 100));
      await settle();
    }

    test('normal: se registra', () async {
      await seedMovie(db, 'x1', 'Pública', tmdb: 603);
      await play(private: (_) => false);
      expect(plays(), {'m:603'});
    });

    test('la TV pide no registrar: nada', () async {
      await seedMovie(db, 'x1', 'Pública', tmdb: 603);
      await play(private: (_) => true);
      expect(sent(), isEmpty);
    });

    test('la TV pasa a incógnito a mitad: lo visto antes tampoco', () async {
      await seedMovie(db, 'x1', 'Pública', tmdb: 603);
      await play(private: (m) => m > 60);
      expect(plays(), isEmpty);
      expect(sent(), ['POST /scrobble/start', 'POST /scrobble/pause']);
      expect(h.server.watchingNow, isEmpty);
    });

    test('bloqueada en el teléfono: tampoco, aunque la TV no lo sepa',
        () async {
      await seedMovie(db, 'x1', 'Bloqueada', tmdb: 603);
      await UserPreferences.setLockedCategories(['1']);
      await play(private: (_) => false);
      expect(sent(), isEmpty);
    });
  });

  test('un episodio sin cargar se juzga por su serie', () async {
    await seedSeries(db, 's1', 'Serie', tmdb: 1399);
    await move('series_streams', 'series_id', 's1', '9');
    Future<bool> ask() => h.service.library.isPrivate(
        playlistId: 'p1',
        streamId: 'sin-cargar',
        type: ContentType.series,
        seriesId: 's1');
    expect(await ask(), isFalse);
    await UserPreferences.setLockedCategories(['9']);
    expect(await ask(), isTrue);
  });

  group('al sincronizar', () {
    test('el historial privado no sube, ni se ofrece ni se empareja',
        () async {
      await category('9', 'XXX', 'series');
      await seedMovie(db, 'pub', 'Pública', tmdb: 13);
      await move('vod_streams', 'stream_id', 'pub', '2');
      await seedMovie(db, 'vista', 'Bloqueada', tmdb: 603);
      await seedMovie(db, 'media', 'Bloqueada a medias', tmdb: 604);
      await seedMovie(db, 'suelta', 'Bloqueada sin id');
      await seedSeries(db, 's1', 'Serie', tmdb: 1399, episodes: 1);
      await move('series_streams', 'series_id', 's1', '9');
      await UserPreferences.setLockedCategories(['1']);
      for (final (id, f) in [('pub', 1.0), ('vista', 1.0), ('media', .4),
          ('suelta', 1.0)]) {
        await save(id, f);
      }
      await save('s1-e1', 1, episode: true);
      await h.connect();
      expect([for (final o in h.service.plan.ops) o.target], ['m:13']);
      expect(h.service.unmatched, isEmpty);

      // Lo visto después de conectar sube sin preguntar: tampoco.
      h.clock.advance(const Duration(days: 1));
      await save('vista', 1, days: 0);
      await save('s1-e1', 1, episode: true, days: 0);
      await h.service.syncNow();
      expect(h.service.pendingCount, 0);
      expect(plays(), isEmpty);
    });

    test('M3U: manda el grupo de la serie', () async {
      await db.customStatement(
          'INSERT INTO m3u_items (id, playlist_id, url, name, group_title, '
          "content_type) VALUES ('i1', 'p1', 'http://x/1', 'Serie S01E01', "
          "'Adultos', ${ContentType.series.index})");
      await db.customStatement(
          'INSERT INTO m3u_series (playlist_id, series_id, name) '
          "VALUES ('p1', 'g1', 'Serie')");
      await db.customStatement(
          'INSERT INTO m3u_episodes (playlist_id, series_id, season_number, '
          'episode_number, name, url) '
          "VALUES ('p1', 'g1', 1, 1, 'Serie S01E01', 'http://x/1')");
      final id = await h.service.library.identify(
          playlistId: 'p1', streamId: 'i1', type: ContentType.series);
      expect(id!.private, isTrue);
    });

    test('lo que esperaba en la cola se cae al bloquear su categoría',
        () async {
      await seedMovie(db, 'x1', 'Película', tmdb: 603);
      await h.connect();
      h.http.offline = true;
      await watch('x1');
      expect(h.service.pendingCount, greaterThan(0));
      await UserPreferences.setLockedCategories(['1']);
      h.http.offline = false;
      h.clock.advance(const Duration(hours: 2));
      await h.service.syncNow(force: true);
      expect(h.service.pendingCount, 0);
      expect(plays(), isEmpty);
    });

    test('lista de deseos: solo lo que no esté únicamente en privado',
        () async {
      await seedMovie(db, 'a', 'Bloqueada', tmdb: 603);
      await seedMovie(db, 'b', 'Dos copias', tmdb: 13);
      await seedMovie(db, 'c', 'Dos copias 4K', tmdb: 13);
      await move('vod_streams', 'stream_id', 'c', '2');
      await UserPreferences.setLockedCategories(['1']);
      await h.connect();
      for (final id in [603, 13, 77]) {
        await TmdbWishlistService.toggle(TmdbSearchResult(
          id: id,
          mediaType: TmdbMediaType.movie,
          title: 'Deseo $id',
          voteAverage: 0,
        ));
      }
      await h.service.syncNow();
      final uploaded = {
        for (final t in await h.service.client.watchlist()) t.wishKey,
      };
      expect(uploaded, {'13|movie', '77|movie'});
      expect(await TmdbWishlistService.getKeys(), hasLength(3),
          reason: 'aquí no se quita nada');
    });
  });
}

class _Cast implements TraktCastSource {
  _Cast(this.events);
  @override
  final Stream<TraktCastEvent> events;
  @override
  bool get receiving => false;
  @override
  set isConnected(bool Function() value) {}
}
