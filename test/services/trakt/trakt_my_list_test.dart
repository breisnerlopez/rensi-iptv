import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/favorite.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/navigation/my_list.dart';
import 'package:rensi_iptv/repositories/favorites_repository.dart';
import 'package:rensi_iptv/repositories/prefs/drive_prefs.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/history_received.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/tmdb_wishlist_service.dart';
import 'package:rensi_iptv/services/trakt/trakt_endpoints.dart';
import 'package:rensi_iptv/services/trakt/trakt_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../fakes/trakt_harness.dart';
import '../../helpers/test_database.dart';

/// «Mi lista» ↔ lista de seguimiento de Trakt: favoritos del catálogo y títulos
/// guardados son lo mismo.
void main() {
  late AppDatabase db;
  late TraktHarness h;
  late FavoritesRepository favorites;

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
    favorites = FavoritesRepository();
    h = TraktHarness(db: db);
    await seedMovie(db, '1', 'Matrix ES', tmdb: 603);
    await seedMovie(db, '2', 'Forrest Gump (1994)', tmdb: 13);
    await seedSeries(db, 's', 'Dark', tmdb: 70523);
  });

  tearDown(() async {
    TraktConfig.debugClientId = null;
    AppState.currentPlaylist = null;
    h.service.dispose();
    await getIt.reset();
    await db.close();
  });

  ContentItem movie(String id, String name) =>
      ContentItem(id, name, '', ContentType.vod);
  final matrix = movie('1', 'Matrix ES');
  final dark = ContentItem('s', 'Dark', '', ContentType.series);
  Future<bool> toggle(ContentItem i) => favorites.toggleFavorite(i);
  Future<Set<String>> favs() async =>
      {for (final f in await db.getAllFavoritesAcrossPlaylists()) f.streamId};
  Future<void> send(bool on) =>
      h.service.updateSettings(() => UserPreferences.setTraktSend(on));

  /// Lo que se ve en «Mi lista».
  Future<List<String>> shown() async {
    final d = await MyList.load();
    return [
      for (final f in d.favorites) 'favorito ${f.content.name}',
      for (final w in d.wishlist) 'guardado ${w.title}',
    ];
  }

  test('envío encendido: añadir y quitar aquí llega a Trakt', () async {
    await h.connect();
    expect(h.service.listMode, TraktListMode.both);
    await toggle(matrix);
    await toggle(dark);
    await h.service.syncNow();
    expect(h.server.watchlist.toSet(), {('movie', 603), ('show', 70523)});
    expect(h.service.onTraktList('603|movie'), isTrue);
    await toggle(matrix);
    await h.service.syncNow();
    expect(h.server.watchlist, [('show', 70523)]);
    expect(h.service.onTraktList('603|movie'), isFalse);
    expect(await shown(), ['favorito Dark']);
  });

  test('envío encendido: añadir y quitar en Trakt llega aquí', () async {
    await toggle(matrix);
    h.server
      ..addWish('movie', 603)
      ..addWish('movie', 13);
    await h.connect();
    expect(await shown(), ['favorito Matrix ES', 'guardado Forrest Gump'],
        reason: 'lo que ya era favorito no se repite');
    h.server
      ..removeWish('movie', 603)
      ..removeWish('movie', 13);
    await h.service.syncNow();
    expect(await shown(), isEmpty);
    expect(await favs(), isEmpty);
  });

  test('envío apagado: el favorito es de aquí, pase lo que pase en Trakt',
      () async {
    await toggle(matrix);
    h.server
      ..addWish('movie', 603)
      ..addWish('movie', 13);
    await h.connect();
    await send(false);
    expect(h.service.listMode, TraktListMode.receive);
    await toggle(dark);
    await h.service.syncNow();
    expect(h.server.watchlist.length, 2);
    // Lo de Trakt va marcado; lo de aquí, no.
    expect(h.service.onTraktList('13|movie'), isTrue);
    expect(h.service.onTraktList('70523|tv'), isFalse);
    h.server
      ..removeWish('movie', 603)
      ..removeWish('movie', 13);
    await h.service.syncNow();
    expect((await shown()).toSet(), {'favorito Matrix ES', 'favorito Dark'});
    // Y al encender no sube nada de lo de antes.
    await send(true);
    await h.service.syncNow();
    expect(h.server.watchlist, isEmpty);
    expect(h.service.plan.isEmpty, isTrue);
  });

  test('un título en los dos sitios es una tarjeta y se quita de una vez',
      () async {
    // Con otro nombre en Trakt: solo el id dice que es el mismo.
    h.server.addWish('movie', 603);
    await h.connect();
    expect(await shown(), ['guardado The Matrix']);
    await toggle(matrix);
    expect(await shown(), ['favorito Matrix ES']);
    await toggle(matrix);
    expect(await shown(), isEmpty, reason: 'no reaparece como guardado');
    await h.service.syncNow();
    expect(h.server.watchlist, isEmpty);
  });

  test('borrar la lista o quedarse sin catálogo no es quitar el título',
      () async {
    await h.connect();
    await toggle(matrix);
    await h.service.syncNow();
    expect(h.server.watchlist, [('movie', 603)]);
    // Catálogo vacío a medio recargar: el favorito no se reconoce.
    await db.customStatement('DELETE FROM vod_streams');
    await h.service.syncNow();
    expect(h.server.watchlist, [('movie', 603)]);
    expect(await favs(), {'1'});
    // Y la lista entera fuera: el título sigue, ahora como guardado.
    await db.deletePlaylistById('p1');
    await h.service.syncNow();
    expect(h.server.watchlist, [('movie', 603)]);
    expect(await TmdbWishlistService.getKeys(), {'603|movie'});
  });

  test('lo privado no sale', () async {
    await db.customStatement(
        "UPDATE vod_streams SET category_id = 'x' WHERE stream_id = '1'");
    await UserPreferences.setLockedCategories(['x']);
    await h.connect();
    await toggle(matrix);
    await h.service.syncNow();
    expect(h.server.watchlist, isEmpty);
    expect(await favs(), {'1'});
  });

  test('los favoritos que ya había piden permiso, también al actualizar',
      () async {
    await toggle(matrix);
    await h.connect();
    expect(h.service.plan.wishes, 1);
    expect(h.server.watchlist, isEmpty);

    // Una versión anterior ya sincronizaba los deseos, pero no los favoritos.
    await h.service.decideUpload(send: true);
    h.server.watchlist.clear();
    await h.service.store.clearAccount();
    h.service.store
      ..username = h.server.username
      ..connectedAt = h.clock.value
      ..sending = true
      ..wishBefore = {}
      ..wishFavorites = null;
    await h.service.syncNow();
    expect(h.server.watchlist, isEmpty);
    expect(h.service.plan.wishes, 1);
  });

  test('sin Trakt, quitar un favorito también quita el guardado igual',
      () async {
    await TmdbWishlistService.toggle(const TmdbSearchResult(
      id: 603,
      mediaType: TmdbMediaType.movie,
      title: 'The Matrix',
      voteAverage: 0,
    ));
    await toggle(matrix);
    final card = (await MyList.load()).favorites.single;
    expect(card.wishKey, '603|movie');
    await favorites.removeFavorites(card.favIds);
    expect(await shown(), isEmpty);
    expect(h.service.listMode, TraktListMode.none);
  });

  group('recibido de otro aparato', () {
    Future<void> receive(String id, ContentType type) async {
      final f = Favorite(
        id: 'r$id',
        playlistId: 'p1',
        contentType: type,
        streamId: id,
        name: 'Recibido $id',
        createdAt: h.clock.value,
        updatedAt: h.clock.value,
      );
      SavedReceived(favorites: [
        (row: 'p1|${type.name}|$id', at: f.createdAt, had: null),
      ]).emit();
      await db.restoreFavorite(f);
    }

    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 40));
    final gump = TmdbSearchResult.fromJson(
        {'id': 13, 'mediaType': 'movie', 'title': 'Forrest Gump'});

    test('favoritos y deseos ajenos no suben; los de aquí, sí', () async {
      await h.connect();
      await h.service.start(delay: const Duration(hours: 1));
      await receive('1', ContentType.vod);
      SavedReceived(wishes: {'13|movie'}).emit();
      await TmdbWishlistService.toggle(gump);
      await toggle(dark);
      await settle();
      await h.service.syncNow();
      expect(h.server.watchlist, [('show', 70523)]);
      expect(h.service.plan.isEmpty, isTrue, reason: 'ni se ofrecen');
      // Tampoco tras cerrar y abrir la app.
      h.service.dispose();
      h.service = h.create();
      await h.service.syncNow();
      expect(h.server.watchlist, [('show', 70523)]);
      expect(await favs(), {'1', 's'});
      // Quitado y vuelto a añadir aquí, ya es de aquí.
      await toggle(matrix);
      await TmdbWishlistService.remove(gump);
      await h.service.syncNow();
      h.clock.advance(const Duration(minutes: 1));
      await toggle(matrix);
      await TmdbWishlistService.toggle(gump);
      await h.service.syncNow();
      expect(h.server.watchlist.toSet(),
          {('show', 70523), ('movie', 603), ('movie', 13)});
    });

    test('lo quitado en otro aparato no se quita de Trakt desde aquí',
        () async {
      await h.connect();
      await h.service.start(delay: const Duration(hours: 1));
      await toggle(matrix);
      await TmdbWishlistService.toggle(gump);
      await h.service.syncNow();
      expect(h.server.watchlist, hasLength(2));
      SavedReceived(
        goneFavorites: {'p1|vod|1'},
        goneWishes: {'13|movie'},
      ).emit();
      await db.deleteFavorite((await db.getAllFavorites()).single.id);
      await TmdbWishlistService.remove(gump);
      await settle();
      await h.service.syncNow();
      await h.service.syncNow();
      expect(h.server.watchlist, hasLength(2));
      expect(await shown(), isEmpty, reason: 'ni vuelve aquí');
    });

    test('quitado fuera, vuelve desde Trakt y se quita aquí: sale de Trakt',
        () async {
      await h.connect();
      await h.service.start(delay: const Duration(hours: 1));
      await TmdbWishlistService.toggle(gump);
      await h.service.syncNow();
      SavedReceived(goneWishes: {'13|movie'}).emit();
      await TmdbWishlistService.remove(gump);
      await settle();
      await h.service.syncNow();
      // El otro aparato lo quita de Trakt, y luego se añade allí de nuevo.
      h.server.removeWish('movie', 13);
      await h.service.syncNow();
      h.server.addWish('movie', 13);
      await h.service.syncNow();
      expect(await shown(), ['guardado Forrest Gump']);
      await TmdbWishlistService.remove(gump);
      await h.service.syncNow();
      expect(h.server.watchlist, isEmpty);
    });

    for (final drive in [true, false]) {
      test('lo que ya había al actualizar, con la sincronización de Drive '
          '${drive ? 'encendida: pregunta' : 'apagada: es de aquí'}', () async {
        await h.connect();
        await toggle(dark);
        await h.service.syncNow();
        await driveSyncEnabled.write(drive);
        // Llegó con la versión anterior, que no lo señalaba.
        await toggle(matrix);
        h.service.store.savedOriginKnown = false;
        await h.service.syncNow();
        expect(h.server.watchlist.contains(('movie', 603)), !drive);
        expect(h.service.plan.wishes, drive ? 1 : 0);
        // Lo que se guarde aquí desde ahora sube solo.
        await TmdbWishlistService.toggle(gump);
        await h.service.syncNow();
        expect(h.server.watchlist, contains(('movie', 13)));
        if (!drive) return;
        await h.service.decideUpload(send: true);
        await h.service.syncNow();
        expect(h.server.watchlist, contains(('movie', 603)));
      });
    }
  });
}
