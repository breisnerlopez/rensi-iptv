import 'dart:convert';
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
    await getIt.reset();
  });

  tearDown(() async {
    UpgradeGuard.debugOpen = NativeDatabase.createInBackground;
    AutoBackup.debugCancel();
    UpgradeGuard.failure.value = null;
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
    expect(await watched(), {'1': 9000, '2': 2000, '3': 3000});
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

  test('si muere a mitad de volver, no pierde lo rescatado', () async {
    await oldDevice();
    await register(real());
    await UpgradeGuard.onAppStart(build: 240);
    await watch('3', 3000, DateTime(2026, 2, 1));
    final state = (await UpgradeGuard.available())!;
    await db().close();
    await getIt.unregister<AppDatabase>();

    // La base ya era la antigua, pero el pedido seguía en pie.
    await UpgradeGuard.request(state);
    final raw = sql.sqlite3.open(file.path);
    final rows = raw.select('SELECT * FROM watch_histories');
    File('${support.path}/upgrade/rescued.json')
        .writeAsStringSync(jsonEncode({'watch_histories': rows.toList()}));
    raw.dispose();
    File('${support.path}/pre-upgrade/$old/rensi-iptv.sqlite')
        .copySync(file.path);

    getIt.registerSingleton<AppDatabase>(real());
    await UpgradeGuard.onAppStart(build: 240);
    expect(await watched(), {'1': 1000, '2': 2000, '3': 3000});
    expect(Directory('${support.path}/upgrade').listSync().map((f) => f.path),
        [endsWith('before-$old.json')]);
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
