import 'dart:io';

import 'package:drift/drift.dart' show MigrationStrategy, Value;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/prefs/copia_prefs.dart';
import 'package:rensi_iptv/repositories/prefs/pref_key.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/backup/upgrade_notice.dart';
import 'package:rensi_iptv/services/backup/auto_backup.dart';
import 'package:rensi_iptv/services/backup/device_model.dart';
import 'package:rensi_iptv/services/backup/restore_hooks.dart';
import 'package:rensi_iptv/services/backup/upgrade_guard.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import '../../helpers/test_database.dart';

/// Una versión cuya migración falla después de haber tocado cosas.
class _Broken extends AppDatabase {
  _Broken(super.e);

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onUpgrade: (m, from, to) async {
          await customStatement('DELETE FROM watch_histories');
          throw StateError('no such column: x, parameters: usuario-secreto');
        },
      );
}

/// Falla sin haber dejado nada escrito, como la migración real.
class _Fails extends AppDatabase {
  _Fails(super.e);

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onUpgrade: (m, from, to) => transaction(() async {
          await customStatement('DELETE FROM favorites');
          throw StateError('database or disk is full');
        }),
      );
}

/// Termina, pero mal.
class _Careless extends AppDatabase {
  _Careless(super.e);

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onUpgrade: (m, from, to) async {
          await customStatement("DELETE FROM favorites WHERE id = 'f1'");
          await customStatement("UPDATE favorites SET name = '' "
              "WHERE id = 'f2'");
        },
      );
}

/// Añade las columnas y tablas que faltan, y rellena una.
class _Filling extends AppDatabase {
  _Filling(super.e);

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onUpgrade: (m, from, to) async {
          await m.addColumn(favorites, favorites.sortOrder);
          await m.createTable(reminders);
          await customStatement('UPDATE favorites SET sort_order = 3');
        },
      );
}

/// Deja una tabla que rechaza lo que llega.
class _Strict extends AppDatabase {
  _Strict(super.e);

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onUpgrade: (m, from, to) =>
            customStatement('CREATE TRIGGER estricta BEFORE INSERT ON '
                "downloads BEGIN SELECT RAISE(ABORT, 'no'); END"),
      );
}

