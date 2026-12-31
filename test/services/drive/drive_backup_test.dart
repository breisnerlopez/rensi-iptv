import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/backup/backup_format.dart';
import 'package:rensi_iptv/services/backup_service.dart'
    hide BackupFormatException;
import 'package:rensi_iptv/services/drive/drive_auth.dart';
import 'package:rensi_iptv/services/drive/drive_backup.dart';
import 'package:rensi_iptv/services/drive/drive_backup_scheduler.dart';
import 'package:rensi_iptv/services/drive/drive_client.dart';
import 'package:rensi_iptv/services/drive/drive_device.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_library.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';

import '../../helpers/test_database.dart';
import 'drive_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeGoogleDrive drive;
  late DriveAuth auth;
  late AppDatabase db;
  late DateTime clock;
  var device = const DriveDevice(id: 'tv-1', name: 'Hisense 65');

  DriveBackup backup() => DriveBackup(
        auth: auth,
        device: () async => device,
        retryDelay: Duration.zero,
      );

  Future<void> freshInstall() async {
    PlaylistService.invalidateCache();
    await GetIt.instance.reset();
    db = createTestDatabase();
    GetIt.instance.registerSingleton<AppDatabase>(db);
    addTearDown(db.close);
  }

  Future<void> seed([String id = 'p1']) => PlaylistService.savePlaylist(
        Playlist(
          id: id,
          name: 'Casa',
          type: PlaylistType.xtream,
          url: 'http://panel.example.org',
          username: 'u',
          password: 'clave-secreta',
          createdAt: DateTime(2026),
        ),
      );

  setUp(() async {
    resetDriveStorage();
    clock = DateTime(2026, 5, 1, 21, 14);
    drive = FakeGoogleDrive()..now = () => clock;
    auth = fakeAuth(drive);
    device = const DriveDevice(id: 'tv-1', name: 'Hisense 65');
    await freshInstall();
    await connect(drive, auth, DriveGrant.backup);
  });

  test('ida y vuelta: copiar, instalar de cero, restaurar', () async {
    await seed();
    await UserPreferences.setVideoFit('cover');
    await WatchHistoryService().saveWatchHistory(WatchHistory(
      playlistId: 'p1',
      contentType: ContentType.vod,
      streamId: '9',
      watchDuration: const Duration(minutes: 40),
      totalDuration: const Duration(minutes: 100),
      lastWatched: DateTime(2026, 4, 30),
      title: 'Película',
    ));
    final made = await backup().backupNow();
    expect(made.file.name, 'rensi-backup-hisense-65-2026-05-01-2114.json');
    expect(made.encrypted, isFalse);

    resetDriveStorage();
    await freshInstall();
    auth = fakeAuth(drive);
    await connect(drive, auth, DriveGrant.backup);

    final b = backup();
    final entry = (await b.list()).single;
    expect(entry.deviceName, 'Hisense 65');
    expect(entry.playlists, 1);
    expect(entry.history, 1);
    final result = await BackupService.importBackupBytes(
        await b.download(entry),
        withoutUndo: true);
    expect(result.created, 1);
    expect((await PlaylistService.getPlaylistById('p1'))!.password,
        'clave-secreta');
    expect(await UserPreferences.getVideoFit(), 'cover');
    expect(
      (await WatchHistoryService().getWatchHistory('p1', '9'))!.watchDuration,
      const Duration(minutes: 40),
    );
  });

  test('cifrada: en Drive no se lee nada y exige su contraseña', () async {
    await seed();
    await auth.store.writePassphrase('correcta');
    final b = backup();
    final entry = await b.backupNow();
    expect(entry.encrypted, isTrue);
    final stored = drive.files[entry.id]!.bytes;
    expect(latin1.decode(stored), isNot(contains('clave-secreta')));
    final bytes = await b.download(entry);
    await expectLater(
      BackupService.importBackupBytes(bytes, passphrase: 'otra'),
      throwsA(isA<BackupFormatException>()
          .having((e) => e.code, 'code', 'backup_passphrase_invalid')),
    );
    expect(
        (await BackupService.importBackupBytes(bytes, passphrase: 'correcta', withoutUndo: true))
            .updated,
        1);
    expect((entry.playlists, entry.history), (1, 0));
  });

  test('el permiso de Drive no viaja dentro de la copia', () async {
    await seed();
    final entry = await backup().backupNow();
    // El contenido va comprimido: se mira lo que de verdad lleva dentro.
    Future<String> inside(List<int> bytes) async => jsonEncode(
        (await BackupCodec.decode(Uint8List.fromList(bytes))).payload);
    final refresh = (await auth.tokens(DriveGrant.backup))!.refreshToken;
    final text = await inside(drive.files[entry.id]!.bytes);
    expect(text, contains('clave-secreta'));
    expect(text, isNot(contains(refresh)));
    for (final k in [
      'drive_backup_state',
      'drive_sync_enabled',
      'drive.backup.passphrase',
    ]) {
      expect(text, isNot(contains(k)));
    }
    // En un archivo (o hacia la TV) sí viaja: es una cuenta del usuario.
    expect(await inside(await BackupService.exportBackupBytes()),
        contains(refresh));
  });

  test('del teléfono a la TV: enviar la configuración lleva el permiso',
      () async {
    // Lo que hace «Enviar mi configuración a la TV»: una copia completa por el
    // canal cifrado de casting.
    await seed();
    await connect(drive, auth, DriveGrant.library);
    await UserPreferences.setDriveFolders('[{"id":"cine","name":"Cine"}]');
    final sent = await BackupService.exportBytes();

    resetDriveStorage();
    await freshInstall();
    final tv = DriveService(
      auth: fakeAuth(drive),
      library: DriveLibrary(
          auth: fakeAuth(drive), store: _NoIndex(), retryDelay: Duration.zero),
    );
    addTearDown(tv.dispose);
    await tv.refresh();
    expect(tv.isConnected, isFalse);
    final ready = Completer<void>();
    tv.addListener(() {
      if (tv.libraryConnected && !ready.isCompleted) ready.complete();
    });
    await BackupService.importBackupBytes(sent, withoutUndo: true);
    await ready.future.timeout(const Duration(seconds: 5));
    expect(tv.backupConnected, isTrue);
    expect(tv.library.folders.single.id, 'cine');
    // Y funciona, también al renovarse, sin que el teléfono pierda el suyo.
    clock = clock.add(const Duration(hours: 2));
    final client = DriveClient(
        auth: tv.auth, grant: DriveGrant.library, retryDelay: Duration.zero);
    expect((await client.about()).account, drive.account);
    clock = clock.add(const Duration(hours: 2));
    expect(await auth.accessToken(DriveGrant.library), isNotEmpty);
  });

  test('conserva 10 por aparato y no toca las de otros', () async {
    await seed();
    device = const DriveDevice(id: 'movil', name: 'Pixel');
    final other = await backup().backupNow();
    device = const DriveDevice(id: 'tv-1', name: 'Hisense 65');
    for (var i = 0; i < 13; i++) {
      clock = clock.add(const Duration(days: 1));
      await backup().backupNow();
    }
    final all = await backup().list();
    expect(all.where((b) => b.deviceId == 'tv-1'), hasLength(10));
    expect(all.map((b) => b.id), contains(other.id));
    // La más reciente primero, y es la que se acaba de hacer.
    expect(all.first.date.toLocal().day, clock.day);
    // Una sola carpeta «Rensi IPTV».
    expect(drive.files.values.where((f) => f.mimeType == folderMime),
        hasLength(1));
  });

  test('sin espacio: motivo propio, y la última buena sigue visible',
      () async {
    await seed();
    await backup().backupNow();
    final good = (await backup().state()).lastAt;
    drive.failures.add((
      '/upload/',
      FakeGoogleDrive.apiError(403, 'storageQuotaExceeded'),
    ));
    clock = clock.add(const Duration(days: 1));
    await expectLater(
      backup().backupNow(),
      throwsA(isA<DriveException>()
          .having((e) => e.error, 'error', DriveError.storageFull)),
    );
    final s = await backup().state();
    expect(s.lastAt, good);
    expect(s.lastError, DriveError.storageFull);
  });

  test('una copia dañada en el camino no se restaura', () async {
    await seed();
    drive.add(FakeFile(
      id: 'rota',
      name: 'rensi-backup-x.json',
      bytes: utf8.encode('{}'),
      md5: '0' * 32,
      appCreated: true,
      properties: const {'rensi_kind': 'backup'},
    ));
    final entry = (await backup().list()).single;
    await expectLater(
        backup().download(entry), throwsA(isA<DriveException>()));
  });

  group('copia automática', () {
    late DriveBackupScheduler scheduler;
    var busy = false;
    setUp(() {
      busy = false;
      scheduler = DriveBackupScheduler(backup: backup(), isBusy: () => busy);
    });
    int copies() =>
        drive.files.values.where((f) => f.mimeType != folderMime).length;

    test('una app vacía no sube copias', () async {
      for (var i = 0; i < 5; i++) {
        clock = clock.add(const Duration(minutes: 11));
        expect(await scheduler.check(), isFalse);
      }
    });

    test('diez minutos después del ÚLTIMO cambio', () async {
      await seed();
      expect(await scheduler.check(), isFalse);
      clock = clock.add(const Duration(minutes: 9));
      await UserPreferences.setVideoFit('cover');
      expect(await scheduler.check(), isFalse);
      clock = clock.add(const Duration(minutes: 9));
      expect(await scheduler.check(), isFalse);
      clock = clock.add(const Duration(minutes: 1));
      expect(await scheduler.check(), isTrue);
      clock = clock.add(const Duration(hours: 5));
      expect(await scheduler.check(), isFalse, reason: 'nada cambió');
      expect(copies(), 1);
    });

    test('cada semana aunque nada cambie; lo volátil no cuenta', () async {
      await seed();
      await backup().backupNow();
      await UserPreferences.setLastPlaylist('p1');
      await UserPreferences.setVolume(33);
      clock = clock.add(const Duration(days: 6));
      expect(await scheduler.check(), isFalse);
      clock = clock.add(const Duration(days: 1));
      expect(await scheduler.check(), isTrue);
    });

    test('no copia viendo un vídeo, apagada ni desconectada', () async {
      await seed();
      await scheduler.check();
      clock = clock.add(const Duration(minutes: 20));
      busy = true;
      expect(await scheduler.check(), isFalse);
      busy = false;
      await UserPreferences.setDriveBackupAuto(false);
      expect(await scheduler.check(), isFalse);
      await UserPreferences.setDriveBackupAuto(true);
      await auth.disconnect(DriveGrant.backup);
      expect(await scheduler.check(), isFalse);
      expect(copies(), 0);
    });

    test('un fallo es silencioso, queda anotado y se espacia', () async {
      await seed();
      await scheduler.check();
      clock = clock.add(const Duration(minutes: 10));
      drive.failures.add((
        '/upload/',
        FakeGoogleDrive.apiError(403, 'storageQuotaExceeded'),
      ));
      expect(await scheduler.check(), isFalse);
      expect((await backup().state()).lastError, DriveError.storageFull);
      clock = clock.add(const Duration(minutes: 10));
      expect(await scheduler.check(), isFalse);
      clock = clock.add(const Duration(hours: 1));
      expect(await scheduler.check(), isTrue);
      expect((await backup().state()).lastError, isNull);
    });

    test('tras restaurar no sube una copia idéntica', () async {
      await seed();
      await BackupService.importBackupBytes(
          await BackupService.exportBackupBytes(),
          withoutUndo: true);
      await backup().markRestored();
      await scheduler.check();
      clock = clock.add(const Duration(minutes: 30));
      expect(await scheduler.check(), isFalse);
    });
  });

  test('un almacén ilegible equivale a «sin conectar»', () async {
    FlutterSecureStorage.setMockInitialValues({'drive.tokens.backup': '{x'});
    expect(await fakeAuth(drive).tokens(DriveGrant.backup), isNull);
  });
}

class _NoIndex extends DriveIndexStore {
  @override
  Future<(DateTime?, List<DriveVideo>)> read() async =>
      (null, const <DriveVideo>[]);
  @override
  Future<void> clear() async {}
}
