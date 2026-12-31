import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/navigation/my_list.dart';
import 'package:rensi_iptv/repositories/favorites_repository.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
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
}