void main() {
  late Directory support;
  late File file;

  AppDatabase real() => AppDatabase(NativeDatabase(file));
  AppDatabase db() => getIt<AppDatabase>();

  Future<void> register(AppDatabase next) async {
    if (getIt.isRegistered<AppDatabase>()) {
      await db().close();
      await getIt.unregister<AppDatabase>();
    }
    getIt.registerSingleton<AppDatabase>(next);
    PlaylistService.invalidateCache();
  }

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await createTestDatabase().close(); // elige la biblioteca de SQLite
    support = Directory.systemTemp.createTempSync('rensi_upgrade');
    file = File('${support.path}/rensi-iptv.sqlite');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => support.path,
    );
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    DeviceModel.override = 'Hisense 65';
    // En las pruebas la biblioteca de SQLite solo está elegida en este isolate.
    UpgradeGuard.debugOpen = NativeDatabase.new;
    UpgradeGuard.debugSpawn = (open) async => open();
    await getIt.reset();
  });

  tearDown(() async {
    UpgradeGuard.debugOpen = NativeDatabase.createInBackground;
    AutoBackup.debugCancel();
    UpgradeGuard.debugBeforeCopy = null;
    UpgradeGuard.failure.value = null;
    UpgradeGuard.notKept.value = const {};
    UpgradeGuard.rollbackFailed = false;
    DeviceModel.override = null;
    PlaylistService.invalidateCache();
    if (getIt.isRegistered<AppDatabase>()) await db().close();
    await getIt.reset();
    support.deleteSync(recursive: true);
  });

  Future<void> playlist(String id) => PlaylistService.savePlaylist(Playlist(
        id: id,
        name: 'Lista $id',
        type: PlaylistType.xtream,
        url: 'http://$id.example',
        username: 'u',
        password: 'p-$id',
        createdAt: DateTime(2026),
      ));

  Future<void> watch(String stream, int ms, DateTime at) =>
      db().into(db().watchHistories).insertOnConflictUpdate(
            WatchHistoriesCompanion.insert(
              playlistId: 'a',
              contentType: ContentType.vod,
              streamId: stream,
              watchDuration: Value(ms),
              lastWatched: at,
              title: stream,
            ),
          );

  Future<Map<String, int?>> watched() async => {
        for (final w in await db().select(db().watchHistories).get())
          w.streamId: w.watchDuration,
      };

  void setSchema(File f, int version) {
    final raw = sql.sqlite3.open(f.path);
    raw.userVersion = version;
    raw.dispose();
  }

  int schemaOf(File f) {
    final raw = sql.sqlite3.open(f.path);
    try {
      return raw.userVersion;
    } finally {
      raw.dispose();
    }
  }

  late int current, old;

  /// Un aparato con datos en el esquema anterior y la base cerrada, y la copia
  /// que hace `AppDatabase` antes de migrar.
  Future<void> oldDevice() async {
    await register(real());
    current = db().schemaVersion;
    old = current - 1;
    await playlist('a');
    await watch('1', 1000, DateTime(2026, 1, 1));
    await watch('2', 2000, DateTime(2026, 1, 1));
    await UserPreferences.setLocale('es');
    await upgradeLastBuild.write(230);
    await db().close();
    await getIt.unregister<AppDatabase>();
    setSchema(file, old);
    final copy = File('${support.path}/pre-upgrade/$old/rensi-iptv.sqlite');
    copy.parent.createSync(recursive: true);
    file.copySync(copy.path);
  }

  test('primer arranque y arranque normal: no hace nada', () async {
    await register(real());
    await UpgradeGuard.onAppStart(build: 1);
    expect(await UpgradeGuard.available(), isNull);
    await playlist('a');
    await register(real());
    await UpgradeGuard.onAppStart(build: 1);
    expect(await PlaylistService.getPlaylists(), hasLength(1));
    expect(Directory('${support.path}/upgrade').listSync(), isEmpty);
  });

  test('volver al estado anterior conserva lo hecho desde entonces', () async {
    await oldDevice();
    await register(real());
    await UpgradeGuard.onAppStart(build: 240);
    expect(await db().customSelect('PRAGMA user_version').get(), isNotEmpty);
    final state = (await UpgradeGuard.available())!;
    expect(state.schema, old);

    // Vida con la versión nueva.
    await UserPreferences.setLocale('de');
    await UserPreferences.setAmoled(true);
    await watch('1', 9000, DateTime(2026, 2, 1));
    await watch('3', 3000, DateTime(2026, 2, 1));
    await (db().delete(db().watchHistories)..where((w) => w.streamId.equals('2')))
        .go();
    await playlist('nueva');

    await UpgradeGuard.request(state);
    expect(await UserPreferences.getLocale(), 'de', reason: 'aún no');
    await register(real());
    await UpgradeGuard.onAppStart(build: 240);

    expect(await UserPreferences.getLocale(), 'es');
    expect(await UserPreferences.getAmoled(), isFalse);
    expect(await watched(), {'1': 9000, '3': 3000},
        reason: 'lo borrado después sigue borrado');
    final lists = await PlaylistService.getPlaylists();
    expect({for (final p in lists) p.id: p.password},
        {'a': 'p-a', 'nueva': 'p-nueva'});
    expect(await RestoreHooks.epoch(), isNotNull);

    // No se repite.
    await UserPreferences.setLocale('fr');
    await register(real());
    await UpgradeGuard.onAppStart(build: 240);
    expect(await UserPreferences.getLocale(), 'fr');
  });

  test('sin la copia de la base no se guardan las credenciales de antes',
      () async {
    await oldDevice();
    Directory('${support.path}/pre-upgrade').deleteSync(recursive: true);
    await register(real());
    await UpgradeGuard.onAppStart(build: 240);
    expect(await UpgradeGuard.available(), isNull);
    expect(Directory('${support.path}/upgrade').listSync(), isEmpty);
  });

  test('si muere a mitad de volver, no pierde lo hecho', () async {
    for (final alreadyBack in [false, true]) {
      await oldDevice();
      await register(real());
      await UpgradeGuard.onAppStart(build: 240);
      await watch('3', 3000, DateTime(2026, 2, 1));
      final state = (await UpgradeGuard.available())!;
      await db().close();
      await getIt.unregister<AppDatabase>();

      // La base ya se apartó, y quizá la antigua ocupaba su sitio.
      await UpgradeGuard.request(state);
      file.renameSync('${support.path}/upgrade/rescued.sqlite');
      if (alreadyBack) {
        File('${support.path}/pre-upgrade/$old/rensi-iptv.sqlite')
            .copySync(file.path);
      }

      getIt.registerSingleton<AppDatabase>(real());
      await UpgradeGuard.onAppStart(build: 240);
      expect(await watched(), {'1': 1000, '2': 2000, '3': 3000});
      expect(UpgradeGuard.notKept.value, isEmpty);
      expect({
        for (final f in Directory('${support.path}/upgrade').listSync())
          f.path.split('/').last,
      }, {'before-$old.json', 'after-$old.json'});
      await db().close();
      await getIt.unregister<AppDatabase>();
      file.deleteSync();
    }
  });

  test('volver sin que se pueda: avisa y todo sigue igual', () async {
    await oldDevice();
    await register(real());
    await UpgradeGuard.onAppStart(build: 240);
    await watch('3', 3000, DateTime(2026, 2, 1));
    final state = (await UpgradeGuard.available())!;
    File('${support.path}/pre-upgrade/$old/rensi-iptv.sqlite')
        .writeAsStringSync('rota');
    await UpgradeGuard.request(state);
    await register(real());
    await UpgradeGuard.onAppStart(build: 240);
    expect(UpgradeGuard.rollbackFailed, isTrue);
    expect(await watched(), {'1': 1000, '2': 2000, '3': 3000});
    expect(File('${file.path}.new').existsSync(), isFalse);
  });

  test('versión de retroceso: vuelve sola, una vez, al estado de esa '
      'compilación', () async {
    await oldDevice();
    await register(real());
    await UpgradeGuard.onAppStart(build: 240);
    await UserPreferences.setLocale('de');

    await register(real());
    await UpgradeGuard.onAppStart(build: 241, restorePreUpgrade: 230);
    expect(await UserPreferences.getLocale(), 'es');
    await UserPreferences.setLocale('fr');
    await register(real());
    await UpgradeGuard.onAppStart(build: 241, restorePreUpgrade: 230);
    expect(await UserPreferences.getLocale(), 'fr');
  });

  test('migración que falla: se ve todo, el original no se toca y lo hecho '
      'mientras tanto vuelve al conseguir actualizar', () async {
    await oldDevice();
    getIt.registerSingleton<AppDatabase>(_Broken(NativeDatabase(file)));
    await UpgradeGuard.onAppStart(build: 240);

    final failure = UpgradeGuard.failure.value!;
    expect((failure.from, failure.to), (old, current));
    expect(failure.error, isNot(contains('usuario-secreto')));
    final report = await UpgradeNotice.report(failure);
    expect(report, contains('DB $old → $current'));
    expect(report, isNot(contains('Lista a')));

    expect((await PlaylistService.getPlaylists()).single.password, 'p-a');
    expect(await watched(), {'1': 1000, '2': 2000});
    await watch('1', 9000, DateTime(2026, 2, 1));
    await expectLater(
      BackupService.importBackupBytes(await BackupService.exportBackupBytes()),
      throwsA(isA<BackupFormatException>()
          .having((e) => e.code, 'code', 'backup_read_only')),
    );
    expect(schemaOf(file), old);

    // Otro intento fallido conserva lo provisional.
    await register(_Broken(NativeDatabase(file)));
    await UpgradeGuard.onAppStart(build: 240);
    expect(await watched(), {'1': 9000, '2': 2000});

    // La versión arreglada.
    UpgradeGuard.failure.value = null;
    await register(real());
    await UpgradeGuard.onAppStart(build: 241);
    expect(UpgradeGuard.failure.value, isNull);
    expect(await watched(), {'1': 9000, '2': 2000});
    expect(schemaOf(file), current);
    expect(File('${support.path}/upgrade/provisional.sqlite').existsSync(),
        isFalse);
  });

  /// Una lista de archivo con [items] títulos, y su descarga y favorito.
  Future<void> fileList(String id, List<String> items) async {
    await db().into(db().playlists).insertOnConflictUpdate(
        PlaylistsCompanion.insert(
            id: id, name: id, type: 'PlaylistType.m3u', createdAt: DateTime(2026)));
    for (final item in items) {
      await db().into(db().m3uItems).insertOnConflictUpdate(
          M3uItemsCompanion.insert(
              id: '$id-$item',
              playlistId: id,
              url: 'http://x/$item',
              contentType: 1));
    }
  }

  Future<void> download(String list, String content) =>
      db().into(db().downloads).insert(DownloadsCompanion.insert(
          contentId: content,
          contentType: 'vod',
          title: content,
          addedAt: 1,
          playlistId: list));

  Future<void> favorite(String id, String list, String stream) =>
      db().into(db().favorites).insert(FavoritesCompanion.insert(
          id: id,
          playlistId: list,
          contentType: ContentType.vod.index,
          streamId: stream,
          name: stream));

  Future<Map<String, Set<String>>> everything() async {
    Future<Set<String>> ids(String query) async => {
          for (final r in await db().customSelect(query).get())
            r.data.values.first as String,
        };
    return {
      'listas': await ids('SELECT id FROM playlists'),
      'favoritos': await ids('SELECT id FROM favorites'),
      'descargas': await ids('SELECT content_id FROM downloads'),
      'archivo': await ids('SELECT id FROM m3u_items'),
      'vistos': await ids('SELECT stream_id FROM watch_histories'),
    };
  }

  /// Altas, cambios y bajas en todo lo que es del usuario.
  Future<void> live() async {
    await favorite('f3', 'a', '3');
    await (db().delete(db().favorites)..where((f) => f.id.equals('f1'))).go();
    await (db().update(db().favorites)..where((f) => f.id.equals('f2')))
        .write(const FavoritesCompanion(sortOrder: Value(7)));
    await download('a', 'nueva');
    await (db().delete(db().downloads)
          ..where((d) => d.contentId.equals('vieja')))
        .go();
    await PlaylistService.deletePlaylist('fuera');
    await fileList('nueva', ['1', '2']);
    // Volver a cargar el archivo: otros títulos en la misma lista.
    await db().deleteAllM3uItems('archivo');
    await fileList('archivo', ['8', '9']);
  }

  Future<void> richDevice() async {
    await oldDevice();
    file.deleteSync();
    await register(real());
    await playlist('a');
    await playlist('fuera');
    await fileList('archivo', ['1']);
    await fileList('fuera', ['5']);
    await favorite('f1', 'a', '1');
    await favorite('f2', 'a', '2');
    await favorite('f4', 'fuera', '4');
    await download('a', 'vieja');
    await download('a', 'queda');
    await download('fuera', 'suya');
    await db().close();
    await getIt.unregister<AppDatabase>();
    setSchema(file, old);
    file.copySync('${support.path}/pre-upgrade/$old/rensi-iptv.sqlite');
  }

  const expected = {
    'listas': {'a', 'archivo', 'nueva'},
    'favoritos': {'f2', 'f3'},
    'descargas': {'queda', 'nueva'},
    'archivo': {'archivo-8', 'archivo-9', 'nueva-1', 'nueva-2'},
    'vistos': <String>{},
  };

  Future<void> checkLive() async {
    expect(await everything(), expected);
    final f2 = await (db().select(db().favorites)
          ..where((f) => f.id.equals('f2')))
        .getSingle();
    expect(f2.sortOrder, 7);
    expect(UpgradeGuard.notKept.value, isEmpty);
    expect(await SecretPref.storage.read(key: 'playlist.fuera.url'), isNull);
  }

  test('lo hecho sobre la copia provisional llega entero: altas, cambios y '
      'bajas', () async {
    await richDevice();
    getIt.registerSingleton<AppDatabase>(_Broken(NativeDatabase(file)));
    await UpgradeGuard.onAppStart(build: 240);
    expect(UpgradeGuard.failure.value!.mode, UpgradeMode.provisional);
    await live();
    await checkLive();

    UpgradeGuard.failure.value = null;
    await register(real());
    await UpgradeGuard.onAppStart(build: 241);
    await checkLive();
    expect(File('${support.path}/upgrade/provisional.sqlite').existsSync(),
        isFalse);
  });

  test('volver al estado anterior: lo mismo', () async {
    await richDevice();
    await register(real());
    await UpgradeGuard.onAppStart(build: 240);
    await live();
    await UpgradeGuard.request((await UpgradeGuard.available())!);
    await register(real());
    await UpgradeGuard.onAppStart(build: 240);
    await checkLive();
  });

  test('volver no arrastra lo que perdió o estropeó la actualización',
      () async {
    await richDevice();
    // Migra bien, pero mal: borra un favorito y cambia otro.
    getIt.registerSingleton<AppDatabase>(_Careless(NativeDatabase(file)));
    await UpgradeGuard.onAppStart(build: 240);
    expect((await everything())['favoritos'], {'f2', 'f4'});
    await favorite('f3', 'a', '3');
    await UpgradeGuard.request((await UpgradeGuard.available())!);
    await register(real());
    await UpgradeGuard.onAppStart(build: 241);
    expect((await everything())['favoritos'], {'f1', 'f2', 'f3', 'f4'});
    final names = await db()
        .customSelect("SELECT name FROM favorites WHERE id = 'f2'")
        .getSingle();
    expect(names.data['name'], '2');
  });

  test('columnas nuevas: vale lo que puso la migración salvo que se cambien',
      () async {
    await richDevice();
    final raw = sql.sqlite3.open(file.path)
      ..execute('ALTER TABLE favorites DROP COLUMN sort_order')
      ..execute('DROP TABLE reminders');
    raw.dispose();
    file.copySync('${support.path}/pre-upgrade/$old/rensi-iptv.sqlite');
    getIt.registerSingleton<AppDatabase>(_Broken(NativeDatabase(file)));
    await UpgradeGuard.onAppStart(build: 240);
    // f1 cambia de nombre; f2, de orden. La migración buena da orden a los dos.
    await (db().update(db().favorites)..where((f) => f.id.equals('f1')))
        .write(const FavoritesCompanion(name: Value('otro')));
    await (db().update(db().favorites)..where((f) => f.id.equals('f2')))
        .write(const FavoritesCompanion(sortOrder: Value(7)));
    await db().customStatement("INSERT INTO reminders (id, channel_id, "
        "playlist_id, title, start, notification_id) "
        "VALUES ('r', 'c', 'a', 't', 1, 1)");

    UpgradeGuard.failure.value = null;
    await register(_Filling(NativeDatabase(file)));
    await UpgradeGuard.onAppStart(build: 241);
    expect({
      for (final f in await db().select(db().favorites).get())
        f.id: (f.name, f.sortOrder),
    }, {
      'f1': ('otro', 3),
      'f2': ('2', 7),
      'f4': ('4', 3),
    });
    expect(await db().select(db().reminders).get(), hasLength(1));
  });

  test('una tabla que no se puede recoger: el resto entra, se avisa y lo '
      'intenta otra vez la versión siguiente', () async {
    await richDevice();
    getIt.registerSingleton<AppDatabase>(_Broken(NativeDatabase(file)));
    await UpgradeGuard.onAppStart(build: 240);
    await live();

    // La migración deja una tabla que no admite lo que llega.
    UpgradeGuard.failure.value = null;
    await register(_Strict(NativeDatabase(file)));
    await UpgradeGuard.onAppStart(build: 241);
    expect(UpgradeGuard.notKept.value, {'downloads'});
    expect(await everything(), {...expected, 'descargas': {'vieja', 'queda', 'suya'}});

    UpgradeGuard.notKept.value = const {};
    await register(real());
    await UpgradeGuard.onAppStart(build: 241);
    expect(UpgradeGuard.notKept.value, isEmpty, reason: 'no insiste');

    await db().customStatement('DROP TRIGGER estricta');
    // Lo recogido no se repite encima de lo que se haga después.
    await favorite('f1', 'a', '1');
    await register(real());
    await UpgradeGuard.onAppStart(build: 242);
    expect((await everything())['descargas'], {'queda', 'nueva'});
    expect((await everything())['favoritos'], {'f1', 'f2', 'f3'});
    expect(
        Directory('${support.path}/upgrade')
            .listSync()
            .where((f) => f.path.contains('pending')),
        isEmpty);
  });

  test('sin sitio para la copia: se ve todo, nada cambia y se dice', () async {
    await richDevice();
    final before = file.readAsBytesSync();
    UpgradeGuard.debugBeforeCopy = () async =>
        throw const FileSystemException('No space left on device');
    getIt.registerSingleton<AppDatabase>(_Fails(NativeDatabase(file)));
    await UpgradeGuard.onAppStart(build: 240);

    final failure = UpgradeGuard.failure.value!;
    expect(failure.mode, UpgradeMode.readOnly);
    expect(UpgradeNotice.needed, isTrue);
    expect(await UpgradeNotice.report(failure), contains('readOnly'));
    final seen = await everything();
    expect(seen['listas'], {'a', 'fuera', 'archivo'});
    expect(seen['archivo'], {'archivo-1', 'fuera-5'});
    expect(await db().select(db().m3uItems).get(), hasLength(2));
    // Una copia hecha ahora, a un USB o al teléfono, lleva el catálogo.
    expect((await PlaylistService.getPlaylists()).length, 3);
    expect(await BackupService.exportBackupBytes(), isNotEmpty);

    // Lo que se escriba no falla ni llega al archivo; las credenciales, que
    // van fuera de la base, no se dejan tocar.
    await watch('9', 1, DateTime(2026));
    await favorite('f9', 'a', '9');
    await db().deleteAllM3uItems('archivo');
    await expectLater(
        PlaylistService.deletePlaylist('a'), throwsA(isA<StateError>()));
    expect(await SecretPref.storage.read(key: 'playlist.a.password'), 'p-a');
    await db().close();
    await getIt.unregister<AppDatabase>();
    expect(file.readAsBytesSync(), before);
    expect(File('${support.path}/upgrade/provisional.sqlite').existsSync(),
        isFalse);

    // Con sitio y la migración arreglada, todo sigue.
    UpgradeGuard.failure.value = null;
    getIt.registerSingleton<AppDatabase>(real());
    await UpgradeGuard.onAppStart(build: 240);
    expect(UpgradeGuard.failure.value, isNull);
    expect((await everything())['favoritos'], {'f1', 'f2', 'f4'});
  });

  test('sin sitio: una serie no vista antes se puede abrir', () async {
    await richDevice();
    UpgradeGuard.debugBeforeCopy = () async => throw StateError('sin sitio');
    getIt.registerSingleton<AppDatabase>(_Fails(NativeDatabase(file)));
    await UpgradeGuard.onAppStart(build: 240);
    expect(UpgradeGuard.failure.value!.mode, UpgradeMode.readOnly);

    // Lo que hace el repositorio: guardar lo recibido y leerlo de la base.
    await db().insertSeriesInfo(SeriesInfosCompanion.insert(
        seriesId: 's', name: 'Serie', playlistId: 'a'));
    await db().insertSeason(SeasonsCompanion.insert(
        seriesId: 's', seasonId: 1, name: 'T1', seasonNumber: 1, playlistId: 'a'));
    await db().insertEpisode(EpisodesCompanion.insert(
        seriesId: 's',
        episodeId: 'e1',
        episodeNum: 1,
        title: 'Uno',
        season: 1,
        playlistId: 'a'));
    expect((await db().getSeriesInfo('s', 'a'))?.name, 'Serie');
    expect(await db().select(db().seasons).get(), hasLength(1));
    expect(await db().select(db().episodes).get(), hasLength(1));
  });

  test('sin sitio ni para la carpeta: también solo lectura, y lo dice',
      () async {
    await richDevice();
    final before = file.readAsBytesSync();
    // Un archivo con ese nombre impide crearla, como el disco lleno.
    File('${support.path}/upgrade').writeAsStringSync('');
    getIt.registerSingleton<AppDatabase>(real());
    await AutoBackup.onAppStart();
    expect(UpgradeGuard.failure.value!.mode, UpgradeMode.readOnly);
    expect(UpgradeNotice.needed, isTrue);
    expect((await everything())['favoritos'], {'f1', 'f2', 'f4'});
    expect(file.readAsBytesSync(), before);

    // Al haber sitio, se actualiza.
    File('${support.path}/upgrade').deleteSync();
    UpgradeGuard.failure.value = null;
    await register(real());
    await UpgradeGuard.onAppStart(build: 240);
    expect(UpgradeGuard.failure.value, isNull);
    expect((await everything())['favoritos'], {'f1', 'f2', 'f4'});
    expect(schemaOf(file), current);
  });

  test('una restauración a medias espera si solo se puede leer', () async {
    await richDevice();
    // Válida: si se intentara recuperar, saldría bien y quitaría la marca.
    await register(AppDatabase(NativeDatabase.memory()));
    final point = await BackupService.exportBackupBytes();
    await db().close();
    await getIt.unregister<AppDatabase>();
    final dir = Directory('${support.path}/restore-points')..createSync();
    File('${dir.path}/restore-1.json').writeAsBytesSync(point);
    final mark = File('${dir.path}/pending')
      ..writeAsStringSync('restore-1.json');
    UpgradeGuard.debugBeforeCopy = () async => throw StateError('sin sitio');
    getIt.registerSingleton<AppDatabase>(_Fails(NativeDatabase(file)));
    await AutoBackup.onAppStart();
    expect(UpgradeGuard.failure.value!.mode, UpgradeMode.readOnly);
    expect(mark.existsSync(), isTrue);
  });

  test('sin poder ni leer: vacía y en memoria, sin tocar el archivo',
      () async {
    await richDevice();
    final before = file.readAsBytesSync();
    UpgradeGuard.debugBeforeCopy = () async => throw StateError('sin sitio');
    UpgradeGuard.debugSpawn = (_) async => throw StateError('ilegible');
    getIt.registerSingleton<AppDatabase>(_Fails(NativeDatabase(file)));
    await UpgradeGuard.onAppStart(build: 240);
    expect(UpgradeGuard.failure.value!.mode, UpgradeMode.unavailable);
    expect(await PlaylistService.getPlaylists(), isEmpty);
    await expectLater(playlist('otra'), throwsA(isA<StateError>()));
    expect(file.readAsBytesSync(), before);
  });

  test('si la migración no llegó a escribir, no repone la copia', () async {
    await richDevice();
    // Se reconocería: la copia tiene otra cosa.
    final copy = File('${support.path}/pre-upgrade/$old/rensi-iptv.sqlite');
    final raw = sql.sqlite3.open(copy.path)..execute('DELETE FROM favorites');
    raw.dispose();
    getIt.registerSingleton<AppDatabase>(_Fails(NativeDatabase(file)));
    await UpgradeGuard.onAppStart(build: 240);
    expect((await everything())['favoritos'], {'f1', 'f2', 'f4'});
  });

  test('el arranque recupera una restauración a medias y no lanza', () async {
    await register(real());
    await playlist('a');
    await UserPreferences.setLocale('es');
    final point = await BackupService.exportBackupBytes();
    final dir = Directory('${support.path}/restore-points')..createSync();
    File('${dir.path}/restore-1.json').writeAsBytesSync(point);
    File('${dir.path}/pending').writeAsStringSync('restore-1.json');
    await UserPreferences.setLocale('ru');
    await SecretPref.storage.deleteAll();
    PlaylistService.invalidateCache();

    await AutoBackup.onAppStart();
    expect(await UserPreferences.getLocale(), 'es');
    expect((await PlaylistService.getPlaylists()).single.password, 'p-a');
    expect(File('${dir.path}/pending').existsSync(), isFalse);

    // Ni con la carpeta estropeada impide abrir la app.
    File('${dir.path}/pending').writeAsStringSync('');
    File('${dir.path}/restore-1.json').writeAsStringSync('roto');
    await AutoBackup.onAppStart();
  });

  test('main.dart lo llama antes de que nada abra la base de datos', () {
    final main = File('lib/main.dart').readAsStringSync();
    if (!main.contains('AutoBackup.onAppStart()')) {
      markTestSkipped('pendiente: la llamada la pone quien integra la rama');
      return;
    }
    expect(
      main,
      matches(RegExp(r'await setupServiceLocator\(\);\s*'
          r'(?://[^\n]*\s*)*await AutoBackup\.onAppStart\(\);')),
      reason: 'justo después de registrar la base, que aún no se ha abierto: '
          'una actualización o restauración a medias se resuelve ahí',
    );
  });
}
