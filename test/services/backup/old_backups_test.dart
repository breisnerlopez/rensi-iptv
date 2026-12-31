import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/favorite.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/prefs/copia_prefs.dart';
import 'package:rensi_iptv/services/backup/backup_format.dart';
import 'package:rensi_iptv/services/backup/backup_local_store.dart';
import 'package:rensi_iptv/services/backup/old_backups.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/services/drive/drive_backup.dart';
import 'package:rensi_iptv/services/drive/drive_device.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../drive/drive_test_support.dart';
import 'backup_env.dart';

/// Copias que dejaron versiones anteriores, con las claves a la vista.
void main() {
  const pass = 'claveVieja99', user = 'usuarioViejo', mail = 'a.b@example.org';
  final env = BackupEnv();
  late Directory app, downloads, folder;

  setUp(() async {
    await env.setUp();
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

  test('automáticas: se reescriben sin claves y siguen sirviendo', () async {
    final a = put('rensi-backup-tv-20260101-090000-auto.json',
        await old(automatic: true));
    final before = await BackupCodec.decode(a.readAsBytesSync());
    // De la versión de esta mañana: sin claves, pero con el correo. Con gemela.
    final twins = Directory('${folder.path}/${LocalBackupStore.twinFolder}')
      ..createSync();
    final open = await BackupCodec.encode(
      BackupHeader(
        formatVersion: 2,
        schemaVersion: before.header.schemaVersion,
        deviceModel: 'Hisense 65',
        createdAt: DateTime(2026, 1, 2),
        includesSecrets: false,
        automatic: true,
      ),
      {
        'settings': {'drive_account_label': mail, 'theme_mode': 'dark'},
        'deviceSettings': <String, dynamic>{},
        'playlists': [
          {'id': 'x', 'name': 'Casa', 'type': 'PlaylistType.xtream',
            'createdAt': '2026-01-01T00:00:00.000'},
        ],
      },
      pages: Stream.value((
        table: 'favorites',
        rows: [
          (await env.db.customSelect('SELECT * FROM favorites').getSingle())
              .data
              .map((k, v) => MapEntry(k, k == 'image_path' ? null : v)),
        ],
      )),
    );
    const name = 'rensi-backup-tv-20260102-090000-auto.json';
    final b = put(name, open);
    final twin = put('$name${LocalBackupStore.visibleMark}', open, twins);

    await OldBackups.cleanAutomatic();
    for (final f in [a, b, twin]) {
      await expectClean(f);
    }
    expect(twin.readAsBytesSync(), b.readAsBytesSync());
    final after = await BackupCodec.decode(a.readAsBytesSync());
    expect(after.header.createdAt, before.header.createdAt);
    expect(after.header.automatic, isTrue);
    expect(after.header.includesSecrets, isFalse);
    expect(await backupOldCleaned.read(), isTrue);

    // Restaura lo demás en un aparato limpio.
    final bytes = a.readAsBytesSync();
    await env.wipe();
    await BackupService.importBackupBytes(bytes);
    expect((await PlaylistService.getPlaylists()).single.name, 'Casa');
    expect((await env.db.getAllFavorites()).single.name, 'Favorita');
    expect((await SharedPreferences.getInstance()).getString('theme_mode'),
        'dark');
  });

  test('ni las cifradas ni las hechas a mano se tocan', () async {
    final locked = await old(automatic: true, passphrase: 'abcd');
    final a = put('rensi-backup-tv-20260101-090000-auto.aipbak', locked);
    final manual = await old();
    final b = put('rensi-backup-tv-20260101-100000.json', manual);
    final v1 = File('test/fixtures/copia_2_23_0.json').readAsBytesSync();
    final c = put('mi copia.json', v1);
    await OldBackups.cleanAutomatic();
    expect(a.readAsBytesSync(), locked);
    expect(b.readAsBytesSync(), manual);
    expect(c.readAsBytesSync(), v1);
  });

  test('la automática que no se puede reescribir se borra', () async {
    final bytes = await old(automatic: true);
    bytes[bytes.length - 20] ^= 1; // dañada: la suma ya no cuadra
    final a = put('rensi-backup-tv-20260101-090000-auto.json', bytes);
    await OldBackups.cleanAutomatic();
    expect(a.existsSync(), isFalse);
  });

  test('una sola vez', () async {
    await OldBackups.cleanAutomatic();
    final bytes = await old(automatic: true);
    final a = put('rensi-backup-tv-20260101-090000-auto.json', bytes);
    await OldBackups.cleanAutomatic();
    expect(a.readAsBytesSync(), bytes);
    // La que aparece después (un USB que no estaba) sale en el aviso.
    expect((await OldBackups.exposedLocal()).single.file.path, a.path);
  });

  test('a mano: se cuentan, «Limpiar» las reescribe y «Dejar» calla',
      () async {
    final a = put('rensi-backup-tv-20260101-100000.json', await old());
    final v1 = put('vieja.json',
        File('test/fixtures/copia_2_23_0.json').readAsBytesSync(), downloads);
    put('limpia.json', await BackupService.exportOutside());
    final found = await OldBackups.exposedLocal();
    expect({for (final b in found) b.file.path}, {a.path, v1.path});

    await OldBackups.keep([v1.path]);
    expect((await OldBackups.exposedLocal()).single.file.path, a.path);
    expect(await OldBackups.cleanLocal(found), 0);
    await expectClean(a);

    // El formato 1 también, y se puede seguir restaurando.
    final text = await inside(v1.readAsBytesSync());
    expect(text, isNot(anyOf(contains('10.0.2.2'), contains('"password":"qa"'))));
    final preview =
        await BackupService.previewBackupBytes(v1.readAsBytesSync());
    expect(preview.playlists.map((p) => p.name), ['Casa Ñandú', 'Lista M3U']);
    final whole = await BackupService.previewBackupBytes(
        File('test/fixtures/copia_2_23_0.json').readAsBytesSync());
    expect(whole.favorites, greaterThan(0));
    expect((preview.favorites, preview.history),
        (whole.favorites, whole.history));
    expect(preview.accounts, 0);
    await backupExposedKept.write([]);
    expect(await OldBackups.exposedLocal(), isEmpty);
  });

  test('a mano: la que no se puede limpiar sigue como estaba', () async {
    final bytes = await old();
    bytes[bytes.length - 20] ^= 1;
    final a = put('rensi-backup-tv-20260101-100000.json', bytes);
    expect(await OldBackups.cleanLocal(await OldBackups.exposedLocal()), 1);
    expect(a.readAsBytesSync(), bytes);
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
    expect([for (final e in found) e.id], [bad]);
    expect(drive.files.keys, containsAll([safe.id, bad, locked]));

    expect(await backup.cleanExposed(found), 0);
    expect(drive.files.containsKey(bad), isFalse, reason: 'ni en versiones');
    expect(await backup.exposed(), isEmpty);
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
    expect(await backup.exposed(), hasLength(1));
    await OldBackups.keep([id]);
    expect(await backup.exposed(), isEmpty);
    expect(drive.files.containsKey(id), isTrue);
  });
}
