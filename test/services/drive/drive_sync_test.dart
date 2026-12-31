import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/favorite.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/drive/drive_auth.dart';
import 'package:rensi_iptv/services/drive/drive_device.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_sync.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/tmdb_wishlist_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/test_database.dart';
import 'drive_test_support.dart';

/// Un aparato entero: base de datos, preferencias y almacén seguro propios. La
/// app los usa como globales, así que solo hay uno «encendido» cada vez.
class _Device {
  _Device(this.id, this.drive, Directory root)
      : dir = Directory('${root.path}/$id')..createSync(),
        db = createTestDatabase();

  final String id;
  final FakeGoogleDrive drive;
  final Directory dir;
  final AppDatabase db;
  Map<String, Object> prefs = {'drive_sync_enabled': true};
  Map<String, String> secrets = {};
  late DriveAuth auth;
  late DriveSync sync;
  Duration skew = Duration.zero;
  bool busy = false;

  static _Device? _on;

  Future<void> use() async {
    final last = _on;
    if (last != null) {
      final p = await SharedPreferences.getInstance();
      last.prefs = {for (final k in p.getKeys()) k: p.get(k)!};
      last.secrets = await const FlutterSecureStorage().readAll();
    }
    _on = this;
    SharedPreferences.setMockInitialValues(prefs);
    FlutterSecureStorage.setMockInitialValues(secrets);
    PlaylistService.invalidateCache();
    await GetIt.instance.reset();
    GetIt.instance.registerSingleton<AppDatabase>(db);
    auth = DriveAuth(
      config: fakeConfig,
      client: fakeHttp(drive),
      now: () => drive.now().add(skew),
    );
    sync = DriveSync(
      auth: auth,
      store: DriveSyncStore(directory: dir),
      device: () async => DriveDevice(id: id, name: id),
      retryDelay: Duration.zero,
      isBusy: () => busy,
    );
    if (secrets.isEmpty) await connect(drive, auth, DriveGrant.backup);
  }

