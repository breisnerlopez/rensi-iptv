import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:collection/collection.dart';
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
import 'package:rensi_iptv/services/backup/restore_hooks.dart';
import 'package:rensi_iptv/services/drive/drive_auth.dart';
import 'package:rensi_iptv/services/drive/drive_device.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_sync.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/history_received.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/sync/sync_collections.dart';
import 'package:rensi_iptv/services/sync/sync_journal.dart';
import 'package:rensi_iptv/services/tmdb_wishlist_service.dart';
import 'package:rensi_iptv/services/trakt/trakt_library.dart';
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
    last?.sync.dispose();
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
    if (secrets.isEmpty) {
      await connect(drive, auth, DriveGrant.backup);
      await auth.store.writePassphrase('clave de copia');
    }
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
    SyncJournal.now = () => _Device._on!.auth.now();
    addTearDown(() => SyncJournal.now = DateTime.now);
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

  /// Al minuto más cercano: lo que llega de otro aparato se guarda diez
  /// segundos antes, para retomar sin perder la última frase.
  Future<int?> minutes(String playlist, String id) async {
    final d = (await WatchHistoryService().getWatchHistory(playlist, id))
        ?.watchDuration;
    return d == null ? null : (d.inSeconds + 30) ~/ 60;
  }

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

  /// (Re)lee la lista: Rensi inventa identificadores nuevos.
  Future<void> catalogue(_Device d, String playlist, int items,
      {String prefix = ''}) async {
    await d.db.deleteAllM3uItems(playlist);
    await d.db.insertM3uItems([
      for (var i = 0; i < items; i++)
        M3uItem(
          id: '$prefix$playlist-$i',
          playlistId: playlist,
          url: 'http://example.org/peli$i.mp4',
          contentType: ContentType.vod,
          name: 'Peli $i',
        ),
    ]);
  }

  Future<List<Favorite>> favorites() =>
      _Device._on!.db.getAllFavorites();

  /// Como «quitar de favoritos» en la app: se anota y se borra.
  Future<void> removeFavorite(String id) async {
    final f = (await favorites()).firstWhere((f) => f.streamId == id);
    await SyncJournal.favoriteRemoved(f);
    await _Device._on!.db.deleteFavorite(f.id);
  }

  Future<int> historySize() async =>
      (await WatchHistoryService().getAllWatchHistory()).length;

  Future<void> m3u(_Device d, String playlist, int items,
      {String prefix = ''}) async {
    await PlaylistService.savePlaylist(Playlist(
      id: playlist,
      name: 'M3U',
      type: PlaylistType.m3u,
      url: 'http://example.org/l.m3u',
      createdAt: DateTime(2026),
    ));
    await catalogue(d, playlist, items, prefix: prefix);
  }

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

  test('el historial que llega se anuncia como ajeno; el propio, no', () async {
    final received = <HistoryReceived>[];
    final sub = EventBus()
        .on<HistoryReceived>(HistoryReceived.event)
        .listen(received.add);
    addTearDown(sub.cancel);
    await tv.use();
    await source('lista-tv');
    await watch('lista-tv', '7', 40);
    final at = _Device._on!.auth.now();
    await tv.run();
    later();
    await tv.run();
    expect(received, isEmpty);
    await phone.use();
    await source('lista-movil');
    await watch('lista-movil', '8', 10);
    await phone.run();
    final row = received.single.rows.single;
    expect(row.playlistId, 'lista-movil');
    expect(row.at.difference(at).inSeconds, 0);
    // Es la fecha con la que ha quedado guardada.
    final saved =
        await WatchHistoryService().getWatchHistory('lista-movil', '7');
    expect(row.at.difference(saved!.lastWatched).inSeconds, 0);
  });

  test('«Mi lista» que llega o se quita fuera se anuncia; la propia, no',
      () async {
    final got = <SavedReceived>[];
    final sub =
        EventBus().on<SavedReceived>(SavedReceived.event).listen(got.add);
    addTearDown(sub.cancel);
    final faro = TmdbSearchResult.fromJson(
        {'id': 5, 'mediaType': 'movie', 'title': 'Faro'});
    await tv.use();
    await source('a');
    await favorite(tv.db, 'a', '1');
    await TmdbWishlistService.toggle(faro);
    await tv.run();
    later();
    await tv.run();
    expect(got, isEmpty);
    await phone.use();
    await source('b');
    await phone.run();
    final saved = (await phone.db.getAllFavorites()).single;
    final f = got.expand((r) => r.favorites).single;
    expect(f.row, TraktFavorites.rowKey(saved));
    expect(f.at.difference(saved.createdAt).inSeconds, 0);
    expect(f.had, isNull);
    expect(got.expand((r) => r.wishes), ['5|movie']);
    got.clear();
    later();
    await tv.use();
    await removeFavorite('1');
    await TmdbWishlistService.remove(faro);
    await tv.run();
    later();
    await phone.use();
    await phone.run();
    expect(got.expand((r) => r.goneFavorites), [TraktFavorites.rowKey(saved)]);
    expect(got.expand((r) => r.goneWishes), ['5|movie']);
  });

  test('un aparato vacío recibe favoritos, Mi lista y ajustes; no fuentes',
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
    expect(await PlaylistService.getPlaylists(), isEmpty);
    later();
    await source('lista-movil');
    await phone.run();
    expect((await phone.db.getAllFavorites()).single.playlistId, 'lista-movil');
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
    await removeFavorite('1');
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

  for (final passphrase in [null, 'abcd']) {
    test('el archivo subido no lleva credenciales, sesiones ni PIN '
        '(${passphrase == null ? 'sin' : 'con'} contraseña)', () async {
      const direct = 'http://panel.example.org/movie/usuario-m3u/clave-m3u/1.mp4';
      await tv.use();
      await source('a', password: 'clave-xtream');
      await favorite(tv.db, 'a', '1');
      await PlaylistService.savePlaylist(Playlist(
        id: 'm',
        name: 'M3U',
        type: PlaylistType.m3u,
        url: 'http://panel.example.org/get.php'
            '?username=usuario-m3u&password=clave-m3u',
        createdAt: DateTime(2026),
      ));
      await tv.db.insertM3uItems([
        M3uItem(
          id: 'm-0',
          playlistId: 'm',
          url: direct,
          contentType: ContentType.vod,
          name: 'Peli',
        ),
      ]);
      await tv.db.insertFavorite(Favorite(
        id: 'fav-m',
        playlistId: 'm',
        contentType: ContentType.vod,
        streamId: direct,
        m3uItemId: 'm-0',
        name: 'Favorita M3U',
        imagePath: 'http://panel.example.org/img/usuario-m3u/clave-m3u/1.jpg',
        createdAt: clock,
        updatedAt: clock,
      ));
      await watch('m', 'm-0', 25);
      await UserPreferences.setXmltvUrl(
          'http://panel.example.org/xmltv.php?username=u&password=clave-guia');
      const storage = FlutterSecureStorage();
      const secrets = {
        'trakt.tokens': 'sesion-trakt',
        'tmdb.credential': 'clave-tmdb',
        'parental.pin': 'huella-del-pin',
      };
      for (final e in secrets.entries) {
        await storage.write(key: e.key, value: e.value);
      }
      if (passphrase != null) await tv.auth.store.writePassphrase(passphrase);
      final refresh = (await tv.auth.tokens(DriveGrant.backup))!.refreshToken;
      await tv.run();

      final text = utf8.decode(drive.files.values
          .firstWhere((f) => f.properties['rensi_kind'] == 'sync')
          .bytes);
      for (final s in [
        ...secrets.values,
        'clave-xtream',
        'clave-m3u',
        'usuario-m3u',
        'clave-guia',
        'panel.example.org',
        refresh,
      ]) {
        expect(text, isNot(contains(s)));
      }
      expect(text, contains('Favorita M3U'));

      // Y aun así se emparejan en el otro aparato.
      later();
      await phone.use();
      await PlaylistService.savePlaylist(Playlist(
        id: 'n',
        name: 'M3U',
        type: PlaylistType.m3u,
        url: 'http://panel.example.org/get.php'
            '?username=usuario-m3u&password=clave-m3u',
        createdAt: DateTime(2026),
      ));
      await phone.db.insertM3uItems([
        M3uItem(
          id: 'n-0',
          playlistId: 'n',
          url: direct,
          contentType: ContentType.vod,
          name: 'Peli',
        ),
      ]);
      await phone.run();
      final f = (await phone.db.getAllFavorites()).single;
      expect((f.streamId, f.m3uItemId), (direct, 'n-0'));
      expect(await minutes('n', 'n-0'), 25);
    });
  }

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
    await tv.use();
    await m3u(tv, 'a', 1);
    await watch('a', 'a-0', 25);
    await tv.run();
    await phone.use();
    await m3u(phone, 'b', 1);
    await phone.run();
    expect(await minutes('b', 'b-0'), 25);
    // Quitarla del historial también se empareja.
    later();
    await SyncJournal.historyRemoved('b', 'b-0');
    await WatchHistoryService().deleteWatchHistory('b', 'b-0');
    await phone.run();
    await tv.run();
    expect(await minutes('a', 'a-0'), isNull);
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

  // Las cuatro sondas de la revisión: cada una perdía datos.
  group('nunca se pierde lo que nadie borró', () {
    Future<void> favoritesOnBoth(int n) async {
      await tv.use();
      await source('a');
      for (var i = 0; i < n; i++) {
        await favorite(tv.db, 'a', '$i');
      }
      await tv.run();
      await phone.use();
      await source('b');
      await phone.run();
      expect(await favorites(), hasLength(n));
      later();
      await tv.run();
    }

    test('restaurar en la TV una copia con 30 de 40 favoritos no quita nada '
        'del móvil', () async {
      await favoritesOnBoth(40);
      for (var i = 30; i < 40; i++) {
        await tv.db.deleteFavorite('a-$i'); // sin pasar por la app
      }
      // Ni avisando de la restauración ni sin aviso alguno.
      await tv.run();
      later();
      await RestoreHooks.markRestored();
      await tv.run();
      expect(await favorites(), hasLength(30));
      await phone.run();
      expect(await favorites(), hasLength(40));
    });

    test('borrar 10 por error, sincronizar y restaurar los recupera en todos',
        () async {
      await favoritesOnBoth(40);
      final backup = await favorites();
      for (var i = 0; i < 10; i++) {
        await removeFavorite('$i');
      }
      await tv.run();
      later();
      await phone.run();
      expect(await favorites(), hasLength(30), reason: 'borrar sí viaja');
      later();
      await tv.use();
      for (final f in backup) {
        await tv.db.restoreFavorite(f);
      }
      await tv.run();
      expect(await favorites(), hasLength(40));
      later();
      await phone.run();
      expect(await favorites(), hasLength(40));
      await tv.run();
      expect(await favorites(), hasLength(40));
    });

    test('restaurar gana a un borrado de otro aparato que aún no había llegado',
        () async {
      await favoritesOnBoth(5);
      later();
      await phone.use();
      await removeFavorite('1');
      await phone.run();
      later();
      await tv.use();
      await RestoreHooks.markRestored();
      await tv.run();
      expect(await favorites(), hasLength(5));
      later();
      await phone.run();
      expect(await favorites(), hasLength(5));
    });

    test('con 3.000 títulos en el historial, ver 5 más no borra los antiguos',
        () async {
      Future<void> many(String playlist, int from, int n) async {
        await _Device._on!.db.batch((b) => b.insertAll(
              _Device._on!.db.watchHistories,
              [
                for (var i = from; i < from + n; i++)
                  WatchHistory(
                    playlistId: playlist,
                    contentType: ContentType.vod,
                    streamId: '$i',
                    watchDuration: const Duration(minutes: 40),
                    totalDuration: const Duration(minutes: 100),
                    lastWatched:
                        clock.subtract(Duration(minutes: 100000 - i)),
                    title: 'Película $i',
                  ).toDriftCompanion(),
              ],
            ));
      }

      await tv.use();
      await source('a');
      await many('a', 0, 3000);
      await tv.run();
      await phone.use();
      await source('b');
      await phone.run();
      expect(await historySize(), 3000);
      later();
      await tv.use();
      await many('a', 3000, 5);
      await tv.run();
      later();
      await phone.run();
      expect(await historySize(), 3005);
      later();
      await tv.run();
      expect(await historySize(), 3005);
    });

    test('recargar una lista M3U no borra su historial en ningún sitio',
        () async {
      await tv.use();
      await m3u(tv, 'a', 5);
      for (var i = 0; i < 5; i++) {
        await watch('a', 'a-$i', 10 + i);
      }
      await tv.run();
      await phone.use();
      await m3u(phone, 'b', 5);
      await phone.run();
      expect(await historySize(), 5);
      later();
      await tv.use();
      await catalogue(tv, 'a', 0); // a medio recargar
      await tv.run();
      await phone.run();
      expect(await historySize(), 5);
      later();
      await tv.use();
      await catalogue(tv, 'a', 5, prefix: 'nuevo-');
      await tv.run();
      expect(await minutes('a', 'nuevo-a-3'), 13,
          reason: 'y la TV lo recupera con los identificadores nuevos');
      await phone.run();
      expect(await historySize(), 5);
    });

    test('un borrado con sesión apagada o sin anotar se queda en casa',
        () async {
      await favoritesOnBoth(3);
      await UserPreferences.setDriveSyncEnabled(false);
      await removeFavorite('0');
      await UserPreferences.setDriveSyncEnabled(true);
      await tv.run();
      expect(await favorites(), hasLength(2));
      await phone.run();
      expect(await favorites(), hasLength(3));
      later();
      await tv.run();
      expect(await favorites(), hasLength(2), reason: 'aquí tampoco vuelve');
    });
  });

  group('punto fijo: sin cambios no se sube nada', () {
    Map<String, dynamic> sheet(int id, String title, double vote) => {
          'id': id,
          'mediaType': 'movie',
          'title': title,
          'voteAverage': vote,
        };
    Future<void> wish(int id, String title, double vote) =>
        TmdbWishlistService.toggle(
            TmdbSearchResult.fromJson(sheet(id, title, vote)));
    Future<List<int>> wished() async =>
        [for (final r in await TmdbWishlistService.getItems()) r.id]..sort();
    int uploads() =>
        drive.log.where((l) => l.contains('/upload/drive')).length;

    /// Todo lo que el usuario ve en el aparato encendido.
    Future<String> state() async {
      final p = await SharedPreferences.getInstance();
      final db = _Device._on!.db;
      final rows = [
        for (final f in await db.getAllFavorites())
          'f ${f.streamId} ${f.name} ${f.imagePath} ${f.updatedAt}',
        for (final h in await WatchHistoryService().getAllWatchHistory())
          'h ${h.streamId} ${h.title} ${((h.watchDuration?.inSeconds ?? 0) + 30) ~/ 60} ${h.lastWatched}',
        for (final l in await PlaylistService.getPlaylists())
          'l ${l.name} ${l.url}',
        for (final k in p.getKeys().toList()..sort())
          if (SettingsSync.crosses(k)) 'a $k ${p.get(k)}',
        'w ${await wished()}',
      ]..sort();
      return rows.join('\n');
    }

    /// Deja que se pongan de acuerdo y comprueba que después callan.
    Future<void> expectQuiet(List<_Device> devices) async {
      for (var i = 0; i < 3; i++) {
        for (final d in devices) {
          await d.run();
          later();
        }
      }
      final before = {for (final d in devices) d: ''};
      for (final d in devices) {
        await d.use();
        before[d] = await state();
      }
      drive.log.clear();
      for (var i = 0; i < 8; i++) {
        for (final d in devices) {
          await d.run();
          expect(await state(), before[d], reason: '${d.id}, ronda $i');
          later(const Duration(minutes: 15));
        }
      }
      expect(uploads(), 0);
    }

    Future<void> named(String id, String name, String url) =>
        PlaylistService.savePlaylist(Playlist(
          id: id,
          name: name,
          type: PlaylistType.xtream,
          url: url,
          username: 'u',
          password: 'x',
          createdAt: DateTime(2026),
        ));

    test('con fichas, direcciones, nombres, ajustes y relojes distintos',
        () async {
      phone.skew = const Duration(hours: -3, seconds: 7);
      await tv.use();
      await named('a', 'Casa', 'http://panel.example.org/');
      await wish(5, 'Faro', 7.1);
      await wish(6, 'Solo en la TV', 5);
      await favorite(tv.db, 'a', '1');
      await watch('a', '7', 40);
      await UserPreferences.setSubtitleTrack('es');
      await UserPreferences.setXmltvUrl('http://example.org/a.xml');
      later();
      await phone.use();
      await named('b', 'Mi panel', 'http://PANEL.example.org');
      await wish(5, 'Lighthouse', 7.3);
      await phone.db.insertFavorite(Favorite(
        id: 'x',
        playlistId: 'b',
        contentType: ContentType.vod,
        streamId: '1',
        name: 'El mismo, con otro nombre',
        imagePath: 'http://example.org/otra.jpg',
        createdAt: clock,
        updatedAt: clock,
      ));
      await watch('b', '7', 55);
      await UserPreferences.setSubtitleTrack('en');
      await expectQuiet([tv, phone]);
      expect(await wished(), [5, 6]);
      await tv.use();
      expect(await wished(), [5, 6]);
      expect(await minutes('a', '7'), 55);
    });

    test('quitado de Mi lista con otra ficha: no reaparece en ningún orden',
        () async {
      for (final phoneFirst in [true, false]) {
        final order = phoneFirst ? [phone, tv] : [tv, phone];
        await tv.use();
        if (!(await wished()).contains(9)) await wish(9, 'Faro', 7.1);
        await phone.use();
        if (!(await wished()).contains(9)) await wish(9, 'Lighthouse', 7.3);
        for (final d in [tv, phone, tv, phone]) {
          await d.run();
          later();
        }
        await tv.use();
        final mine = (await TmdbWishlistService.getItems())
            .firstWhere((r) => r.id == 9);
        await SyncJournal.wishlistRemoved(mine);
        await TmdbWishlistService.remove(mine);
        await tv.run();
        later();
        await expectQuiet(order);
        for (final d in order) {
          await d.use();
          expect(await wished(), isNot(contains(9)), reason: d.id);
        }
        later();
      }
    });

    test('tres aparatos y cambios al azar: acaban igual y callan', () async {
      for (var seed = 0; seed < 6; seed++) {
        final random = Random(seed);
        final third = _Device('tableta$seed', drive, root)
          ..skew = const Duration(hours: 5);
        addTearDown(third.db.close);
        final all = [tv, phone, third];
        for (final d in all) {
          await d.use();
          if ((await PlaylistService.getPlaylists()).isEmpty) {
            await source('l-${d.id}');
          }
          // Ya se conocen: lo que cambie un ajuste a partir de aquí es un
          // cambio de verdad (lo que traían de antes no se mezcla).
          await d.run();
        }
        for (var i = 0; i < 25; i++) {
          final d = all[random.nextInt(3)];
          await d.use();
          final list = (await PlaylistService.getPlaylists()).first.id;
          final id = random.nextInt(4);
          switch (random.nextInt(6)) {
            case 0:
              final has = (await favorites()).any((f) => f.streamId == '$id');
              has
                  ? await removeFavorite('$id')
                  : await favorite(d.db, list, '$id');
            case 1:
              final mine = (await TmdbWishlistService.getItems())
                  .where((r) => r.id == id)
                  .firstOrNull;
              if (mine == null) {
                await wish(id, 'De ${d.id}', random.nextDouble());
              } else {
                await SyncJournal.wishlistRemoved(mine);
                await TmdbWishlistService.remove(mine);
              }
            case 2:
              await watch(list, '$id', random.nextInt(90));
            case 3:
              await UserPreferences.setSubtitleTrack('${random.nextInt(5)}');
            default:
              await d.run();
          }
          later(Duration(seconds: 5 + random.nextInt(600)));
        }
        await expectQuiet(all);
        final seen = <String>{};
        for (final d in all) {
          await d.use();
          final p = await SharedPreferences.getInstance();
          seen.add([
            for (final f in await favorites()) 'f${f.streamId}',
            for (final h in await WatchHistoryService().getAllWatchHistory())
              'h${h.streamId}${((h.watchDuration?.inSeconds ?? 0) + 30) ~/ 60}',
            '${await wished()}',
            '${p.get('subtitle_track')}',
          ].sorted((a, b) => a.compareTo(b)).join());
        }
        expect(seen, hasLength(1), reason: 'semilla $seed');
        drive.files.removeWhere((_, f) => f.name.contains('tableta'));
      }
    });
  });

  test('quitar varios del historial a la vez se lleva solo esos', () async {
    await tv.use();
    await source('a');
    for (final id in ['1', '2', '3']) {
      await watch('a', id, 10);
    }
    await phone.use();
    await source('b');
    for (final d in [tv, phone, tv]) {
      await d.run();
      later();
    }
    await SyncJournal.historyRemovedAll('a', ['1', '2']);
    for (final id in ['1', '2']) {
      await WatchHistoryService().deleteWatchHistory('a', id);
    }
    await tv.run();
    later();
    await phone.run();
    expect(
      [for (final h in await WatchHistoryService().getAllWatchHistory()) h.streamId],
      ['3'],
    );
  });

  test('vaciar el historial lo vacía en todos', () async {
    await tv.use();
    await source('a');
    await watch('a', '1', 10);
    await watch('a', '2', 20);
    await tv.run();
    await phone.use();
    await source('b');
    await phone.run();
    later();
    await phone.use();
    await SyncJournal.historyCleared();
    await WatchHistoryService().clearAllHistory();
    await phone.run();
    later();
    await tv.run();
    expect(await historySize(), 0);
    final text = String.fromCharCodes(drive.files.values
        .firstWhere((f) => f.name.contains('movil'))
        .bytes);
    expect(text, isNot(contains('Película')));
  });

  test('lo que borra la propia sincronización no se anota otra vez', () async {
    await tv.use();
    await source('a');
    await favorite(tv.db, 'a', '1');
    final f = (await favorites()).single;
    await SyncJournal.silenced(() => SyncJournal.favoriteRemoved(f));
    expect(await SyncJournal.read(), isEmpty);
    await SyncJournal.favoriteRemoved(f);
    expect(await SyncJournal.read(), hasLength(1));
  });
}
