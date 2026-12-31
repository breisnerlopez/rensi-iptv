import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/favorite.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/prefs/copia_prefs.dart';
import 'package:rensi_iptv/repositories/prefs/pref_key.dart';
import 'package:rensi_iptv/services/backup/auto_backup.dart';
import 'package:rensi_iptv/services/backup/backup_collector.dart';
import 'package:rensi_iptv/services/backup/backup_format.dart';
import 'package:rensi_iptv/services/backup/backup_local_store.dart';
import 'package:rensi_iptv/services/backup/old_backups.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/services/drive/drive_backup.dart';
import 'package:rensi_iptv/services/drive/drive_device.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../drive/drive_test_support.dart';
import 'backup_env.dart';

/// Copias que dejaron versiones anteriores, con las claves a la vista.
void main() {
  const pass = 'claveVieja99', user = 'usuarioViejo', mail = 'a.b@example.org';
  final env = BackupEnv();
  late Directory app, downloads, folder;

  const own = 'info.breisner.rensi.iptv.qa', real = 'info.breisner.rensi.iptv';
  void package(String id) => PackageInfo.setMockInitialValues(
        appName: 'Rensi',
        packageName: id,
        version: '1.0.0',
        buildNumber: '1',
        buildSignature: '',
      );

  setUp(() async {
    await env.setUp();
    package(own);
    app = Directory('${env.support.path}/app')..createSync();
    downloads = Directory('${env.support.path}/Download')..createSync();
    folder = Directory('${downloads.path}/Rensi')..createSync();
    LocalBackupStore.instance = LocalBackupStore(
      appDirectories: () async => [app],
      downloadRoots: [downloads.path],
      freeSpace: (_) async => null,
    );
    await PlaylistService.savePlaylist(Playlist(
      id: 'x',
      name: 'Casa',
      type: PlaylistType.xtream,
      url: 'http://panel.example.org',
      username: user,
      password: pass,
      createdAt: DateTime(2026),
    ));
    await env.db.insertFavorite(Favorite(
      id: 'f',
      playlistId: 'x',
      contentType: ContentType.vod,
      streamId: '7',
      name: 'Favorita',
      imagePath: 'http://panel.example.org/$user/$pass/7.jpg',
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    ));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('drive_account_label', mail);
    await prefs.setString('theme_mode', 'dark');
  });
  tearDown(() async {
    LocalBackupStore.instance = LocalBackupStore();
    await env.tearDown();
  });

  /// Como las hacía la versión anterior: todo dentro y sin cifrar.
  Future<Uint8List> old({bool automatic = false, String? passphrase}) =>
      BackupService.exportBackupBytes(
          automatic: automatic, passphrase: passphrase);

  File put(String name, List<int> bytes, [Directory? where]) =>
      File('${(where ?? folder).path}/$name')..writeAsBytesSync(bytes);

  Future<String> inside(List<int> bytes) async {
    final d = await BackupCodec.decode(Uint8List.fromList(bytes));
    return '${utf8.decode(bytes)}${jsonEncode(d.payload)}'
        '${[for (final p in d.pages()) jsonEncode(p.rows)]}';
  }

  Future<void> expectClean(File f) async {
    final text = await inside(f.readAsBytesSync());
    for (final s in [pass, user, 'panel.example.org', mail]) {
      expect(text, isNot(contains(s)), reason: '${f.path}: $s');
    }
    expect(text, allOf(contains('Favorita'), contains('Casa')));
  }

  test('actualizar no toca ninguna copia de este aparato', () async {
    final v1 = File('test/fixtures/copia_2_23_0.json').readAsBytesSync();
    final damaged = await old(automatic: true);
    damaged[damaged.length - 20] ^= 1;
    package(real);
    final foreign = await old(automatic: true);
    package(own);
    final files = {
      for (final (name, bytes) in [
        ('rensi-backup-tv-20260101-090000-auto.json', await old(automatic: true)),
        ('rensi-backup-tv-20260102-090000-auto.json', damaged),
        ('rensi-backup-tv-20260103-090000-auto.json', foreign),
        ('rensi-backup-tv-20260104-090000.json', await old()),
        ('vieja.json', v1),
      ])
        put(name, bytes): bytes,
    };
    await backupAutoTarget.write(BackupPlace.app.name);
    expect(await AutoBackup.runIfDue(), isTrue);
    for (final MapEntry(key: f, value: bytes) in files.entries) {
      expect(f.readAsBytesSync(), bytes, reason: f.path);
    }
  });

  test('la copia local sin contraseña recupera todo tras reinstalar', () async {
    await ParentalService.instance.setPin('1234');
    await SecretPref.storage
        .write(key: 'trakt.tokens', value: '{"access_token":"sesion"}');
    await backupAutoTarget.write(BackupPlace.downloads.name);
    expect(await AutoBackup.runIfDue(), isTrue);
    final auto = (await LocalBackupStore.instance.list()).single;
    expect((auto.encrypted, auto.automatic), (false, true));
    final before = await env.dump(backupOnly: true);
    for (final bytes in [
      auto.file.readAsBytesSync(),
      await BackupService.exportLocal(),
    ]) {
      await env.wipe();
      await BackupService.importBackupBytes(bytes);
      final p = (await PlaylistService.getPlaylists()).single;
      expect((p.url, p.username, p.password),
          ('http://panel.example.org', user, pass));
      expect(await ParentalService.instance.verifyPin('1234'), isTrue);
      expect(await env.dump(backupOnly: true), before);
    }
  });

  test('la copia local sin claves, de hoy, se sigue restaurando', () async {
    final bytes = await BackupService.exportOutside(automatic: true);
    await env.wipe();
    await BackupService.importBackupBytes(bytes);
    final p = (await PlaylistService.getPlaylists()).single;
    expect(p.name, 'Casa');
    expect(p.password ?? '', isEmpty, reason: 'se piden al abrirla');
    expect((await env.db.getAllFavorites()).single.name, 'Favorita');
  });

  test('Drive: solo cuenta hasta que el usuario lo pide', () async {
    final drive = FakeGoogleDrive();
    final auth = fakeAuth(drive);
    await connect(drive, auth, DriveGrant.backup);
    final backup = DriveBackup(
      auth: auth,
      device: () async => const DriveDevice(id: 'tv', name: 'TV'),
      retryDelay: Duration.zero,
    );
    final safe = await backup.backupNow();
    final client = await backup.debugClient();
    final folderId = await DriveBackup.folderIn(client);
    const properties = {'rensi_kind': 'backup', 'rensi_device': 'otra'};
    final date = DateTime.utc(2025, 3, 4);
    Future<String> upload(String name, Uint8List bytes) async =>
        (await client.upload(
          name: name,
          bytes: bytes,
          mimeType: 'application/json',
          parentId: folderId,
          properties: properties,
          modified: date,
        ))
            .id;
    final bad = await upload('rensi-backup-otra.json', await old());
    final locked =
        await upload('rensi-backup-otra.aipbak', await old(passphrase: 'abcd'));

    final found = await backup.exposed();
    expect([for (final e in found.own) e.id], [bad]);
    expect(drive.files.keys, containsAll([safe.id, bad, locked]));

    expect(await backup.cleanExposed(found.own), 0);
    expect(drive.files.containsKey(bad), isFalse, reason: 'ni en versiones');
    expect((await backup.exposed()).isEmpty, isTrue);
    final now = (await backup.list())
        .singleWhere((e) => e.file.name == 'rensi-backup-otra.json');
    expect(now.date.toUtc(), date, reason: 'no pasa por reciente');
    expect(now.deviceId, 'otra');
    final text = await inside(await backup.download(now));
    expect(text, isNot(anyOf(contains(pass), contains(mail))));
    expect(text, contains('Favorita'));
  });

  test('Drive: «Dejar» no vuelve a avisar ni toca el archivo',
      () async {
    final drive = FakeGoogleDrive();
    final auth = fakeAuth(drive);
    await connect(drive, auth, DriveGrant.backup);
    final backup = DriveBackup(
        auth: auth,
        device: () async => const DriveDevice(id: 'tv', name: 'TV'),
        retryDelay: Duration.zero);
    final client = await backup.debugClient();
    final id = (await client.upload(
      name: 'rensi-backup-a.json',
      bytes: await old(),
      mimeType: 'application/json',
      properties: const {'rensi_kind': 'backup'},
    ))
        .id;
    expect((await backup.exposed()).own, hasLength(1));
    await OldBackups.keep([id]);
    expect((await backup.exposed()).isEmpty, isTrue);
    expect(drive.files.containsKey(id), isTrue);
  });

  test('Drive: las de otra app se cuentan y no se tocan', () async {
    final drive = FakeGoogleDrive();
    final auth = fakeAuth(drive);
    await connect(drive, auth, DriveGrant.backup);
    final backup = DriveBackup(
        auth: auth,
        device: () async => const DriveDevice(id: 'tv', name: 'TV'),
        retryDelay: Duration.zero);
    package(real);
    final bytes = await old();
    package(own);
    final id = (await (await backup.debugClient()).upload(
      name: 'rensi-backup-a.json',
      bytes: bytes,
      mimeType: 'application/json',
      properties: const {'rensi_kind': 'backup'},
    ))
        .id;
    final found = await backup.exposed();
    expect(found.own, isEmpty);
    expect(found.foreign.single.id, id);
    await backup.cleanExposed(found.foreign);
    expect(drive.files[id]!.bytes, bytes);
  });

  test('el nombre de la lista: se tacha la cuenta y lo demás no cambia', () {
    Playlist list(String name, {String? url}) => Playlist(
          id: 'n',
          name: name,
          type: url == null ? PlaylistType.xtream : PlaylistType.m3u,
          url: url ?? 'http://panel.example.org',
          username: url == null ? user : null,
          password: url == null ? pass : null,
          createdAt: DateTime(2026),
        );
    String open(Playlist p) => BackupCollector.openName(p);
    expect(open(list('IPTV $pass')), 'IPTV •••');
    expect(open(list('$user $pass')), 'IPTV');
    expect(open(list('Casa password=abc')), 'Casa password=•••');
    expect(open(list('http://x.example/get.php?username=a')), 'IPTV');
    expect(
        open(list('Mía $pass',
            url: 'http://x.example/get.php?username=$user&password=$pass')),
        'Mía •••');
    for (final n in ['Casa', 'Deportes 2026', 'Mi lista: cine', 'TV - ñ é']) {
      expect(open(list(n)), n);
    }
  });
}
