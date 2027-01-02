import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/favorite.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/services/tmdb_wishlist_service.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/prefs/drive_prefs.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart' show castSourceKey;
import 'package:rensi_iptv/services/sync/history_origin.dart';
import 'package:rensi_iptv/services/sync/sync_collections.dart';
import 'package:rensi_iptv/services/drive/drive_auth.dart';
import 'package:rensi_iptv/services/drive/drive_device.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';
import 'package:rensi_iptv/services/drive/drive_sync.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/live/live_rules.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/sync/sync_journal.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/test_database.dart';
import 'drive_test_support.dart';

/// Esperas de prueba: las mismas reglas que en la app, en milisegundos.
const _fast = DriveSyncTiming(
  start: Duration(hours: 1),
  interval: Duration(hours: 1),
  quiet: Duration(milliseconds: 40),
  quietPlaying: Duration(milliseconds: 700),
  quietPaused: Duration(milliseconds: 40),
  poll: Duration(hours: 1),
  quietLeaving: Duration(milliseconds: 10),
  leavingEvery: Duration(seconds: 5),
  retry: Duration(milliseconds: 40),
  retryMax: Duration(milliseconds: 160),
);

/// Cuenta cuántas veces se relee el historial.
class _CountingHistory extends HistorySync {
  int reads = 0;

  @override
  Future<SyncContents> read(SyncSources sources) {
    reads++;
    return super.read(sources);
  }
}

/// Revienta la primera vez que se lee: una pasada que muere a medias.
class _BreaksOnce extends WishlistSync {
  bool broke = false;

  @override
  Future<SyncContents> read(SyncSources sources) {
    if (!broke) {
      broke = true;
      throw StateError('a medias');
    }
    return super.read(sources);
  }
}

/// Un aparato entero: base de datos, preferencias y almacén seguro propios. La
/// app los usa como globales, así que solo hay uno «encendido» cada vez.
class _Device {
  _Device(this.id, this.drive, Directory root, {String? name})
      : name = name ?? id,
        dir = Directory('${root.path}/$id')..createSync(),
        db = createTestDatabase();

  final String id;
  String name;
  final FakeGoogleDrive drive;
  final Directory dir;
  final AppDatabase db;
  Map<String, Object> prefs = {'drive_sync_enabled': true};
  Map<String, String> secrets = {};
  late DriveAuth auth;
  late DriveSync sync;
  DriveSyncTiming timing = const DriveSyncTiming();
  bool busy = false;
  Duration retryDelay = Duration.zero;
  List<SyncCollection>? collections;

  static _Device? on;