  Future<void> run() async {
    await use();
    expect(await sync.run(), isTrue, reason: '${sync.error}');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeGoogleDrive drive;
  late DateTime clock;
  late Directory root;
  late _Device tv, phone;

  setUp(() async {
    _Device._on = null;
    clock = DateTime(2026, 5, 1, 12);
    drive = FakeGoogleDrive()
      ..now = (() => clock)
      ..accessLifetime = const Duration(days: 365);
    root = Directory.systemTemp.createTempSync('drive_sync');
    tv = _Device('tv', drive, root);
    phone = _Device('movil', drive, root);
    addTearDown(() async {
      await tv.db.close();
      await phone.db.close();
      root.deleteSync(recursive: true);
    });
  });

  void later([Duration d = const Duration(minutes: 5)]) => clock = clock.add(d);

  /// La misma fuente configurada a mano en cada aparato: otro identificador.
  Future<void> source(String id, {String password = 'x'}) =>
      PlaylistService.savePlaylist(Playlist(
        id: id,
        name: 'Casa',
        type: PlaylistType.xtream,
        url: 'http://panel.example.org',
        username: 'u',
        password: password,
        createdAt: DateTime(2026),
      ));

  Future<void> watch(String playlist, String id, int minutes) =>
      WatchHistoryService().saveWatchHistory(WatchHistory(
        playlistId: playlist,
        contentType: ContentType.vod,
        streamId: id,
        watchDuration: Duration(minutes: minutes),
        totalDuration: const Duration(minutes: 100),
        lastWatched: _Device._on!.auth.now(),
        title: 'Película $id',
      ));

  Future<int?> minutes(String playlist, String id) async =>
      (await WatchHistoryService().getWatchHistory(playlist, id))
          ?.watchDuration
          ?.inMinutes;

  Future<void> favorite(AppDatabase db, String playlist, String id) =>
      db.insertFavorite(Favorite(
        id: '$playlist-$id',
        playlistId: playlist,
        contentType: ContentType.vod,
        streamId: id,
        name: 'Fav $id',
        createdAt: clock,
        updatedAt: clock,
      ));

  test('una película al 40 % en la TV aparece al 40 % en el móvil', () async {
    await tv.use();
    await source('lista-tv');
    await watch('lista-tv', '7', 40);
    await tv.run();
    later();
    await phone.use();
    await source('lista-movil');
    await phone.run();
    expect(await minutes('lista-movil', '7'), 40);
    expect((await PlaylistService.getPlaylists()).length, 1,
        reason: 'la misma fuente no se duplica');
    // Sigue en el móvil y la TV recibe el avance.
    later();
    await watch('lista-movil', '7', 60);
    await phone.run();
    later();
    await tv.run();
    expect(await minutes('lista-tv', '7'), 60);
  });

  test('un aparato vacío recibe fuentes, favoritos, Mi lista y ajustes',
      () async {
    await tv.use();
    await source('lista-tv');
    await favorite(tv.db, 'lista-tv', '1');
    await UserPreferences.setSubtitleTrack('es');
    await UserPreferences.setVolume(33);
    await TmdbWishlistService.toggle(TmdbSearchResult.fromJson(
        {'id': 5, 'mediaType': 'movie', 'title': 'Faro'}));
    await tv.run();
    later();
    await phone.use();
    await phone.run();
    final p = (await PlaylistService.getPlaylists()).single;
    expect(p.password, 'x');
    expect((await phone.db.getAllFavorites()).single.playlistId, p.id);
    expect(await TmdbWishlistService.getItems(), hasLength(1));
    expect(await UserPreferences.getSubtitleTrack(), 'es');
    expect(await UserPreferences.getVolume(), isNot(33),
        reason: 'el volumen es de cada aparato');
  });

  test('quitar un favorito viaja; en reposo no se vuelve a subir nada',
      () async {
    await tv.use();
    await source('a');
    await favorite(tv.db, 'a', '1');
    await favorite(tv.db, 'a', '2');
    await tv.run();
    await phone.use();
    await source('b');
    await phone.run();
    expect(await phone.db.getAllFavorites(), hasLength(2));
    later();
    await phone.db.deleteFavorite(
        (await phone.db.getAllFavorites()).firstWhere((f) => f.streamId == '1').id);
    await phone.run();
    later();
    await tv.run();
    expect((await tv.db.getAllFavorites()).map((f) => f.streamId), ['2']);
    await phone.run();
    drive.log.clear();
    await tv.run();
    await phone.run();
    await tv.run();
    expect(drive.log.where((l) => l.contains('upload')), isEmpty,
        reason: 'nada cambió: los aparatos no se responden sin fin');
  });

  test('quitar una fuente no borra nada en el otro aparato, ni vuelve sola',
      () async {
    await tv.use();
    await source('a');
    await favorite(tv.db, 'a', '1');
    await tv.run();
    await phone.use();
    await source('b');
    await phone.run();
    later();
    await PlaylistService.deletePlaylist('b');
    await phone.run();
    expect(await PlaylistService.getPlaylists(), isEmpty);
    later();
    await phone.run();
    expect(await PlaylistService.getPlaylists(), isEmpty);
    await tv.run();
    expect(await tv.db.getAllFavorites(), hasLength(1));
    expect(await PlaylistService.getPlaylists(), hasLength(1));
    // Si vuelve a añadirla, recupera sus favoritos.
    later();
    await phone.use();
    await source('c');
    await phone.run();
    expect((await phone.db.getAllFavorites()).single.playlistId, 'c');
  });

  test('la misma fuente con otra contraseña: se conservan ambas', () async {
    await tv.use();
    await source('a', password: 'uno');
    await tv.run();
    await phone.use();
    await source('b', password: 'dos');
    await phone.run();
    expect((await PlaylistService.getPlaylists()).map((p) => p.password).toSet(),
        {'uno', 'dos'});
  });

  test('con contraseña de copia, las credenciales no se suben', () async {
    await tv.use();
    await source('a', password: 'clave-secreta');
    await tv.auth.store.writePassphrase('abcd');
    await tv.run();
    final text = String.fromCharCodes(drive.files.values
        .firstWhere((f) => f.properties['rensi_kind'] == 'sync')
        .bytes);
    expect(text, isNot(contains('clave-secreta')));
    expect(text, isNot(contains('panel.example.org')));
  });

  test('reloj adelantado una hora: su avance viejo no pisa al nuevo', () async {
    phone.skew = const Duration(hours: 1);
    await phone.use();
    await source('b');
    await watch('b', '7', 10);
    await phone.run();
    later(const Duration(minutes: 20));
    await tv.use();
    await source('a');
    await watch('a', '7', 50); // más tarde de verdad, con hora «anterior»
    await tv.run();
    expect(await minutes('a', '7'), 50);
    later();
    await phone.run();
    expect(await minutes('b', '7'), 50);
  });

  test('listas M3U: se emparejan por dirección, no por identificador', () async {
    Future<void> m3u(_Device d, String playlist, String item) async {
      await PlaylistService.savePlaylist(Playlist(
        id: playlist,
        name: 'M3U',
        type: PlaylistType.m3u,
        url: 'http://example.org/l.m3u',
        createdAt: DateTime(2026),
      ));
      await d.db.insertM3uItems([
        M3uItem(
          id: item,
          playlistId: playlist,
          url: 'http://example.org/peli.mp4',
          contentType: ContentType.vod,
          name: 'Peli',
        ),
      ]);
    }

    await tv.use();
    await m3u(tv, 'a', 'uuid-tv');
    await watch('a', 'uuid-tv', 25);
    await tv.run();
    await phone.use();
    await m3u(phone, 'b', 'uuid-movil');
    await phone.run();
    expect(await minutes('b', 'uuid-movil'), 25);
  });

  test('subida cortada: lo aplicado no se pierde y se completa después',
      () async {
    await tv.use();
    await source('a');
    await watch('a', '7', 40);
    await tv.run();
    await phone.use();
    await source('b');
    drive.failures
        .add(('/upload/', FakeGoogleDrive.apiError(403, 'storageQuotaExceeded')));
    expect(await phone.sync.run(), isFalse);
    expect(phone.sync.error, DriveError.storageFull);
    expect(await minutes('b', '7'), 40);
    await phone.run();
    expect(
        drive.files.values.where((f) => f.properties['rensi_kind'] == 'sync'),
        hasLength(2));
  });

  test('archivo dañado de otro aparato: se ignora solo ese', () async {
    drive.add(FakeFile(
      id: 'roto',
      name: 'rensi-sync-x.json',
      bytes: 'no es json'.codeUnits,
      properties: const {'rensi_kind': 'sync', 'rensi_device': 'x'},
      appCreated: true,
    ));
    await tv.use();
    await source('a');
    await tv.run();
  });

  test('apagada, sin cuenta o con vídeo en marcha no hace nada', () async {
    await tv.use();
    drive.log.clear();
    tv.busy = true;
    expect(await tv.sync.run(), isFalse);
    tv.busy = false;
    await UserPreferences.setDriveSyncEnabled(false);
    expect(await tv.sync.run(), isFalse);
    expect(drive.log, isEmpty);
    expect(tv.sync.error, isNull);
  });

  test('tras restaurar una copia, lo que falta no se da por borrado', () async {
    await tv.use();
    await source('a');
    await favorite(tv.db, 'a', '1');
    await tv.run();
    await phone.use();
    await source('b');
    await phone.run();
    later();
    await tv.use();
    await tv.db.deleteFavorite('a-1'); // la copia antigua no lo tenía
    await tv.sync.forgetLocal();
    await tv.run();
    expect(await tv.db.getAllFavorites(), hasLength(1));
  });
}