  Future<void> use() async {
    final last = on;
    last?.sync.dispose();
    if (last != null) {
      final p = await SharedPreferences.getInstance();
      last.prefs = {for (final k in p.getKeys()) k: p.get(k)!};
      last.secrets = await const FlutterSecureStorage().readAll();
    }
    on = this;
    HistoryOrigin.debugReset();
    SharedPreferences.setMockInitialValues(prefs);
    FlutterSecureStorage.setMockInitialValues(secrets);
    PlaylistService.invalidateCache();
    await GetIt.instance.reset();
    GetIt.instance.registerSingleton<AppDatabase>(db);
    auth = DriveAuth(
      config: fakeConfig,
      client: fakeHttp(drive),
      now: () => drive.now(),
    );
    sync = DriveSync(
      auth: auth,
      store: DriveSyncStore(directory: dir),
      device: () async => DriveDevice(id: id, name: name),
      collections: collections,
      retryDelay: retryDelay,
      timing: timing,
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
  late _Device sala, cuarto;

  setUp(() async {
    _Device.on = null;
    SyncJournal.now = () => _Device.on!.auth.now();
    addTearDown(() => SyncJournal.now = DateTime.now);
    clock = DateTime(2026, 5, 1, 12);
    drive = FakeGoogleDrive()
      ..now = (() => clock)
      ..accessLifetime = const Duration(days: 365);
    root = Directory.systemTemp.createTempSync('drive_sync_devices');
    sala = _Device('tv-sala', drive, root, name: 'Tele del salón');
    cuarto = _Device('tv-cuarto', drive, root, name: 'Tele del cuarto');
    addTearDown(() async {
      // Que ninguna pasada suelta siga escribiendo al borrar la carpeta.
      final last = _Device.on?.sync;
      last?.stop();
      for (var i = 0; i < 300 && (last?.isRunning ?? false); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      last?.dispose();
      await sala.db.close();
      await cuarto.db.close();
      root.deleteSync(recursive: true);
    });
  });

  void later([Duration d = const Duration(minutes: 5)]) => clock = clock.add(d);

  /// La misma fuente configurada a mano en cada aparato: otro identificador.
  Future<void> source(String id) => PlaylistService.savePlaylist(Playlist(
        id: id,
        name: 'Casa',
        type: PlaylistType.xtream,
        url: 'http://panel.example.org',
        username: 'u',
        password: 'x',
        createdAt: DateTime(2026),
      ));

  Future<void> watch(
    String playlist,
    String id,
    int minutes, {
    ContentType type = ContentType.vod,
    String? series,
  }) =>
      WatchHistoryService().saveWatchHistory(WatchHistory(
        playlistId: playlist,
        contentType: type,
        streamId: id,
        seriesId: series,
        watchDuration: Duration(minutes: minutes),
        totalDuration: const Duration(minutes: 100),
        lastWatched: _Device.on!.auth.now(),
        title: 'Título $id',
      ));

  /// Al minuto más cercano: lo que llega de otro aparato se guarda diez
  /// segundos antes, para retomar sin perder la última frase.
  Future<int?> minutes(String playlist, String id) async {
    final d = (await WatchHistoryService().getWatchHistory(playlist, id))
        ?.watchDuration;
    return d == null ? null : (d.inSeconds + 30) ~/ 60;
  }

  Iterable<FakeFile> syncFiles() =>
      drive.files.values.where((f) => f.properties['rensi_kind'] == 'sync');

  FakeFile fileOf(String device) =>
      syncFiles().firstWhere((f) => f.properties['rensi_device'] == device);

  int count(String what) => drive.log.where((l) => l.contains(what)).length;

  /// Espera de verdad: los temporizadores de la sincronización son reales.
  Future<void> until(bool Function() done, {String? why}) async {
    for (var i = 0; i < 400 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(done(), isTrue, reason: why);
  }

  Future<void> wait(int ms) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  /// Un archivo como el que subiría otro aparato.
  void foreign(
    String device, {
    required Object content,
    Map<String, String> marks = const {},
  }) =>
      drive.add(FakeFile(
        id: 'archivo-$device',
        name: 'rensi-sync-$device.json',
        bytes: utf8.encode(content is String ? content : jsonEncode(content)),
        properties: {'rensi_kind': 'sync', 'rensi_device': device, ...marks},
        appCreated: true,
      ));

  group('continuar en otro aparato', () {
    test('una película y un episodio a medias en una tele salen en «Seguir '
        'viendo» de la otra, en su punto', () async {
      await sala.use();
      await source('a');
      await watch('a', '7', 40);
      await watch('a', 'e3', 12, type: ContentType.series, series: '55');
      await sala.run();

      await cuarto.use();
      await source('b');
      await cuarto.run();
      final resume = await WatchHistoryService().getContinueWatching('b');
      expect(
        {for (final h in resume) h.streamId: h.watchDuration},
        {
          '7': const Duration(minutes: 39, seconds: 50),
          'e3': const Duration(minutes: 11, seconds: 50),
        },
        reason: 'se retoma diez segundos antes',
      );
      // Y se sabe de dónde viene cada uno.
      for (final h in resume) {
        expect(HistoryOrigin.of(h)?.device, 'Tele del salón');
        expect(HistoryOrigin.of(h)?.at, clock);
      }
      expect(resume.firstWhere((h) => h.streamId == 'e3').seriesId, '55');

      // Se sigue en el cuarto y se vuelve al salón: manda lo último.
      later();
      await watch('b', '7', 75);
      await cuarto.run();
      await sala.run();
      expect(await minutes('a', '7'), 75);
    });

    test('ir y volver entre teles no va restando: el punto no retrocede',
        () async {
      await sala.use();
      await source('a');
      await watch('a', '7', 40);
      await sala.run();
      await cuarto.use();
      await source('b');
      for (var i = 0; i < 3; i++) {
        later();
        await cuarto.run();
        await sala.run();
      }
      expect((await WatchHistoryService().getWatchHistory('a', '7'))!
          .watchDuration, const Duration(minutes: 40));
      await cuarto.use();
      expect((await WatchHistoryService().getWatchHistory('b', '7'))!
          .watchDuration, const Duration(minutes: 39, seconds: 50));
      expect(utf8.decode(fileOf('tv-cuarto').bytes), contains('"p":2400000'),
          reason: 'lo que se publica es el punto real');
    });

    test('lo visto aquí después ya no dice «Desde…»; al desvincular se olvida',
        () async {
      await sala.use();
      await source('a');
      await watch('a', '7', 40);
      await sala.run();
      await cuarto.use();
      await source('b');
      await cuarto.run();
      var row = (await WatchHistoryService().getWatchHistory('b', '7'))!;
      expect(HistoryOrigin.of(row), isNotNull);
      later();
      await watch('b', '7', 50);
      row = (await WatchHistoryService().getWatchHistory('b', '7'))!;
      expect(HistoryOrigin.of(row), isNull);
      // Al volver a abrir la app se recuerda lo recibido.
      await cuarto.run();
      await sala.run();
      row = (await WatchHistoryService().getWatchHistory('a', '7'))!;
      expect(HistoryOrigin.of(row)?.device, 'Tele del cuarto');
      HistoryOrigin.debugReset();
      expect(HistoryOrigin.of(row), isNull);
      await HistoryOrigin.load();
      expect(HistoryOrigin.of(row)?.device, 'Tele del cuarto');
      await sala.sync.forgetLocal();
      expect(HistoryOrigin.of(row), isNull);
    });

    test('lo terminado llega terminado, sin restarle nada', () async {
      await sala.use();
      await source('a');
      await watch('a', '7', 100);
      await sala.run();
      await cuarto.use();
      await source('b');
      await cuarto.run();
      final h = (await WatchHistoryService().getWatchHistory('b', '7'))!;
      expect(h.watchDuration, const Duration(minutes: 100));
      expect(h.isFinished, isTrue);
    });

    test('terminarla en una la quita de «Seguir viendo» a medias en la otra',
        () async {
      await sala.use();
      await source('a');
      await watch('a', '7', 40);
      await sala.run();
      await cuarto.use();
      await source('b');
      await cuarto.run();
      later();
      await watch('b', '7', 100);
      await cuarto.run();
      await sala.run();
      final h = await WatchHistoryService().getWatchHistory('a', '7');
      expect(h!.isFinished, isTrue);
    });

    test('las dos teles cambian títulos distintos sin verse: se suman',
        () async {
      await sala.use();
      await source('a');
      await watch('a', '1', 10);
      await sala.run();
      await cuarto.use();
      await source('b');
      await cuarto.run();
      later();
      await watch('b', '2', 20);
      await sala.use();
      await watch('a', '3', 30);
      // Cada una sube sin haber leído lo nuevo de la otra.
      await sala.run();
      await cuarto.run();
      await sala.run();
      expect(syncFiles(), hasLength(2), reason: 'un archivo por aparato');
      for (final (device, list) in [(sala, 'a'), (cuarto, 'b')]) {
        await device.use();
        expect(
          [await minutes(list, '1'), await minutes(list, '2'), await minutes(list, '3')],
          [10, 20, 30],
          reason: device.id,
        );
      }
    });
  });

  group('privacidad: lo bloqueado no sale ni entra', () {
    Future<void> movie(_Device d, String list, String id, String name,
            {String category = '1'}) =>
        d.db.customStatement(
          'INSERT INTO vod_streams (stream_id, name, stream_icon, '
          'category_id, rating, rating5based, container_extension, '
          "playlist_id) VALUES (?, ?, '', ?, '0', 0, 'mp4', ?)",
          [id, name, category, list],
        );

    String uploaded(String device) => utf8.decode(fileOf(device).bytes);

    test('un título de una categoría bloqueada u oculta en la sala no llega '
        'a Drive ni a la otra tele', () async {
      await sala.use();
      await source('a');
      await movie(sala, 'a', '1', 'Normal');
      await movie(sala, 'a', '2', 'Con PIN', category: '7');
      await movie(sala, 'a', '3', 'Escondida', category: '8');
      await UserPreferences.setLockedCategories(['7']);
      await UserPreferences.setHiddenCategories(['8']);
      for (final id in ['1', '2', '3']) {
        await watch('a', id, 40);
      }
      await sala.run();
      expect(uploaded('tv-sala'), contains('|1"'));
      expect(uploaded('tv-sala'), isNot(contains('|2"')));
      expect(uploaded('tv-sala'), isNot(contains('|3"')));
      await cuarto.use();
      await source('b');
      await cuarto.run();
      expect(await minutes('b', '1'), 40);
      expect(await minutes('b', '2'), isNull);
      expect(await minutes('b', '3'), isNull);
      // Y en la sala sigue todo donde estaba.
      await sala.run();
      expect(await minutes('a', '2'), 40);
    });

    test('un título de adultos por su nombre tampoco sale', () async {
      await sala.use();
      await source('a');
      await WatchHistoryService().saveWatchHistory(WatchHistory(
        playlistId: 'a',
        contentType: ContentType.vod,
        streamId: '9',
        watchDuration: const Duration(minutes: 5),
        totalDuration: const Duration(minutes: 100),
        lastWatched: clock,
        title: 'XXX Adults only',
      ));
      await watch('a', '1', 10);
      await sala.run();
      expect(uploaded('tv-sala'), isNot(contains('|9"')));
      expect(uploaded('tv-sala'), isNot(contains('Adults')));
    });

    test('lo que llega de otra tele y AQUÍ está bloqueado no se guarda, y no '
        'se reintenta en cada pasada', () async {
      await sala.use();
      await source('a');
      await watch('a', '2', 40);
      await watch('a', '1', 10);
      await sala.run();
      await cuarto.use();
      await source('b');
      await movie(cuarto, 'b', '2', 'Con PIN aquí', category: '7');
      await movie(cuarto, 'b', '1', 'Abierta');
      await UserPreferences.setLockedCategories(['7']);
      await cuarto.run();
      expect(await minutes('b', '1'), 10);
      expect(await minutes('b', '2'), isNull);
      later();
      await cuarto.run();
      drive.log.clear();
      later();
      await cuarto.run();
      expect(count('/upload/'), 0);
      expect(await minutes('b', '2'), isNull);
      // No lo borra en la sala.
      await sala.run();
      expect(await minutes('a', '2'), 40);
    });

    test('bloquear una categoría después deja de publicarla desde aquí, sin '
        'borrarla en ningún sitio', () async {
      await sala.use();
      await source('a');
      await movie(sala, 'a', '2', 'Luego con PIN', category: '7');
      await watch('a', '2', 40);
      await sala.run();
      expect(uploaded('tv-sala'), contains('|2"'));
      await cuarto.use();
      await source('b');
      await cuarto.run();
      await sala.use();
      await UserPreferences.setLockedCategories(['7']);
      later();
      await sala.run();
      expect(uploaded('tv-sala'), isNot(contains('"p":2400000')));
      expect(await minutes('a', '2'), 40);
      await cuarto.run();
      expect(await minutes('b', '2'), 40, reason: 'faltar no es borrar');
    });

    Future<void> favorite(_Device d, String list, String id, String name,
            {ContentType type = ContentType.vod}) =>
        d.db.insertFavorite(Favorite(
          id: '$list-${type.index}-$id',
          playlistId: list,
          contentType: type,
          streamId: id,
          name: name,
          createdAt: clock,
          updatedAt: clock,
        ));

    Future<void> channel(_Device d, String list, String id, String name,
            {String category = '1'}) =>
        d.db.customStatement(
          'INSERT INTO live_streams (stream_id, name, stream_icon, '
          "category_id, epg_channel_id, playlist_id) VALUES (?, ?, '', ?, '', ?)",
          [id, name, category, list],
        );

    test('favoritos: el de una categoría bloqueada, el canal de una oculta y '
        'el de adultos no salen a Drive ni se crean en la otra tele',
        () async {
      await sala.use();
      await source('a');
      await movie(sala, 'a', '1', 'Normal');
      await movie(sala, 'a', '2', 'Peli con PIN', category: '7');
      await channel(sala, 'a', '30', 'Canal escondido', category: '8');
      await UserPreferences.setLockedCategories(['7']);
      await UserPreferences.setHiddenCategories(['8']);
      await favorite(sala, 'a', '1', 'Normal');
      await favorite(sala, 'a', '2', 'Peli con PIN');
      await favorite(sala, 'a', '30', 'Canal escondido',
          type: ContentType.liveStream);
      await favorite(sala, 'a', '4', 'XXX Adults only');
      await sala.run();
      final up = uploaded('tv-sala');
      expect(up, contains('Normal'));
      for (final name in ['Peli con PIN', 'Canal escondido', 'Adults']) {
        expect(up, isNot(contains(name)), reason: name);
      }
      await cuarto.use();
      await source('b');
      await cuarto.run();
      expect([for (final f in await cuarto.db.getAllFavorites()) f.name],
          ['Normal']);
      // En la sala siguen todos.
      await sala.use();
      expect(await sala.db.getAllFavorites(), hasLength(4));
    });

    test('favoritos: lo que llega y AQUÍ está bloqueado no se crea', () async {
      await sala.use();
      await source('a');
      await favorite(sala, 'a', '2', 'Peli');
      await favorite(sala, 'a', '1', 'Otra');
      await sala.run();
      await cuarto.use();
      await source('b');
      await movie(cuarto, 'b', '2', 'Peli', category: '7');
      await movie(cuarto, 'b', '1', 'Otra');
      await UserPreferences.setLockedCategories(['7']);
      await cuarto.run();
      expect([for (final f in await cuarto.db.getAllFavorites()) f.name],
          ['Otra']);
      // Y no se reintenta en cada pasada.
      later();
      await cuarto.run();
      drive.log.clear();
      later();
      await cuarto.run();
      expect(count('/upload/'), 0);
      expect(count('alt=media'), 0);
    });

    test('Mi lista: un título que aquí solo está en una categoría bloqueada '
        'no sale, ni se crea donde lo esté', () async {
      TmdbSearchResult wish(int id, String title) => TmdbSearchResult(
          id: id, mediaType: TmdbMediaType.movie, title: title, voteAverage: 0);
      Future<void> withTmdb(_Device d, String list, String id, int tmdb,
              String category) =>
          d.db.customStatement(
            'INSERT INTO vod_streams (stream_id, name, stream_icon, '
            'category_id, rating, rating5based, container_extension, '
            "playlist_id, tmdb_id) VALUES (?, 'x', '', ?, '0', 0, 'mp4', ?, ?)",
            [id, category, list, tmdb],
          );
      await sala.use();
      await source('a');
      await withTmdb(sala, 'a', '2', 603, '7');
      await UserPreferences.setLockedCategories(['7']);
      await TmdbWishlistService.toggle(wish(603, 'Secreta'));
      await TmdbWishlistService.toggle(wish(11, 'Abierta'));
      await sala.run();
      expect(uploaded('tv-sala'), contains('Abierta'));
      expect(uploaded('tv-sala'), isNot(contains('Secreta')));

      // Y al revés: la manda un aparato que no la bloquea.
      foreign('otro', content: {
        'v': 4,
        'records': {
          'wishlist': {
            'movie|603': {
              'a': clock.millisecondsSinceEpoch,
              'd': wish(603, 'Secreta').toJson(),
            },
            'movie|12': {
              'a': clock.millisecondsSinceEpoch,
              'd': wish(12, 'Nueva').toJson(),
            },
          },
        },
      });
      await TmdbWishlistService.remove(wish(603, 'Secreta'));
      later();
      await sala.run();
      expect({for (final r in await TmdbWishlistService.getItems()) r.title},
          {'Abierta', 'Nueva'});
    });

    test('con algo bloqueado, lo que no está en el catálogo no sale hasta '
        'poder clasificarlo; y no se borra en nadie', () async {
      await sala.use();
      await source('a');
      await UserPreferences.setLockedCategories(['7']);
      await watch('a', '2', 40);
      await favorite(sala, 'a', '2', 'Sin clasificar');
      await sala.run();
      expect(uploaded('tv-sala'), isNot(contains('|2"')));
      expect(uploaded('tv-sala'), isNot(contains('Sin clasificar')));
      // Llega el catálogo: era de una categoría abierta.
      await movie(sala, 'a', '2', 'Sin clasificar');
      later(const Duration(minutes: 31));
      await sala.run();
      expect(uploaded('tv-sala'), contains('|2"'));
      expect(uploaded('tv-sala'), contains('Sin clasificar'));
      // Se recarga el catálogo (vacío un momento): mientras no se pueda
      // clasificar no se repite en el archivo, y aquí no se pierde.
      await sala.db.customStatement('DELETE FROM vod_streams');
      later(const Duration(minutes: 31));
      await sala.run();
      expect(uploaded('tv-sala'), isNot(contains('|2"')));
      expect(await minutes('a', '2'), 40);
      await movie(sala, 'a', '2', 'Sin clasificar');
      later(const Duration(minutes: 31));
      await sala.run();
      expect(uploaded('tv-sala'), contains('|2"'));
      await cuarto.use();
      await source('b');
      await cuarto.run();
      expect(await minutes('b', '2'), 40);
    });

    test('sin nada oculto ni bloqueado, lo que no está en el catálogo sale',
        () async {
      await sala.use();
      await source('a');
      await watch('a', '2', 40);
      await sala.run();
      expect(uploaded('tv-sala'), contains('|2"'));
    });

    Future<void> show(_Device d, String list, String id, String name,
            {String category = '1'}) =>
        d.db.customStatement(
          'INSERT INTO series_streams (series_id, name, playlist_id, '
          'category_id) VALUES (?, ?, ?, ?)',
          [id, name, list, category],
        );

    test('un episodio de una serie bloqueada AQUÍ no se guarda aunque esa '
        'serie nunca se haya abierto en este aparato', () async {
      // La sala, sin candados, ve un episodio.
      await sala.use();
      await source('a');
      await watch('a', 'e1', 12, type: ContentType.series, series: 'S');
      await watch('a', 'e9', 15, type: ContentType.series, series: 'T');
      await sala.run();
      // El cuarto tiene la serie S bloqueada y ninguna fila en `episodes`.
      await cuarto.use();
      await source('b');
      await show(cuarto, 'b', 'S', 'Serie con PIN', category: '7');
      await show(cuarto, 'b', 'T', 'Serie abierta');
      await UserPreferences.setLockedCategories(['7']);
      await cuarto.run();
      expect(await minutes('b', 'e1'), isNull);
      expect(await minutes('b', 'e9'), 15, reason: 'la abierta sí llega');
      expect(await WatchHistoryService().getContinueWatching('b'),
          hasLength(1));
      // Y no lo intenta en cada pasada.
      later();
      await cuarto.run();
      drive.log.clear();
      later();
      await cuarto.run();
      expect(count('alt=media'), 0);
      expect(count('/upload/'), 0);
    });

    test('con algo bloqueado AQUÍ, lo que llega y no se puede clasificar no '
        'se guarda; cuando el catálogo lo dice, entra', () async {
      await sala.use();
      await source('a');
      await watch('a', '5', 40);
      await watch('a', 'e2', 12, type: ContentType.series, series: 'Z');
      await sala.db.insertFavorite(Favorite(
        id: 'f5',
        playlistId: 'a',
        contentType: ContentType.vod,
        streamId: '5',
        name: 'Cinco',
        createdAt: clock,
        updatedAt: clock,
      ));
      await sala.run();
      await cuarto.use();
      await source('b');
      await UserPreferences.setHiddenCategories(['8']);
      await cuarto.run();
      expect(await minutes('b', '5'), isNull, reason: 'falla en cerrado');
      expect(await minutes('b', 'e2'), isNull);
      expect(await cuarto.db.getAllFavorites(), isEmpty);
      // Lo que no tiene ni sabe si debería tener, tampoco lo repite en su
      // archivo.
      later();
      await cuarto.run();
      expect(uploaded('tv-cuarto'), isNot(contains('|5"')));
      expect(uploaded('tv-cuarto'), isNot(contains('Cinco')));
      expect(uploaded('tv-cuarto'), isNot(contains('|e2"')));
      // En la sala no se ha borrado nada.
      await sala.run();
      expect(await minutes('a', '5'), 40);
      expect(await sala.db.getAllFavorites(), hasLength(1));
      // Llega el catálogo al cuarto: eran de categorías abiertas.
      await cuarto.use();
      await movie(cuarto, 'b', '5', 'Cinco');
      await show(cuarto, 'b', 'Z', 'Zeta');
      later(const Duration(minutes: 31));
      await cuarto.run();
      expect(await minutes('b', '5'), 40);
      expect(await minutes('b', 'e2'), 12);
      expect(await cuarto.db.getAllFavorites(), hasLength(1));
    });

    test('lo recibido que lleva un mes sin poder clasificarse se descarta: '
        'ya no entra aunque después aparezca en el catálogo', () async {
      await sala.use();
      await source('a');
      await watch('a', '5', 40);
      await watch('a', '6', 30);
      await sala.run();
      await cuarto.use();
      await source('b');
      await UserPreferences.setHiddenCategories(['8']);
      await cuarto.run();
      expect(await minutes('b', '5'), isNull);
      // A los 29 días sigue esperando: si se clasifica, entra.
      later(const Duration(days: 29));
      await movie(cuarto, 'b', '6', 'Seis');
      await cuarto.run();
      expect(await minutes('b', '6'), 30);
      expect(await minutes('b', '5'), isNull);
      // Pasado el mes se da por visto, y ni en esa pasada va a su archivo.
      later(const Duration(days: 2));
      await cuarto.run();
      expect(uploaded('tv-cuarto'), isNot(contains('|5"')));
      expect(uploaded('tv-cuarto'), isNot(contains('Título 5')));
      later();
      await cuarto.run();
      expect(uploaded('tv-cuarto'), isNot(contains('|5"')));
      await movie(cuarto, 'b', '5', 'Cinco');
      later(const Duration(minutes: 31));
      await cuarto.run();
      expect(await minutes('b', '5'), isNull, reason: 'caducó');
      // En la sala sigue, y el cuarto no lo ha borrado en nadie.
      await sala.run();
      expect(await minutes('a', '5'), 40);
      // Si la sala lo vuelve a ver, es un avance nuevo y sí llega.
      later();
      await watch('a', '5', 55);
      await sala.run();
      await cuarto.run();
      expect(await minutes('b', '5'), 55);
    });

    test('lo propio que deja de poder clasificarse sale del archivo sin que '
        'nadie lo tome por borrado, y al volver no pisa un avance posterior '
        'de otro aparato', () async {
      await sala.use();
      await source('a');
      await UserPreferences.setLockedCategories(['7']);
      await movie(sala, 'a', '2', 'Dos');
      await watch('a', '2', 40);
      await sala.run();
      await cuarto.use();
      await source('b');
      await cuarto.run();
      expect(await minutes('b', '2'), 40);
      // El cuarto avanza después.
      later();
      await watch('b', '2', 55);
      await cuarto.run();
      // La sala recarga su catálogo: ya no puede clasificarlo.
      later();
      await sala.use();
      await sala.db.customStatement('DELETE FROM vod_streams');
      later(const Duration(minutes: 31));
      await sala.run();
      expect(uploaded('tv-sala'), isNot(contains('|2"')));
      expect(uploaded('tv-sala'), isNot(contains('"x":')),
          reason: 'retirarlo del archivo no es una baja');
      expect(await minutes('a', '2'), 40, reason: 'aquí sigue');
      // En el cuarto no se borra ni retrocede, pasada tras pasada.
      for (var i = 0; i < 2; i++) {
        later();
        await cuarto.run();
        expect(await minutes('b', '2'), 55);
        await sala.run();
      }
      // Vuelve el catálogo: la sala recibe el avance posterior del cuarto y
      // no le impone el suyo antiguo con fecha nueva.
      await sala.use();
      await movie(sala, 'a', '2', 'Dos');
      later(const Duration(minutes: 31));
      await sala.run();
      expect(await minutes('a', '2'), 55);
      expect(uploaded('tv-sala'), contains('"p":3300000'));
      later();
      await cuarto.run();
      expect(await minutes('b', '2'), 55);
      expect(utf8.decode(fileOf('tv-cuarto').bytes), isNot(contains('"x":')));
    });

    test('recién arrancada y con el reproductor abierto, la primera pasada '
        '(solo subir) no republica lo que estaba retenido', () async {
      await sala.use();
      await source('a');
      await watch('a', '5', 40);
      await sala.run();
      await cuarto.use();
      await source('b');
      await UserPreferences.setHiddenCategories(['8']);
      await cuarto.run();
      expect(await minutes('b', '5'), isNull);
      expect(uploaded('tv-cuarto'), isNot(contains('|5"')));
      // La app se reinicia (se pierde lo que había en memoria), abre directa
      // un vídeo y se pausa: pasada forzada con el reproductor abierto.
      later();
      await cuarto.use();
      cuarto.busy = true;
      await watch('b', '9', 20);
      expect(await cuarto.sync.run(force: true), isTrue);
      expect(uploaded('tv-cuarto'), isNot(contains('|5"')));
      expect(uploaded('tv-cuarto'), isNot(contains('Título 5')));
      cuarto.busy = false;
      later();
      await cuarto.run();
      expect(uploaded('tv-cuarto'), isNot(contains('|5"')));
    });

    test('un canal oculto o con candado de uno en uno no sale como favorito '
        'ni se crea al recibirlo', () async {
      Favorite channelFav(String list, String id, String name) => Favorite(
            id: '$list-$id',
            playlistId: list,
            contentType: ContentType.liveStream,
            streamId: id,
            name: name,
            createdAt: clock,
            updatedAt: clock,
          );
      await sala.use();
      await source('a');
      for (final id in ['30', '31', '32']) {
        await channel(sala, 'a', id, 'Canal $id');
        await sala.db.insertFavorite(channelFav('a', id, 'Canal $id'));
      }
      await LiveRules.setLocked('a', ['30'], true);
      await LiveRules.setHidden('a', ['31'], true);
      await sala.run();
      expect(uploaded('tv-sala'), contains('Canal 32'));
      expect(uploaded('tv-sala'), isNot(contains('Canal 30')));
      expect(uploaded('tv-sala'), isNot(contains('Canal 31')));
      // Y al revés: el cuarto tiene el 32 con candado.
      await cuarto.use();
      await source('b');
      await channel(cuarto, 'b', '32', 'Canal 32');
      await LiveRules.setLocked('b', ['32'], true);
      await cuarto.run();
      expect(await cuarto.db.getAllFavorites(), isEmpty);
    });

    test('con la app cerrada con PIN no sube ni baja nada', () async {
      await sala.use();
      await source('a');
      await watch('a', '1', 10);
      AppLock.set(true);
      addTearDown(() => AppLock.set(false));
      drive.log.clear();
      expect(await sala.sync.run(force: true), isFalse);
      expect(drive.log, isEmpty);
      expect(sala.sync.error, isNull);
      AppLock.set(false);
      await sala.run();
      expect(syncFiles(), hasLength(1));
    });

    test('no exige contraseña de copia', () async {
      await sala.use();
      expect(await sala.auth.store.readPassphrase(), isNull);
      await source('a');
      await watch('a', '1', 10);
      await sala.run();
      expect(syncFiles(), hasLength(1));
    });
  });

  group('una sola huella de fuente, la del envío por la red local', () {
    final casa = Playlist(
      id: 'x',
      name: 'Casa',
      type: PlaylistType.xtream,
      url: 'http://panel.example.org',
      username: 'u',
      password: 'x',
      createdAt: DateTime(2026),
    );
    final now = castSourceKey(url: casa.url, username: casa.username);
    final before = SyncSources.legacySourceKey(casa);

    Map<String, dynamic> history(String device) =>
        ((jsonDecode(utf8.decode(fileOf(device).bytes)) as Map)['records']
            as Map)['history'] as Map<String, dynamic>;

    test('lo que se sube lleva la huella común', () async {
      expect(now, isNot(before));
      expect(SyncSources.sourceKey(casa), now);
      await sala.use();
      await source('a');
      await watch('a', '7', 40);
      await sala.run();
      expect(history('tv-sala').keys, ['$now|7']);
    });

    test('un aparato sin actualizar (huella antigua) sigue aportando lo suyo',
        () async {
      foreign('viejo', content: {
        'v': 4,
        'records': {
          'history': {
            '$before|7': {
              'a': clock.millisecondsSinceEpoch,
              'd': {'t': 1, 'n': 'Siete', 'p': 2400000, 'd': 6000000},
            },
          },
        },
      });
      await sala.use();
      await source('a');
      await sala.run();
      expect(await minutes('a', '7'), 40);
      expect(history('tv-sala').keys, ['$now|7']);
      // Y su copia antigua no resucita lo que aquí se borra después.
      later();
      await WatchHistoryService().deleteWatchHistory('a', '7');
      await sala.run();
      later();
      await sala.run();
      expect(await minutes('a', '7'), isNull);
      await cuarto.use();
      await source('b');
      await cuarto.run();
      expect(await minutes('b', '7'), isNull,
          reason: 'un aparato nuevo no lo recupera del archivo antiguo');
    });

    test('lo recordado por este aparato con la huella antigua se convierte: '
        'ni duplica ni pierde', () async {
      await sala.use();
      await source('a');
      await watch('a', '7', 40);
      await sala.run();
      // Como lo habría dejado la versión anterior: todo con la otra huella.
      final file = File('${sala.dir.path}/drive_sync.json');
      file.writeAsStringSync(file
          .readAsStringSync()
          .replaceAll(now, before)
          .replaceFirst(RegExp('"uploaded":"[0-9a-f]+"'), '"uploaded":"antes"'));
      final mine = fileOf('tv-sala');
      drive.add(FakeFile(
        id: mine.id,
        name: mine.name,
        bytes: utf8.encode(utf8.decode(mine.bytes).replaceAll(now, before)),
        properties: mine.properties,
        appCreated: true,
      ));
      later();
      await sala.run();
      expect(history('tv-sala').keys, ['$now|7']);
      expect(await minutes('a', '7'), 40);
      final row = await WatchHistoryService().getWatchHistory('a', '7');
      expect(row!.lastWatched, clock.subtract(const Duration(minutes: 5)),
          reason: 'no parece visto de nuevo');
    });

    test('una lista sin dirección conserva su huella de siempre', () {
      final file = Playlist(
        id: 'f',
        name: 'Archivo',
        type: PlaylistType.m3u,
        createdAt: DateTime(2026),
      );
      expect(SyncSources.sourceKey(file), SyncSources.legacySourceKey(file));
    });
  });

  group('archivos que no se entienden: lo local no se toca', () {
    Future<void> seeded() async {
      await sala.use();
      await source('a');
      await watch('a', '7', 40);
      await sala.run();
    }

    test('dañado: se ignora ese aparato y se dice cuál', () async {
      await seeded();
      foreign('roto', content: '{"v":4,"records":', marks: {
        'rensi_device_name': 'Teléfono viejo',
      });
      later();
      await sala.run();
      expect(await minutes('a', '7'), 40);
      final broken = sala.sync.devices.firstWhere((d) => d.id == 'roto');
      expect(broken.state, SyncDeviceState.damaged);
      expect(broken.name, 'Teléfono viejo');
      expect(sala.sync.error, isNull);
      expect(sala.sync.newerSeen, isFalse);
    });

    test('con forma válida pero contenido absurdo: tampoco borra nada',
        () async {
      await seeded();
      foreign('raro', content: {
        'v': 4,
        'records': {
          'history': {'no': 'es un registro', 'otro': 7, 'x': null},
          'favorites': 'texto',
          'settings': [1, 2, 3],
        },
      });
      later();
      await sala.run();
      expect(await minutes('a', '7'), 40);
    });

    test('un registro mal tipado en el archivo de otro se salta él solo: lo '
        'demás llega, no hay error y se apunta a ese aparato', () async {
      await seeded();
      final at = clock.millisecondsSinceEpoch;
      final src = castSourceKey(url: 'http://panel.example.org', username: 'u');
      foreign('raro', content: {
        'v': 4,
        'records': {
          'history': {
            '$src|8': {
              'a': at,
              'd': {'t': 1, 'n': 'Buena', 'p': 600000, 'd': 6000000},
            },
            '$src|9': {
              'a': at,
              'd': {'t': 'uno', 'n': 7, 'p': 'mucho', 'd': [], 's': 5},
            },
            '$src|10': {
              'a': at,
              'd': {'t': 1, 'n': 12, 'p': '3', 'd': null, 's': 5, 'x': 1},
            },
            '$src': {'a': at, 'd': {'t': 1}},
            '$src|%E0%A4%A': {'a': at, 'd': {'t': 1}},
          },
          'favorites': {
            '$src|x|5|': {'a': at, 'd': {'n': 'Tipo absurdo'}},
            '$src|1|5|': {'a': at, 'd': {'n': 3, 'i': 4, 'c': 'ayer'}},
            '$src|1|6|': {'a': at, 'd': {'n': 'Buena fav'}},
            '$src|1': {'a': at, 'd': {'n': 'Corta'}},
          },
          'wishlist': {
            'movie|1': {'a': at, 'd': {'id': 'no', 'title': 4}},
          },
        },
      }, marks: {'rensi_device_name': 'Raro'});
      later();
      await sala.run();
      expect(sala.sync.error, isNull);
      expect(await minutes('a', '7'), 40);
      expect(await minutes('a', '8'), 10);
      expect(await minutes('a', '9'), isNull);
      expect(
          {for (final f in await sala.db.getAllFavorites()) f.streamId},
          containsAll(['6']));
      expect(sala.sync.devices.firstWhere((d) => d.id == 'raro').state,
          SyncDeviceState.damaged);
      // Y no se queda reintentando con error.
      later();
      await sala.run();
      expect(sala.sync.error, isNull);
      expect(sala.sync.failures, 0);
    });

    test('un registro anidado 200 000 niveles, fechas imposibles y claves '
        'enormes en el archivo de otro: se saltan, no rompen la pasada y lo '
        'bueno de ese archivo llega', () async {
      await seeded();
      final at = clock.millisecondsSinceEpoch;
      final src = castSourceKey(url: 'http://panel.example.org', username: 'u');
      final bomb = '${'{"a":' * 200000}1${'}' * 200000}';
      final ok = jsonEncode({'t': 1, 'n': 'Buena', 'p': 600000, 'd': 6000000});
      foreign(
        'hostil',
        content: '{"v":4,"records":{"history":{'
            '"$src|8":{"a":$at,"d":$ok},'
            '"$src|20":{"a":$at,"d":$bomb},'
            '"$src|21":{"a":9223372036854775807,"d":$ok},'
            '"$src|22":{"a":-5,"d":$ok},'
            '"$src|23":{"a":$at,"d":$ok,"x":9223372036854775807},'
            '"$src|24":{"a":4102444800001,"d":$ok},'
            '"$src|${'9' * 5000}":{"a":$at,"d":$ok}'
            '}}}',
        marks: {'rensi_device_name': 'Hostil'},
      );
      later();
      await sala.run();
      expect(sala.sync.error, isNull);
      expect(await minutes('a', '7'), 40, reason: 'lo propio no se toca');
      expect(await minutes('a', '8'), 10, reason: 'lo bueno del archivo llega');
      for (final id in ['20', '21', '22', '23', '24']) {
        expect(await minutes('a', id), isNull, reason: id);
      }
      expect(sala.sync.devices.firstWhere((d) => d.id == 'hostil').state,
          SyncDeviceState.damaged);
      // Nada de eso pasa al archivo propio ni deja la sincronía reintentando.
      final mine = utf8.decode(fileOf('tv-sala').bytes);
      expect(mine.length, lessThan(5000));
      expect(mine, isNot(contains('9223372036854775807')));
      later();
      await sala.run();
      expect(sala.sync.error, isNull);
      expect(sala.sync.failures, 0);
    });

    test('una fecha de mañana o de 2099 en el archivo de otro no pisa el '
        'avance de aquí', () async {
      await seeded();
      final src = castSourceKey(url: 'http://panel.example.org', username: 'u');
      Map<String, dynamic> at(DateTime when, int minutes) => {
            'a': when.millisecondsSinceEpoch,
            'd': {'t': 1, 'n': 'X', 'p': minutes * 60000, 'd': 6000000},
          };
      foreign('adelantado', content: {
        'v': 4,
        'records': {
          'history': {
            '$src|7': at(DateTime(2099), 1),
            '$src|8': at(clock.add(const Duration(days: 2)), 2),
            '$src|9': at(clock.add(const Duration(hours: 12)), 3),
          },
        },
      });
      later();
      await sala.run();
      expect(await minutes('a', '7'), 40, reason: 'el 2099 no gana');
      expect(await minutes('a', '8'), isNull);
      expect(await minutes('a', '9'), 3, reason: 'medio día de desfase, sí');
      expect(sala.sync.devices.firstWhere((d) => d.id == 'adelantado').state,
          SyncDeviceState.damaged);
      expect(utf8.decode(fileOf('tv-sala').bytes),
          isNot(contains('${DateTime(2099).millisecondsSinceEpoch}')));
    });

    test('ajustes, primera vez que se juntan dos aparatos: lo que ninguno ha '
        'cambiado no se mezcla; un cambio de verdad sí cruza', () async {
      Future<Map<String, Object?>> settings() async {
        final p = await SharedPreferences.getInstance();
        return {
          for (final k in ['theme_mode', 'autoplay_next', 'seek_step_s'])
            k: p.get(k),
        };
      }

      sala.prefs = {
        'drive_sync_enabled': true,
        'theme_mode': 'dark',
        'autoplay_next': true,
        'seek_step_s': 10,
      };
      cuarto.prefs = {
        'drive_sync_enabled': true,
        'theme_mode': 'light',
        'autoplay_next': false,
        'seek_step_s': 30,
      };
      final salaBefore = {...sala.prefs}..remove('drive_sync_enabled');
      final cuartoBefore = {...cuarto.prefs}..remove('drive_sync_enabled');
      for (var i = 0; i < 3; i++) {
        later();
        await sala.run();
        expect(await settings(), salaBefore, reason: 'sala, vuelta $i');
        await cuarto.run();
        expect(await settings(), cuartoBefore, reason: 'cuarto, vuelta $i');
      }
      // La sala cambia uno a propósito: ese llega; los demás siguen suyos.
      later();
      await sala.use();
      await (await SharedPreferences.getInstance()).setInt('seek_step_s', 20);
      await sala.run();
      later();
      await cuarto.run();
      expect(await settings(), {...cuartoBefore, 'seek_step_s': 20});
      later();
      await sala.run();
      expect(await settings(), {...salaBefore, 'seek_step_s': 20});
      // Uno que nadie había tocado nunca y se pone ahora: también es un
      // cambio de verdad, y cruza aunque el otro tenga el suyo de antes.
      await cuarto.use();
      await (await SharedPreferences.getInstance()).setBool('zap_invert', true);
      await cuarto.run();
      later();
      await sala.use();
      await (await SharedPreferences.getInstance())
          .setString('subtitle_track', 'fr');
      await sala.run();
      expect((await SharedPreferences.getInstance()).getBool('zap_invert'),
          isTrue);
      later();
      await cuarto.run();
      expect(
          (await SharedPreferences.getInstance()).getString('subtitle_track'),
          'fr');
    });

    test('ajustes: al ampliar lo que viaja, lo que ya estaba no se impone; '
        'lo cambiado en esa misma pasada lleva su fecha y cruza', () async {
      sala.prefs = {
        'drive_sync_enabled': true,
        'drive_sync_settings_basic': true,
        'locale': 'es',
        'seek_step_s': 10,
        'autoplay_next': true,
      };
      cuarto.prefs = {
        'drive_sync_enabled': true,
        'seek_step_s': 30,
        'autoplay_next': false,
      };
      await sala.run();
      await cuarto.run();
      later();
      await sala.run();
      // La sala acepta llevar todos sus ajustes y, a la vez, cambia uno.
      later();
      await sala.use();
      var p = await SharedPreferences.getInstance();
      await p.setBool('drive_sync_settings_basic', false);
      await p.setInt('seek_step_s', 20);
      await sala.run();
      p = await SharedPreferences.getInstance();
      expect(p.getInt('seek_step_s'), 20);
      expect(p.getBool('autoplay_next'), isTrue, reason: 'lo suyo sigue');
      later();
      await cuarto.run();
      p = await SharedPreferences.getInstance();
      expect(p.getInt('seek_step_s'), 20, reason: 'el cambio de verdad cruza');
      expect(p.getBool('autoplay_next'), isFalse,
          reason: 'lo que la sala ya tenía de antes no se impone');
      later();
      await sala.run();
      p = await SharedPreferences.getInstance();
      expect(p.getInt('seek_step_s'), 20);
      expect(p.getBool('autoplay_next'), isTrue);
    });

    test('ajustes: si la pasada falla después de aplicar lo recibido, la '
        'siguiente no lo fecha como un cambio de este aparato', () async {
      Map<String, dynamic> sent(String device) =>
          ((jsonDecode(utf8.decode(fileOf(device).bytes)) as Map)['records']
              as Map)['settings'] as Map<String, dynamic>;
      sala.prefs = {'drive_sync_enabled': true, 'seek_step_s': 10};
      cuarto.prefs = {'drive_sync_enabled': true, 'seek_step_s': 30};
      await sala.run();
      await cuarto.run();
      later();
      await sala.use();
      await (await SharedPreferences.getInstance()).setInt('seek_step_s', 20);
      await sala.run();
      final stamp = (sent('tv-sala')['seek_step_s'] as Map)['a'];
      // El cuarto lo recibe y lo aplica, pero la pasada revienta justo
      // después, antes de guardar nada (aquí, la colección siguiente).
      later();
      final broken = _BreaksOnce();
      cuarto.collections = [SettingsSync(), broken];
      await cuarto.use();
      expect(await cuarto.sync.run(), isFalse);
      expect(broken.broke, isTrue);
      expect((await SharedPreferences.getInstance()).getInt('seek_step_s'), 20);
      // Siguiente pasada: es el cambio de la sala, con su fecha.
      later();
      cuarto.collections = null;
      await cuarto.run();
      expect((sent('tv-cuarto')['seek_step_s'] as Map)['a'], stamp);
      later();
      await sala.run();
      expect((sent('tv-sala')['seek_step_s'] as Map)['a'], stamp);
    });

    test('ajustes que aquí no cruzan (volumen, retraso del sonido…) recibidos de '
        'otro aparato ni se aplican ni se reenvían desde este', () async {
      await seeded();
      final at = clock.millisecondsSinceEpoch;
      foreign('otro', content: {
        'v': 4,
        'records': {
          'settings': {
            for (final k in [
              'volume',
              'audio_delay_ms.hdmi',
              'rec_location',
              'cast_tv_name',
              'locked_categories',
              'xmltv_url',
              'clave_que_no_existe',
            ])
              k: {'a': at, 'd': {'v': 'x'}},
            'autoplay_next': {'a': at, 'd': {'v': false}},
          },
        },
      });
      later();
      await sala.run();
      later();
      await sala.run();
      final mine = utf8.decode(fileOf('tv-sala').bytes);
      for (final k in ['volume', 'audio_delay_ms', 'rec_location',
          'cast_tv_name', 'locked_categories', 'xmltv_url', 'no_existe']) {
        expect(mine, isNot(contains(k)), reason: k);
      }
      expect(mine, contains('autoplay_next'));
      final p = await SharedPreferences.getInstance();
      expect(p.get('volume'), isNull);
      expect(p.get('locked_categories'), isNull);
      expect(p.get('cast_tv_name'), isNull);
    });

    test('lo que una tele quitó no vuelve porque otra, que lo vio antes, '
        'encienda la función después', () async {
      // El cuarto lo vio ayer, con la función apagada.
      await cuarto.use();
      await source('b');
      await watch('b', '7', 20);
      // La sala lo ve hoy, lo sube y después lo quita.
      later(const Duration(days: 1));
      await sala.use();
      await source('a');
      await watch('a', '7', 40);
      await sala.run();
      later();
      await WatchHistoryService().deleteWatchHistory('a', '7');
      await sala.run();
      // El cuarto enciende la función: su copia antigua no lo devuelve.
      later();
      await cuarto.run();
      expect(await minutes('b', '7'), isNull);
      later();
      await sala.run();
      expect(await minutes('a', '7'), isNull);
      // Pero lo que vea después de aquel borrado sí cuenta.
      later();
      await cuarto.use();
      await watch('b', '7', 55);
      await cuarto.run();
      await sala.run();
      expect(await minutes('a', '7'), 55);
    });

    test('de una versión posterior: no se lee, se avisa y no se pierde nada',
        () async {
      await seeded();
      // Aunque dijera que todo está borrado, no se le hace caso.
      foreign('nuevo', content: {
        'v': 9,
        'records': {
          'history': {
            for (final f in [fileOf('tv-sala')])
              for (final k in ((jsonDecode(utf8.decode(f.bytes))
                          as Map)['records']['history'] as Map)
                  .keys)
                k: {'x': 9999999999999},
          },
        },
      });
      later();
      await sala.run();
      expect(await minutes('a', '7'), 40);
      expect(sala.sync.newerSeen, isTrue);
      expect(sala.sync.devices.firstWhere((d) => d.id == 'nuevo').state,
          SyncDeviceState.newer);
    });

    test('marcado como posterior: ni siquiera se descarga', () async {
      await seeded();
      foreign('nuevo', content: 'lo que sea', marks: {'rensi_sync_v': '5'});
      drive.log.clear();
      await sala.run();
      expect(count('archivo-nuevo'), 0);
      expect(sala.sync.newerSeen, isTrue);
    });

    test('el propio archivo es de una versión posterior (se volvió a una '
        'anterior): no se pisa', () async {
      await seeded();
      final mine = fileOf('tv-sala');
      drive.add(FakeFile(
        id: mine.id,
        name: mine.name,
        bytes: utf8.encode('{"v":5,"records":{},"algo":"nuevo"}'),
        properties: {...mine.properties, 'rensi_sync_v': '5'},
        appCreated: true,
      ));
      later();
      await watch('a', '8', 15);
      await sala.run();
      expect(utf8.decode(fileOf('tv-sala').bytes), contains('"algo":"nuevo"'));
      expect(sala.sync.newerSeen, isTrue);
      expect(await minutes('a', '8'), 15);
    });

    test('la memoria local dañada no borra nada en ningún sitio', () async {
      await seeded();
      await cuarto.use();
      await source('b');
      await cuarto.run();
      File('${cuarto.dir.path}/drive_sync.json').writeAsStringSync('{{{');
      later();
      await cuarto.run();
      expect(await minutes('b', '7'), 40);
      await sala.run();
      expect(await minutes('a', '7'), 40);
    });
  });

  group('mis aparatos', () {
    Future<void> both() async {
      await sala.use();
      await source('a');
      await watch('a', '1', 10);
      await watch('a', '2', 20);
      await sala.run();
      await cuarto.use();
      await source('b');
      later();
      await cuarto.run();
    }

    test('cada uno con su nombre, su última vez y cuántos títulos aporta',
        () async {
      await both();
      final devices = cuarto.sync.devices;
      expect([for (final d in devices) d.name],
          ['Tele del cuarto', 'Tele del salón']);
      expect(devices.first.isThis, isTrue);
      expect(devices.last.isThis, isFalse);
      expect(devices.last.items, 2);
      expect(devices.first.items, 2, reason: 'ya recibió los dos');
      expect(devices.last.at, clock.subtract(const Duration(minutes: 5)));
      expect(devices.first.at, clock);
    });

    test('cambiar el nombre llega a los demás sin volver a subir el contenido',
        () async {
      await both();
      drive.log.clear();
      cuarto.name = 'Dormitorio';
      await cuarto.run();
      expect(count('/upload/'), 0);
      expect(fileOf('tv-cuarto').properties['rensi_device_name'], 'Dormitorio');
      await sala.run();
      expect(sala.sync.devices.last.name, 'Dormitorio');
    });

    test('el nombre se recorta y queda en una línea', () {
      expect(DriveDevice.cleanName('  Tele \n del   salón  '), 'Tele del salón');
      expect(DriveDevice.cleanName('x' * 80).length, DriveDevice.maxNameLength);
      // Cabe en una marca de Drive (124 bytes con su clave) en cualquier letra.
      final wide = DriveDevice.cleanName('电' * 80), emoji = '📺' * 80;
      for (final name in [wide, DriveDevice.cleanName(emoji)]) {
        expect(utf8.encode('rensi_device_name$name').length,
            lessThanOrEqualTo(124));
      }
    });

    test('quitar un aparato borra su archivo y no pierde nada de lo que '
        'aportó', () async {
      await both();
      expect(await cuarto.sync.removeDevice('tv-sala'), isNull);
      expect([for (final f in syncFiles()) f.properties['rensi_device']],
          ['tv-cuarto']);
      expect([for (final d in cuarto.sync.devices) d.id], ['tv-cuarto']);
      later();
      await cuarto.run();
      expect(await minutes('b', '1'), 10);
      expect(await minutes('b', '2'), 20);
    });

    test('olvidar avisa a quien guarde algo más de ese aparato, y su fallo '
        'no lo impide', () async {
      await both();
      final told = <String>[];
      DriveSync.onForget
        ..add((id) async => told.add(id))
        ..add((id) async => throw StateError('ajeno'));
      addTearDown(DriveSync.onForget.clear);
      expect(await cuarto.sync.removeDevice('tv-sala'), isNull);
      expect(told, ['tv-sala']);
      expect([for (final d in cuarto.sync.devices) d.id], ['tv-cuarto']);
    });

    test('olvidar no se queda esperando a una pasada atascada sin red',
        () async {
      await both();
      cuarto.timing = const DriveSyncTiming(
        start: Duration(hours: 1),
        interval: Duration(hours: 1),
        poll: Duration(hours: 1),
        forgetWait: Duration(milliseconds: 150),
      );
      cuarto.retryDelay = const Duration(seconds: 4);
      await cuarto.use();
      // Una pasada que tropieza con la red y se queda reintentando.
      drive.failures.add(('/drive/v3/files', FakeResponse(0, const [])));
      final stuck = cuarto.sync.run(force: true);
      await wait(50);
      expect(cuarto.sync.isRunning, isTrue);
      final sw = Stopwatch()..start();
      expect(await cuarto.sync.removeDevice('tv-sala'), isNull);
      expect(sw.elapsedMilliseconds, lessThan(3000),
          reason: 'esperó a la pasada atascada');
      expect(syncFiles().map((f) => f.properties['rensi_device']),
          ['tv-cuarto']);
      await stuck;
      expect(const DriveSyncTiming().forgetWait, const Duration(seconds: 12));
    });

    test('un aparato quitado que vuelve a sincronizar reaparece con lo suyo',
        () async {
      await both();
      await cuarto.sync.removeDevice('tv-sala');
      later();
      await sala.run();
      expect(syncFiles(), hasLength(2));
      expect(await minutes('a', '1'), 10);
      await cuarto.run();
      expect([for (final d in cuarto.sync.devices) d.id],
          ['tv-cuarto', 'tv-sala']);
    });

    test('no se puede quitar a sí mismo, y sin red dice por qué', () async {
      await both();
      expect(await cuarto.sync.removeDevice('tv-cuarto'), DriveError.forbidden);
      drive.failures.add(('/drive/v3/files', FakeResponse(0, const [])));
      drive.failures.add(('/drive/v3/files', FakeResponse(0, const [])));
      drive.failures.add(('/drive/v3/files', FakeResponse(0, const [])));
      drive.failures.add(('/drive/v3/files', FakeResponse(0, const [])));
      expect(await cuarto.sync.removeDevice('tv-sala'), DriveError.offline);
      expect(syncFiles(), hasLength(2));
    });

    test('dos archivos del mismo aparato (subida repetida): queda uno',
        () async {
      await both();
      final mine = fileOf('tv-cuarto');
      drive.add(FakeFile(
        id: 'repetido',
        name: mine.name,
        bytes: mine.bytes,
        properties: mine.properties,
        modified: mine.modified.subtract(const Duration(days: 1)),
        appCreated: true,
      ));
      later();
      await cuarto.run();
      expect(syncFiles().where((f) => f.properties['rensi_device'] == 'tv-cuarto'),
          hasLength(1));
      expect(drive.files.containsKey('repetido'), isFalse);
    });

    test('el estado se recuerda al volver a abrir la app', () async {
      await both();
      final at = cuarto.sync.lastAt;
      expect(at, isNotNull);
      await sala.use();
      await cuarto.use(); // otra instancia: como tras reiniciar
      expect(cuarto.sync.lastAt, isNull);
      await cuarto.sync.load();
      expect(cuarto.sync.lastAt, at);
      expect([for (final d in cuarto.sync.devices) d.name],
          ['Tele del cuarto', 'Tele del salón']);
    });

    test('las marcas del archivo solo dicen quién es y cuándo: ni fuentes ni '
        'cuentas', () async {
      await both();
      for (final f in syncFiles()) {
        expect(f.properties.keys.toSet(), {
          'rensi_kind',
          'rensi_device',
          'rensi_device_name',
          'rensi_sync_v',
          'rensi_synced',
        });
        final all = '${f.name} ${f.properties}';
        for (final secret in ['panel.example.org', drive.account, 'clave']) {
          expect(all, isNot(contains(secret)));
        }
      }
    });
  });

  group('consumo', () {
    test('en reposo: una consulta, ninguna descarga y ninguna subida',
        () async {
      await sala.use();
      await source('a');
      await watch('a', '1', 10);
      await sala.run();
      await cuarto.use();
      await source('b');
      await cuarto.run();
      drive.log.clear();
      for (var i = 0; i < 3; i++) {
        later();
        expect(await cuarto.sync.run(), isTrue);
      }
      expect(drive.log, List.filled(3, 'GET /drive/v3/files'),
          reason: 'el archivo del otro no cambió: no se vuelve a bajar');
    });

    test('sin cambios deja constancia de que sigue vivo una vez por hora, '
        'sin subir el contenido', () async {
      await sala.use();
      await source('a');
      await sala.run();
      final first = fileOf('tv-sala').properties['rensi_synced'];
      drive.log.clear();
      later(const Duration(minutes: 59));
      await sala.run();
      expect(fileOf('tv-sala').properties['rensi_synced'], first);
      later(const Duration(minutes: 2));
      await sala.run();
      expect(fileOf('tv-sala').properties['rensi_synced'], isNot(first));
      expect(count('/upload/'), 0);
      expect(count('PATCH'), 1);
    });

    test('un archivo de antes (sin marcas nuevas) las recibe sin resubirse',
        () async {
      await sala.use();
      await source('a');
      await sala.run();
      final mine = fileOf('tv-sala');
      drive.add(FakeFile(
        id: mine.id,
        name: mine.name,
        bytes: mine.bytes,
        properties: const {'rensi_kind': 'sync', 'rensi_device': 'tv-sala'},
        modified: mine.modified,
        appCreated: true,
      ));
      drive.log.clear();
      await sala.run();
      expect(count('/upload/'), 0);
      expect(fileOf('tv-sala').properties['rensi_device_name'], 'Tele del salón');
    });
  });

  group('cuándo sube', () {
    Future<void> started(_Device d) async {
      d.timing = _fast;
      await d.use();
      d.sync.start();
      addTearDown(d.sync.stop);
    }

    test('al guardar el avance (pausar, terminar, salir) sube sola enseguida',
        () async {
      await started(sala);
      await source('a');
      await watch('a', '7', 40);
      EventBus().emit('history_changed', null);
      await until(() => syncFiles().isNotEmpty, why: 'no subió');
      await until(() => !sala.sync.isRunning);
      expect(utf8.decode(fileOf('tv-sala').bytes), contains('"p":2400000'));
      expect(sala.sync.lastAt, isNotNull);
    });

    test('viendo algo, el guardado periódico no sube; al pausar, sí',
        () async {
      await started(sala);
      await source('a');
      sala.busy = true;
      // Mientras se ve, el avance se guarda cada poco: la espera se renueva.
      for (var i = 0; i < 6; i++) {
        await watch('a', '7', 10 + i);
        EventBus().emit('history_changed', null);
        await wait(50);
      }
      expect(syncFiles(), isEmpty, reason: 'subió en mitad de la película');
      // Pausa: deja de guardarse y, pasada la calma, sube aunque el
      // reproductor siga abierto.
      await until(() => syncFiles().isNotEmpty, why: 'no subió al pausar');
      await until(() => !sala.sync.isRunning);
      expect(utf8.decode(fileOf('tv-sala').bytes), contains('"p":900000'));
    });

    test('una ronda (o volver a la app) con el vídeo abierto no se lleva por '
        'delante la subida que esperaba la pausa', () async {
      await started(sala);
      await source('a');
      sala.busy = true;
      await watch('a', '7', 40);
      EventBus().emit('history_changed', null);
      await wait(100);
      expect(await sala.sync.run(), isFalse);
      sala.sync.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await wait(100);
      expect(await sala.sync.run(), isFalse);
      await until(() => syncFiles().isNotEmpty, why: 'se perdió la subida');
      await until(() => !sala.sync.isRunning);
      expect(utf8.decode(fileOf('tv-sala').bytes), contains('"p":2400000'));
    });

    test('tampoco se lleva el reintento tras un fallo de red', () async {
      await started(sala);
      await source('a');
      sala.busy = true;
      await watch('a', '7', 40);
      for (var i = 0; i < 4; i++) {
        drive.failures.add(('/drive/v3/files', FakeResponse(0, const [])));
      }
      expect(await sala.sync.run(force: true), isFalse);
      expect(sala.sync.error, DriveError.offline);
      expect(await sala.sync.run(), isFalse);
      await until(() => syncFiles().isNotEmpty, why: 'se perdió el reintento');
    });

    test('al PAUSAR sube ya, sin la calma larga del reproductor', () async {
      await started(sala);
      await source('a');
      sala.busy = true;
      await watch('a', '7', 40);
      EventBus().emit('history_changed', null);
      EventBus().emit(DriveSync.pausedEvent, null);
      final sw = Stopwatch()..start();
      await until(() => syncFiles().isNotEmpty, why: 'no subió al pausar');
      expect(sw.elapsedMilliseconds, lessThan(600),
          reason: 'esperó la calma de reproducir (700 ms)');
      // Una pausa sin nada nuevo que contar no gasta una pasada.
      await until(() => !sala.sync.isRunning);
      final runs = count('GET /drive/v3/files');
      EventBus().emit(DriveSync.pausedEvent, null);
      await wait(150);
      expect(count('GET /drive/v3/files'), runs);
    });

    test('pausar en una tele → está en la otra en menos de un minuto (a '
        'escala 1:20: las mismas reglas con las esperas de fábrica ÷ 20)',
        () async {
      const factory = DriveSyncTiming();
      expect(factory.quietPaused + factory.poll,
          lessThanOrEqualTo(const Duration(seconds: 47)),
          reason: 'quedan 13 s para guardar, subir y bajar');
      // La calma de reproducir no se escala: así se distingue de la de pausar
      // aunque la máquina vaya lenta.
      Duration scaled(Duration d) => d ~/ 20;
      final timing = DriveSyncTiming(
        start: const Duration(hours: 1),
        interval: const Duration(hours: 1),
        poll: scaled(factory.poll),
        quiet: scaled(factory.quiet),
        quietPlaying: factory.quietPlaying,
        quietPaused: scaled(factory.quietPaused),
      );
      // El cuarto ya está al día y a la vista, sin reproducir nada.
      await cuarto.use();
      await source('b');
      await cuarto.run();
      // La sala ve algo y pausa.
      sala.timing = timing;
      await sala.use();
      await source('a');
      sala.sync.start();
      sala.busy = true;
      await watch('a', '7', 40);
      final sw = Stopwatch()..start();
      EventBus().emit('history_changed', null);
      EventBus().emit(DriveSync.pausedEvent, null);
      await until(() => syncFiles().any(
          (f) => utf8.decode(f.bytes).contains('"p":2400000')));
      final up = sw.elapsedMilliseconds;
      sala.sync.stop();
      await until(() => !sala.sync.isRunning);
      // El cuarto, en el peor caso: su ronda acaba de pasar.
      cuarto.timing = timing;
      await cuarto.use();
      cuarto.sync.start();
      addTearDown(cuarto.sync.stop);
      sw
        ..reset()
        ..start();
      while (await minutes('b', '7') == null &&
          sw.elapsedMilliseconds < 15000) {
        await wait(10);
      }
      final down = sw.elapsedMilliseconds;
      expect(await minutes('b', '7'), 40);
      // Lo que se mide es la REGLA, no la máquina: cada tramo tarda su espera
      // (a escala) más lo que cueste una pasada aquí, con 3 s de holgura por
      // tramo para una máquina cargada. En un aparato real esas pasadas
      // tienen los 13 s que sobran del minuto.
      const slack = 3000;
      expect(up, lessThan(timing.quietPaused.inMilliseconds + slack),
          reason: 'subió con la calma larga, no con la de pausar');
      expect(up, lessThan(timing.quietPlaying.inMilliseconds),
          reason: 'subió con la calma larga, no con la de pausar');
      expect(down, lessThan(timing.poll.inMilliseconds + slack),
          reason: 'no bajó en su primera ronda');
    });

    test('a la vista y sin reproducir pregunta en cada ronda corta; con un '
        'vídeo abierto o en segundo plano, no', () async {
      sala.timing = const DriveSyncTiming(
        start: Duration(hours: 1),
        interval: Duration(hours: 1),
        poll: Duration(milliseconds: 60),
      );
      await sala.use();
      await source('a');
      await sala.sync.run();
      sala.sync.start();
      addTearDown(sala.sync.stop);
      drive.log.clear();
      await until(() => count('GET /drive/v3/files') >= 3);
      expect(count('/upload/'), 0, reason: 'en reposo solo consulta');
      expect(count('alt=media'), 0);
      sala.busy = true;
      await until(() => !sala.sync.isRunning);
      drive.log.clear();
      await wait(250);
      expect(drive.log, isEmpty, reason: 'reproduciendo no baja');
      sala.busy = false;
      sala.sync.didChangeAppLifecycleState(AppLifecycleState.paused);
      await until(() => !sala.sync.isRunning);
      await wait(80);
      drive.log.clear();
      await wait(250);
      expect(drive.log, isEmpty, reason: 'en segundo plano va a la ronda larga');
    });

    test('si el guardado de la pausa llega DESPUÉS de su aviso, sube igual '
        'de pronto', () async {
      await started(sala);
      await source('a');
      sala.busy = true;
      EventBus().emit(DriveSync.pausedEvent, null);
      await wait(60);
      await watch('a', '7', 40);
      final sw = Stopwatch()..start();
      EventBus().emit('history_changed', null);
      await until(() => syncFiles().isNotEmpty, why: 'no subió');
      expect(sw.elapsedMilliseconds, lessThan(600),
          reason: 'volvió a la calma larga (700 ms)');
    });

    test('una pasada forzada con el reproductor abierto solo SUBE: lo ajeno '
        'no se baja ni se aplica hasta cerrarlo', () async {
      await cuarto.use();
      await source('b');
      await cuarto.run();
      await sala.use();
      await source('a');
      await watch('a', '7', 40);
      await sala.run();
      // El cuarto está viendo otra cosa y pausa.
      later();
      await cuarto.use();
      cuarto.busy = true;
      await watch('b', '9', 20);
      drive.log.clear();
      expect(await cuarto.sync.run(force: true), isTrue);
      expect(count('alt=media'), 0, reason: 'no baja con el vídeo abierto');
      expect(await minutes('b', '7'), isNull, reason: 'ni aplica lo ajeno');
      expect(utf8.decode(fileOf('tv-cuarto').bytes), contains('|9"'),
          reason: 'lo propio sí sube');
      // Cierra el reproductor: ahora sí.
      cuarto.busy = false;
      later();
      expect(await cuarto.sync.run(), isTrue);
      expect(await minutes('b', '7'), 40);
      expect(await minutes('b', '9'), 20);
      await sala.run();
      expect(await minutes('a', '9'), 20);
    });

    test('ronda en reposo: se queda en la consulta, sin releer el historial; '
        'un cambio vuelve a leerlo', () async {
      final history = _CountingHistory();
      sala.collections = [
        history,
        FavoritesSync(),
        WishlistSync(),
        SettingsSync(),
      ];
      sala.timing = const DriveSyncTiming(
        start: Duration(hours: 1),
        interval: Duration(hours: 1),
        poll: Duration(milliseconds: 40),
        quiet: Duration(milliseconds: 20),
      );
      await sala.use();
      await source('a');
      await watch('a', '7', 40);
      sala.sync.start();
      addTearDown(sala.sync.stop);
      EventBus().emit('history_changed', null);
      await until(() => syncFiles().isNotEmpty);
      await until(() => sala.sync.idleRounds >= 1);
      // Antes: una lectura completa por ronda. Ahora: ninguna.
      final reads = history.reads, rounds = sala.sync.idleRounds;
      drive.log.clear();
      await until(() => sala.sync.idleRounds >= rounds + 5);
      expect(history.reads, reads, reason: 'releyó el historial en reposo');
      expect(count('/upload/'), 0);
      expect(count('alt=media'), 0);
      expect(drive.log.every((l) => l.startsWith('GET ')), isTrue);
      // Un ajuste cambiado (no avisa) y un título visto sí la despiertan.
      await (await SharedPreferences.getInstance()).setInt('seek_step_s', 25);
      await until(() => history.reads > reads, why: 'no vio el ajuste');
      await until(() =>
          utf8.decode(fileOf('tv-sala').bytes).contains('seek_step_s'));
      final again = history.reads;
      await watch('a', '8', 10);
      EventBus().emit('history_changed', null);
      await until(() => history.reads > again);
      await until(
          () => utf8.decode(fileOf('tv-sala').bytes).contains('|8"'));
      // Lo de otro aparato también: se baja y se aplica.
      foreign('otro', content: {
        'v': 4,
        'records': {
          'history': {
            '${castSourceKey(url: 'http://panel.example.org', username: 'u')}|9': {
              'a': clock.millisecondsSinceEpoch,
              'd': {'t': 1, 'n': 'Nueve', 'p': 600000, 'd': 6000000},
            },
          },
        },
      });
      for (var i = 0; i < 300 && await minutes('a', '9') == null; i++) {
        await wait(10);
      }
      expect(await minutes('a', '9'), 10);
    });

    test('la ronda periódica sigue sin molestar con un vídeo en marcha',
        () async {
      await sala.use();
      sala.busy = true;
      drive.log.clear();
      expect(await sala.sync.run(), isFalse);
      expect(drive.log, isEmpty);
      expect(await sala.sync.run(force: true), isTrue);
    });

    test('al salir de la app sube lo pendiente aunque haya un vídeo abierto',
        () async {
      await started(sala);
      await source('a');
      sala.busy = true;
      await watch('a', '7', 40);
      sala.sync.didChangeAppLifecycleState(AppLifecycleState.paused);
      EventBus().emit('history_changed', null);
      await until(() => syncFiles().isNotEmpty, why: 'no subió al salir');
      await until(() => !sala.sync.isRunning);
      // En segundo plano y reproduciendo no sube con cada guardado.
      drive.log.clear();
      for (var i = 0; i < 4; i++) {
        await watch('a', '7', 50 + i);
        EventBus().emit('history_changed', null);
        await wait(60);
      }
      expect(count('/upload/'), 0);
    });

    test('lo que llega de otro aparato no provoca otra subida', () async {
      await cuarto.use();
      await source('b');
      await watch('b', '7', 40);
      await cuarto.run();
      await started(sala);
      await source('a');
      await sala.sync.run();
      expect(await minutes('a', '7'), 40);
      final runs = count('GET /drive/v3/files');
      await wait(200);
      expect(count('GET /drive/v3/files'), runs,
          reason: 'el aviso de «historial cambiado» era de la propia sincronización');
      // Un cambio hecho aquí después sí sube.
      later();
      await watch('a', '7', 60);
      EventBus().emit('history_changed', null);
      await until(() => count('GET /drive/v3/files') > runs);
    });

    test('un favorito o «Mi lista» también la despiertan', () async {
      await started(sala);
      await source('a');
      for (final event in ['favorites_changed', 'tmdb_wishlist_changed']) {
        await until(() => !sala.sync.isRunning);
        final runs = count('GET /drive/v3/files');
        EventBus().emit(event, null);
        await until(() => count('GET /drive/v3/files') > runs, why: event);
      }
    });

    test('apagada no escucha nada', () async {
      sala.timing = _fast;
      await sala.use();
      await UserPreferences.setDriveSyncEnabled(false);
      sala.sync.start();
      addTearDown(sala.sync.stop);
      drive.log.clear();
      EventBus().emit('history_changed', null);
      await wait(150);
      expect(drive.log, isEmpty);
    });
  });

  group('fallos de red', () {
    final cut = FakeResponse(0, const []);

    Future<void> started(_Device d) async {
      d.timing = _fast;
      await d.use();
      d.sync.start();
      addTearDown(d.sync.stop);
    }

    /// Sin red durante [requests] peticiones.
    void offline(int requests) {
      for (var i = 0; i < requests; i++) {
        drive.failures.add(('/', cut));
      }
    }

    test('sin red: lo dice, no pierde nada y reintenta sola con esperas '
        'cada vez más largas', () async {
      await started(sala);
      await source('a');
      await watch('a', '7', 40);
      // Cada intento hace 4 peticiones antes de rendirse: fallan tres.
      offline(12);
      final began = DateTime.now();
      expect(await sala.sync.run(force: true), isFalse);
      expect(sala.sync.error, DriveError.offline);
      expect(sala.sync.failures, 1);
      expect(await minutes('a', '7'), 40);
      await until(() => syncFiles().isNotEmpty, why: 'no reintentó');
      await until(() => !sala.sync.isRunning);
      // 40 + 80 + 160 ms de espera como mínimo entre los cuatro intentos.
      expect(DateTime.now().difference(began).inMilliseconds,
          greaterThanOrEqualTo(270));
      expect(sala.sync.error, isNull);
      expect(sala.sync.failures, 0);
      expect(utf8.decode(fileOf('tv-sala').bytes), contains('"p":2400000'));
    });

    test('la ronda corta no acorta la espera creciente tras un fallo',
        () async {
      sala.timing = const DriveSyncTiming(
        start: Duration(hours: 1),
        interval: Duration(hours: 1),
        poll: Duration(milliseconds: 30),
        retry: Duration(milliseconds: 600),
        retryMax: Duration(seconds: 2),
      );
      await sala.use();
      await source('a');
      sala.sync.start();
      addTearDown(sala.sync.stop);
      for (var i = 0; i < 60; i++) {
        drive.failures.add(('/drive/v3/files', FakeResponse(0, const [])));
      }
      drive.log.clear();
      expect(await sala.sync.run(), isFalse);
      final first = drive.failures.length;
      // Diez rondas después sigue sin haber vuelto a intentarlo.
      await wait(300);
      expect(drive.failures.length, first,
          reason: 'la ronda reintentó antes de tiempo');
      sala.sync.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await wait(50);
      expect(drive.failures.length, first, reason: 'volver a la app, tampoco');
      // Pasada la espera, sí.
      await until(() => drive.failures.length < first);
    });

    test('«demasiadas peticiones»: una sola petición, sin ráfaga; se obedece '
        'el Retry-After y nadie lo acorta', () async {
      sala.timing = const DriveSyncTiming(
        start: Duration(hours: 1),
        interval: Duration(hours: 1),
        poll: Duration(milliseconds: 30),
        quiet: Duration(milliseconds: 20),
        retry: Duration(milliseconds: 40),
        retryMax: Duration(milliseconds: 160),
      );
      await sala.use();
      await source('a');
      await watch('a', '7', 40);
      sala.sync.start();
      addTearDown(sala.sync.stop);
      drive.failures.add((
        '/drive/v3/files',
        FakeResponse.json(429, {
          'error': {
            'errors': [
              {'reason': 'rateLimitExceeded'}
            ]
          }
        }, headers: {'retry-after': '1'}),
      ));
      drive.log.clear();
      final sw = Stopwatch()..start();
      expect(await sala.sync.run(force: true), isFalse);
      expect(sala.sync.error, DriveError.rateLimited);
      expect(count('/drive/v3/files'), 1, reason: 'reintentó en ráfaga');
      // Ni la ronda ni un cambio del usuario vuelven antes de lo que pidió.
      EventBus().emit('history_changed', null);
      await wait(500);
      expect(count('/drive/v3/files'), 1);
      await until(() => syncFiles().isNotEmpty, why: 'no volvió');
      expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(950));
      await until(() => !sala.sync.isRunning);
      expect(sala.sync.error, isNull);
    });

    test('el error se recuerda con la última vez que fue bien', () async {
      await sala.use();
      await source('a');
      await sala.run();
      final at = sala.sync.lastAt;
      later();
      offline(4);
      expect(await sala.sync.run(), isFalse);
      expect(sala.sync.error, DriveError.offline);
      expect(sala.sync.lastAt, at);
      final saved = DriveSyncStatus.decode(await driveSyncState.read());
      expect(saved.error, DriveError.offline);
      expect(saved.lastAt, at);
      expect(saved.devices, hasLength(1));
    });

    test('corte a media subida: lo recibido ya está puesto y la siguiente '
        'completa', () async {
      await cuarto.use();
      await source('b');
      await watch('b', '7', 40);
      await cuarto.run();
      await sala.use();
      await source('a');
      await watch('a', '9', 5);
      drive.failures
          .add(('/upload/', FakeGoogleDrive.apiError(500, 'backendError')));
      drive.failures
          .add(('/upload/', FakeGoogleDrive.apiError(500, 'backendError')));
      drive.failures
          .add(('/upload/', FakeGoogleDrive.apiError(500, 'backendError')));
      drive.failures
          .add(('/upload/', FakeGoogleDrive.apiError(500, 'backendError')));
      expect(await sala.sync.run(), isFalse);
      expect(sala.sync.error, DriveError.server);
      expect(await minutes('a', '7'), 40, reason: 'lo bajado se conserva');
      expect(await minutes('a', '9'), 5);
      await sala.run();
      await cuarto.run();
      expect(await minutes('b', '9'), 5);
    });

    test('Drive lleno o permiso retirado: no insiste cada pocos segundos',
        () async {
      await started(sala);
      await source('a');
      await watch('a', '7', 40);
      drive.failures.add(
          ('/upload/', FakeGoogleDrive.apiError(403, 'storageQuotaExceeded')));
      expect(await sala.sync.run(force: true), isFalse);
      expect(sala.sync.error, DriveError.storageFull);
      expect(sala.sync.failures, 0);
      final requests = drive.log.length;
      await wait(250);
      expect(drive.log.length, requests);
    });

    test('la descarga de un aparato falla: no se da por bueno a medias',
        () async {
      await cuarto.use();
      await source('b');
      await watch('b', '7', 40);
      await cuarto.run();
      await sala.use();
      await source('a');
      await watch('a', '9', 5);
      final id = fileOf('tv-cuarto').id;
      for (var i = 0; i < 4; i++) {
        drive.failures.add((id, cut));
      }
      expect(await sala.sync.run(), isFalse);
      expect(sala.sync.error, DriveError.offline);
      expect(syncFiles(), hasLength(1), reason: 'no subió sin haber leído');
      expect(await minutes('a', '9'), 5);
      await sala.run();
      expect(await minutes('a', '7'), 40);
    });

    test('quitan el archivo de otro mientras se lee: se sigue sin él',
        () async {
      await cuarto.use();
      await source('b');
      await watch('b', '7', 40);
      await cuarto.run();
      await sala.use();
      await source('a');
      final id = fileOf('tv-cuarto').id;
      drive.failures.add((id, FakeGoogleDrive.apiError(404, 'notFound')));
      await sala.run();
      expect([for (final d in sala.sync.devices) d.id], ['tv-sala']);
    });
  });

  group('servicio', () {
    DriveService service(_Device d) => DriveService(auth: d.auth, sync: d.sync);

    test('quien la tenía encendida en la vista previa la conserva; el aviso '
        'desaparece', () async {
      sala.prefs = {'drive_sync_enabled': true, 'drive_preview': true};
      await sala.use();
      DriveService.debugInstance = service(sala);
      addTearDown(() => DriveService.debugInstance = null);
      await DriveService.startAutoBackup();
      addTearDown(sala.sync.stop);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('drive_preview'), isFalse);
      expect(await UserPreferences.getDriveSyncEnabled(), isTrue);
      // Sus demás ajustes no empiezan a viajar sin preguntarle.
      expect(await driveSyncSettingsBasic.read(), isTrue);
      expect(await driveSyncSettingsAsk.read(), isTrue);
      await prefs.setInt('seek_step_s', 20);
      await prefs.setString('locale', 'fr');
      await until(() => !sala.sync.isRunning);
      expect(await sala.sync.run(force: true), isTrue);
      final sent = (jsonDecode(utf8.decode(fileOf('tv-sala').bytes))
          as Map)['records']['settings'] as Map;
      expect(sent.keys, ['locale']);
      // Al arrancar otra vez no se repite la marca.
      await driveSyncSettingsAsk.remove();
      await DriveService.startAutoBackup();
      expect(await driveSyncSettingsAsk.read(), isFalse);
    });

    test('quien la enciende por primera vez no ve esa pregunta: comparte '
        'todos sus ajustes personales', () async {
      sala.prefs = {'drive_sync_enabled': true};
      await sala.use();
      DriveService.debugInstance = service(sala);
      addTearDown(() => DriveService.debugInstance = null);
      await DriveService.startAutoBackup();
      addTearDown(sala.sync.stop);
      expect(await driveSyncSettingsBasic.read(), isFalse);
      expect(await driveSyncSettingsAsk.read(), isFalse);
    });

    test('de fábrica está apagada, y arrancar no la enciende', () async {
      sala.prefs = {};
      await sala.use();
      expect(await UserPreferences.getDriveSyncEnabled(), isFalse);
      DriveService.debugInstance = service(sala);
      addTearDown(() => DriveService.debugInstance = null);
      await DriveService.startAutoBackup();
      drive.log.clear();
      expect(await sala.sync.run(force: true), isFalse);
      expect(drive.log, isEmpty);
    });

    test('la tele que ya tenía nombre para recibir envíos lo conserva',
        () async {
      await sala.use();
      await UserPreferences.setCastTvName('Salón de abajo');
      expect((await DriveDevice.current()).name, 'Salón de abajo');
      await DriveDevice.rename('Cocina');
      expect((await DriveDevice.current()).name, 'Cocina');
    });

    test('el QR de conectar lleva el código: se aprueba sin teclear',
        () async {
      await sala.use();
      final code = await sala.auth.requestDeviceCode();
      final qr = Uri.parse(code.qrUrl);
      expect('${qr.origin}${qr.path}', code.verificationUrl);
      expect(qr.queryParameters['user_code'], code.userCode);
    });

    test('poner nombre a este aparato lo guarda y lo publica', () async {
      await sala.use();
      final s = service(sala);
      await s.renameDevice('  Salón  ');
      expect((await DriveDevice.current()).name, 'Salón');
      await s.renameDevice('');
      expect((await DriveDevice.current()).name, await DriveDevice.model());
    });

    test('desvincular olvida el estado y los aparatos', () async {
      await sala.run();
      expect(await driveSyncState.read(), isNotEmpty);
      await sala.sync.forgetLocal();
      expect(await driveSyncState.read(), isEmpty);
      expect(sala.sync.devices, isEmpty);
      expect(sala.sync.lastAt, isNull);
    });
  });

  group('marcas de una fila del historial', () {
    late Map<String, List<HistoryMark>> store;
    late List<String> delivered;

    setUp(() {
      store = {};
      delivered = [];
      HistoryMarksSync.marks =
          () async => [...?store[_Device.on!.id]];
      HistoryMarksSync.onMarks = (marks) async {
        final mine = store.putIfAbsent(_Device.on!.id, () => []);
        for (final m in marks) {
          delivered.add('${_Device.on!.id}:${m.playlistId}/${m.streamId}'
              ':${m.marks}');
          mine
            ..removeWhere((o) =>
                o.playlistId == m.playlistId && o.streamId == m.streamId)
            ..add(m);
        }
      };
      addTearDown(() {
        HistoryMarksSync.marks = null;
        HistoryMarksSync.onMarks = null;
      });
    });

    /// Marca la fila tal como está ahora en el aparato en uso.
    Future<void> mark(String playlist, String id, Map<String, int> marks) async {
      final row = (await WatchHistoryService().getWatchHistory(playlist, id))!;
      store.putIfAbsent(_Device.on!.id, () => [])
        ..removeWhere((o) => o.playlistId == playlist && o.streamId == id)
        ..add((
          playlistId: playlist,
          streamId: id,
          at: row.lastWatched,
          marks: marks,
        ));
    }

    Future<DateTime?> seenAt(String playlist, String id) async =>
        (await WatchHistoryService().getWatchHistory(playlist, id))
            ?.lastWatched;

    Map<String, dynamic> published(String device, String collection) =>
        ((jsonDecode(utf8.decode(fileOf(device).bytes))
                as Map<String, dynamic>)['records']
            as Map<String, dynamic>)[collection] as Map<String, dynamic>? ??
        const {};

    test('una marca puesta a una fila ya compartida llega al otro aparato '
        'sin cambiar la fila ni su fecha', () async {
      await sala.use();
      await source('a');
      await watch('a', '7', 40);
      await sala.run();
      await cuarto.use();
      await source('b');
      await cuarto.run();
      expect(delivered, isEmpty);
      final before = jsonEncode(published('tv-sala', 'history'));

      later();
      await sala.use();
      final was = await seenAt('a', '7');
      await mark('a', '7', {'g': 1});
      await sala.run();
      expect(await seenAt('a', '7'), was);
      expect(jsonEncode(published('tv-sala', 'history')), before,
          reason: 'la fila se publica igual: la marca va aparte');
      expect(published('tv-sala', 'history_marks'), hasLength(1));

      later();
      await cuarto.use();
      final there = await seenAt('b', '7');
      await cuarto.run();
      expect(delivered, ['tv-cuarto:b/7:{g: 1}']);
      expect(store['tv-cuarto']!.single.at, there,
          reason: 'con la fecha de la fila de este aparato');
      expect(await seenAt('b', '7'), there);
      expect(await minutes('b', '7'), 40);

      // Estable: ni se vuelve a entregar ni los aparatos se corrigen.
      later();
      await sala.run();
      later();
      await cuarto.run();
      expect(delivered, hasLength(1));
      expect(await minutes('b', '7'), 40);
    });

    test('cambiar el valor de la marca se propaga aunque ni el punto ni la '
        'fecha de la fila cambien', () async {
      await sala.use();
      await source('a');
      await watch('a', '7', 40);
      await mark('a', '7', {'g': 1});
      await sala.run();
      await cuarto.use();
      await source('b');
      await cuarto.run();
      expect(delivered, ['tv-cuarto:b/7:{g: 1}']);

      later();
      await sala.use();
      await mark('a', '7', {'g': 2});
      await sala.run();
      later();
      await cuarto.run();
      expect(delivered.last, 'tv-cuarto:b/7:{g: 2}');
      expect(await minutes('b', '7'), 40);
    });

    test('una marca nueva sobre una fila vieja no pisa un avance posterior '
        'del otro aparato', () async {
      await sala.use();
      await source('a');
      await watch('a', '7', 10);
      await sala.run();
      await cuarto.use();
      await source('b');
      await cuarto.run();

      // El cuarto sigue viendo, sin marca, y lo sube.
      later();
      await watch('b', '7', 60);
      await cuarto.run();
      final advanced = await seenAt('b', '7');

      // El salón, sin haberlo visto aún, marca su fila vieja.
      later();
      await sala.use();
      await mark('a', '7', {'g': 1});
      await sala.run();
      expect(await minutes('a', '7'), 60, reason: 'el avance posterior gana');
      expect(published('tv-sala', 'history_marks'), isEmpty,
          reason: 'la marca era de la sesión anterior');

      later();
      await cuarto.run();
      expect(delivered, isEmpty);
      expect(await minutes('b', '7'), 60);
      expect(await seenAt('b', '7'), advanced);
    });

    test('una marca ya publicada de una sesión anterior no se entrega a '
        'quien siguió viendo después', () async {
      await sala.use();
      await source('a');
      await watch('a', '7', 10);
      await mark('a', '7', {'g': 1});
      await cuarto.use();
      await source('b');
      later();
      await watch('b', '7', 60);
      final advanced = await seenAt('b', '7');
      // El salón sube primero su fila vieja con la marca.
      await sala.run();
      expect(published('tv-sala', 'history_marks'), hasLength(1));

      await cuarto.run();
      expect(delivered, isEmpty);
      expect(await minutes('b', '7'), 60);
      expect(await seenAt('b', '7'), advanced);

      later();
      await sala.run();
      expect(await minutes('a', '7'), 60);
      expect(published('tv-sala', 'history_marks'), isEmpty);
      expect(delivered, isEmpty);
    });

    test('una marca mal formada se salta sin tumbar la pasada', () async {
      await sala.use();
      await source('a');
      await watch('a', '7', 40);
      await mark('a', '7', {'nombre demasiado largo y raro': 1});
      await sala.run();
      expect(published('tv-sala', 'history_marks'), isEmpty);
      expect(published('tv-sala', 'history'), hasLength(1));
    });
    Future<void> movie(_Device d, String list, String id, String name,
            {String category = '1'}) =>
        d.db.customStatement(
          'INSERT INTO vod_streams (stream_id, name, stream_icon, '
          'category_id, rating, rating5based, container_extension, '
          "playlist_id) VALUES (?, ?, '', ?, '0', 0, 'mp4', ?)",
          [id, name, category, list],
        );

    test('la marca de una fila que aquí es privada no sale, como su fila',
        () async {
      await sala.use();
      await source('a');
      await movie(sala, 'a', '1', 'Normal');
      await movie(sala, 'a', '2', 'Con PIN', category: '7');
      await UserPreferences.setLockedCategories(['7']);
      await watch('a', '1', 40);
      await watch('a', '2', 40);
      await mark('a', '1', {'g': 1});
      await mark('a', '2', {'g': 1});
      await sala.run();
      expect(published('tv-sala', 'history').keys.single, endsWith('|1'));
      expect(published('tv-sala', 'history_marks').keys.single, endsWith('|1'));
    });

    test('la marca de una fila que este aparato tiene retenida por privacidad '
        'no se repite en su archivo; cuando la fila entra, se entrega',
        () async {
      await sala.use();
      await source('a');
      await watch('a', '5', 40);
      await mark('a', '5', {'g': 1});
      await sala.run();
      await cuarto.use();
      await source('b');
      await UserPreferences.setHiddenCategories(['8']);
      await cuarto.run();
      expect(await minutes('b', '5'), isNull, reason: 'falla en cerrado');
      expect(published('tv-cuarto', 'history_marks'), isEmpty,
          reason: 'ni en la primera pasada');
      expect(utf8.decode(fileOf('tv-cuarto').bytes), isNot(contains('|5"')));
      later();
      await cuarto.run();
      expect(published('tv-cuarto', 'history_marks'), isEmpty);
      expect(delivered, isEmpty);
      // En la sala no se ha quitado nada.
      await sala.run();
      expect(published('tv-sala', 'history_marks'), hasLength(1));
      // Llega el catálogo al cuarto: era de una categoría abierta.
      await cuarto.use();
      await movie(cuarto, 'b', '5', 'Cinco');
      later(const Duration(minutes: 31));
      await cuarto.run();
      expect(await minutes('b', '5'), 40);
      expect(delivered, ['tv-cuarto:b/5:{g: 1}']);
      later();
      await cuarto.run();
      expect(published('tv-cuarto', 'history_marks'), hasLength(1),
          reason: 'ya la tiene puesta: ahora sí es suya');
    });

    test('una marca que lleva un mes esperando a su fila se descarta: no se '
        'publica ni en esa pasada, ni se entrega después', () async {
      await sala.use();
      await source('a');
      await watch('a', '5', 40);
      await mark('a', '5', {'g': 1});
      await sala.run();
      await cuarto.use();
      await source('b');
      await UserPreferences.setHiddenCategories(['8']);
      await cuarto.run();
      // A los 29 días sigue esperando.
      later(const Duration(days: 29));
      await cuarto.run();
      expect(published('tv-cuarto', 'history_marks'), isEmpty);
      // Pasado el mes se da por vista.
      later(const Duration(days: 2));
      await cuarto.run();
      expect(published('tv-cuarto', 'history_marks'), isEmpty,
          reason: 'tampoco en la pasada en que caduca');
      later();
      await cuarto.run();
      expect(published('tv-cuarto', 'history_marks'), isEmpty);
      await movie(cuarto, 'b', '5', 'Cinco');
      later(const Duration(minutes: 31));
      await cuarto.run();
      expect(delivered, isEmpty, reason: 'caducó');
      // La sala la conserva.
      await sala.run();
      expect(published('tv-sala', 'history_marks'), hasLength(1));
      expect(store['tv-sala'], hasLength(1));
    });

    test('las marcas no cuentan como títulos en «Mis aparatos»', () async {
      await sala.use();
      await source('a');
      await watch('a', '7', 40);
      await mark('a', '7', {'g': 1});
      await sala.run();
      expect(sala.sync.devices.single.items, 1);
      await cuarto.use();
      await source('b');
      await cuarto.run();
      later();
      await cuarto.run();
      expect(published('tv-cuarto', 'history_marks'), hasLength(1));
      expect({for (final d in cuarto.sync.devices) d.name: d.items},
          {'Tele del cuarto': 1, 'Tele del salón': 1});
    });
  });
}
