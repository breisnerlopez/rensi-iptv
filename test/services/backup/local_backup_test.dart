import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/prefs/copia_prefs.dart';
import 'package:rensi_iptv/services/backup/auto_backup.dart';
import 'package:rensi_iptv/services/backup/backup_lan_link.dart';
import 'package:rensi_iptv/services/backup/backup_local_store.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';

import 'backup_env.dart';

void main() {
  final env = BackupEnv();
  late Directory app, usb, downloads;
  late List<Directory> volumes;

  setUp(() async {
    await env.setUp();
    app = Directory('${env.support.path}/app')..createSync();
    usb = Directory('${env.support.path}/usb')..createSync();
    downloads = Directory('${env.support.path}/Download')..createSync();
    volumes = [app, usb];
    LocalBackupStore.instance = LocalBackupStore(
      appDirectories: () async => volumes,
      downloadRoots: [downloads.path],
      freeSpace: (_) async => 1234,
    );
  });
  tearDown(() async {
    LocalBackupStore.instance = LocalBackupStore();
    await env.tearDown();
  });

  LocalBackupStore store() => LocalBackupStore.instance;

  Future<void> addPlaylist() => PlaylistService.savePlaylist(Playlist(
        id: 'a',
        name: 'Lista',
        type: PlaylistType.xtream,
        url: 'http://a.example',
        username: 'u',
        password: 'p',
        createdAt: DateTime(2026),
      ));

  group('sitios donde guardar', () {
    test('carpeta de la app, Descargas y USB, con el espacio libre', () async {
      final found = await store().locations();
      expect([for (final l in found) l.place],
          [BackupPlace.app, BackupPlace.downloads, BackupPlace.usb]);
      expect(found.first.freeBytes, 1234);
      expect(found.first.directory.listSync(), isEmpty,
          reason: 'la comprobación de escritura no deja restos');
    });

    test('no se ofrece un sitio en el que no se puede escribir', () async {
      // Un archivo donde debería ir la carpeta: crearla falla.
      File('${usb.path}/backups').writeAsStringSync('');
      File('${downloads.path}/Rensi').writeAsStringSync('');
      final found = await store().locations();
      expect(found.single.place, BackupPlace.app);
    });

    test('si el USB elegido no está, se usa la carpeta de la app', () async {
      expect((await store().locationFor('usb'))!.place, BackupPlace.usb);
      volumes = [app];
      expect((await store().locationFor('usb'))!.place, BackupPlace.app);
    });
  });

  group('USB', () {
    late Directory drive, own;
    setUp(() {
      drive = Directory('${env.support.path}/1234-ABCD')..createSync();
      own = Directory('${drive.path}/Android/data/rensi/files')
        ..createSync(recursive: true);
      volumes = [app, own];
    });
    Future<BackupLocation> usbPlace() async =>
        (await store().locationFor('usb'))!;

    test('se guarda fuera de la carpeta de la app, y sobrevive a borrarla',
        () async {
      final place = await usbPlace();
      expect(place.directory.path, '${drive.path}/Download/Rensi');
      expect(place.public, isTrue);
      await store().save(await BackupService.exportLocal(), place);
      Directory('${drive.path}/Android').deleteSync(recursive: true);
      own.createSync(recursive: true); // reinstalada
      final found = (await store().list()).single;
      expect(found.place, BackupPlace.usb);
    });

    test('donde Android no deja, la carpeta de la app, y se dice', () async {
      File('${drive.path}/Download').writeAsStringSync('');
      final place = await usbPlace();
      expect(place.directory.path, '${own.path}/backups');
      expect(place.public, isFalse);
      await store().save(await BackupService.exportLocal(), place);
      expect(await store().list(), hasLength(1));
    });

    test('las antiguas de la carpeta de la app se siguen encontrando',
        () async {
      final old = Directory('${own.path}/backups')..createSync();
      final file = File('${old.path}/rensi-backup-tv-20260101-090000.json')
        ..writeAsBytesSync(await BackupService.exportLocal());
      await store().save(await BackupService.exportLocal(), await usbPlace());
      final found = await store().list();
      expect(found, hasLength(2));
      expect(found.map((b) => b.file.path), contains(file.path));
    });
  });

  test('cambiar de sitio: una copia por semana, y las de antes siguen',
      () async {
    await addPlaylist();
    await backupAutoTarget.write('app');
    expect(await AutoBackup.runIfDue(now: DateTime(2026)), isTrue);
    await backupAutoTarget.remove();
    expect(await AutoBackup.runIfDue(now: DateTime(2026)), isFalse);
    expect(await AutoBackup.runIfDue(now: DateTime(2026, 2)), isTrue);
    expect({for (final b in await store().list()) b.place},
        {BackupPlace.app, BackupPlace.downloads});
    expect(await store().list(), hasLength(2));
  });

  test('guarda, encuentra y ordena las copias, y descarta otros archivos',
      () async {
    final places = await store().locations();
    final plain = await BackupService.exportBackupBytes();
    final locked = await BackupService.exportBackupBytes(passphrase: 'x');
    final a = await store().save(plain, places[0]);
    final b = await store().save(locked, places[2]);
    expect(b.path, endsWith('.aipbak'));
    expect(a.readAsBytesSync(), plain);
    // Una copia antigua dejada a mano en Descargas, y ruido.
    File('${downloads.path}/vieja.json').writeAsStringSync(jsonEncode({
      'schemaVersion': 1,
      'exportedAt': '2024-05-05T10:00:00.000Z',
      'playlists': <dynamic>[],
    }));
    File('${downloads.path}/otra-cosa.json').writeAsStringSync('{"a":1}');
    File('${downloads.path}/foto.jpg').writeAsStringSync('');

    final found = await store().list();
    expect(found, hasLength(3));
    expect(found.last.header!.formatVersion, 1);
    expect(found.last.date.year, 2024);
    final own = found.singleWhere((f) => f.file.path == a.path);
    expect(own.header!.deviceModel, 'Hisense 65');
    expect(own.size, plain.length);
    expect(found.where((f) => f.encrypted), hasLength(1));
    expect(app.listSync(recursive: true).where((f) => f.path.contains('.part')),
        isEmpty);
  });

  group('copia automática', () {
    Future<List<LocalBackup>> autos() async =>
        [for (final b in await store().list()) if (b.automatic) b];

    test('semanal: no repite antes de tiempo y conserva cinco', () async {
      await addPlaylist();
      final manual = await store().save(
        await BackupService.exportBackupBytes(),
        (await store().locations()).first,
        now: DateTime(2020),
      );
      var now = DateTime(2026, 1, 1, 9);
      expect(await AutoBackup.runIfDue(now: now), isTrue);
      expect(await AutoBackup.runIfDue(now: now.add(const Duration(days: 6))),
          isFalse);
      for (var i = 0; i < 6; i++) {
        now = now.add(AutoBackup.every);
        expect(await AutoBackup.runIfDue(now: now), isTrue);
      }
      final names = [for (final b in await autos()) b.file.path];
      expect(names, hasLength(LocalBackupStore.autoKept));
      expect(names.any((n) => n.contains('20260101')), isFalse,
          reason: 'se van las más antiguas');
      expect(names.any((n) => n.contains('20260212')), isTrue);
      expect(manual.existsSync(), isTrue, reason: 'las manuales no se tocan');
    });

    test('nace encendida y con todo; una copia restaurada no lo cambia',
        () async {
      Future<String> last() async {
        final all = await autos()
          ..sort((a, b) => b.date.compareTo(a.date));
        final bytes = await all.first.file.readAsBytes();
        final header = jsonDecode(utf8.decode(bytes)) as Map;
        expect(header['includesSecrets'], isTrue);
        return utf8.decode(gzip.decode(base64Decode(header['payload'])));
      }

      const account = ['usuarioCanario', 'claveCanaria', 'panel-canario'];
      await PlaylistService.savePlaylist(Playlist(
        id: 'a',
        name: 'Lista',
        type: PlaylistType.xtream,
        url: 'http://panel-canario.example',
        username: 'usuarioCanario',
        password: 'claveCanaria',
        createdAt: DateTime(2026),
      ));
      expect(await backupAuto.read(), isTrue);
      expect(await AutoBackup.runIfDue(now: DateTime(2026)), isTrue);
      var text = await last();
      expect(text, contains('Lista'));
      for (final s in account) {
        expect(text, contains(s));
      }

      final open = await BackupService.exportBackupBytes();
      await env.wipe();
      await BackupService.importBackupBytes(open);
      expect((await PlaylistService.getPlaylists()).single.password,
          'claveCanaria');
      expect(await AutoBackup.runIfDue(now: DateTime(2027)), isTrue);
      text = await last();
      expect(text, contains('Lista'));
      for (final s in account) {
        expect(text, contains(s));
      }
    });

    test('un reloj adelantado que se corrige no la bloquea', () async {
      await addPlaylist();
      await backupLastAt.write(DateTime(2040).millisecondsSinceEpoch);
      expect(await AutoBackup.runIfDue(now: DateTime(2026)), isTrue);
    });

    test('apagada o sin listas no hace nada', () async {
      expect(await AutoBackup.runIfDue(), isFalse);
      await addPlaylist();
      await backupAuto.write(false);
      expect(await AutoBackup.runIfDue(), isFalse);
      expect(await autos(), isEmpty);
    });

    test('un fallo queda anotado, no lanza y se reintenta', () async {
      await addPlaylist();
      File('${app.path}/backups').writeAsStringSync('');
      volumes = [app];
      LocalBackupStore.instance = LocalBackupStore(
          appDirectories: () async => volumes, downloadRoots: const []);
      expect(await AutoBackup.runIfDue(), isFalse);
      expect(await backupLastFailed.read(), isTrue);
      File('${app.path}/backups').deleteSync();
      expect(await AutoBackup.runIfDue(), isTrue);
      expect(await backupLastFailed.read(), isFalse);
    });

    test('se restaura', () async {
      await addPlaylist();
      expect(await AutoBackup.runIfDue(), isTrue);
      final file = (await autos()).single.file;
      final bytes = await file.readAsBytes();
      await env.wipe();
      expect((await BackupService.importBackupBytes(bytes)).created, 1);
    });
  });

  group('paso por la red local', () {
    // flutter_test corta las conexiones HTTP reales; estas van a 127.0.0.1.
    Future<T> online<T>(Future<T> Function(HttpClient client) work) =>
        HttpOverrides.runZoned(() async {
          final client = HttpClient();
          try {
            return await work(client);
          } finally {
            client.close(force: true);
          }
        }, createHttpClient: (context) => _RealHttp().createHttpClient(context));

    const texts = LanPageTexts(
      title: 'Enviar <b>',
      body: 'Elige',
      choose: 'Archivo',
      sent: 'Listo </script>',
      failed: 'Fallo',
    );

    test('el teléfono descarga la copia con su nombre', () async {
      final bytes = Uint8List.fromList([1, 2, 3]);
      final link = await BackupLanLink.send(bytes, 'copia.json',
          address: InternetAddress.loopbackIPv4);
      addTearDown(link.close);
      await online((client) async {
        final wrong =
            await (await client.getUrl(link.uri.replace(path: '/'))).close();
        expect(wrong.statusCode, 404);
        await wrong.drain<void>();
        final ok = await (await client.getUrl(link.uri)).close();
        expect(ok.headers.value('content-disposition'),
            contains('copia.json'));
        expect(await ok.expand((c) => c).toList(), bytes);
      });
      await link.downloaded.timeout(const Duration(seconds: 5));
      await online((client) => expectLater(
            client.getUrl(link.uri).then((r) => r.close()),
            throwsA(isA<SocketException>()),
            reason: 'tras la primera descarga completa ya no se ofrece',
          ));
    });

    test('caduca aunque nadie la use', () async {
      final link = await BackupLanLink.send(
        Uint8List(1),
        'copia.json',
        address: InternetAddress.loopbackIPv4,
        lifetime: const Duration(milliseconds: 50),
      );
      await link.expired.timeout(const Duration(seconds: 5));
      await online((client) => expectLater(
            client.getUrl(link.uri).then((r) => r.close()),
            throwsA(isA<SocketException>()),
          ));
    });

    test('el teléfono envía la copia', () async {
      final link = await BackupLanLink.receive(texts,
          address: InternetAddress.loopbackIPv4);
      addTearDown(link.close);
      await online((client) async {
        final page = await (await client.getUrl(link.uri)).close();
        final html = await utf8.decodeStream(page);
        expect(html, contains('Enviar &lt;b&gt;'));
        expect(html, isNot(contains('Listo </script>')));
        final empty = await (await client.postUrl(link.uri)).close();
        expect(empty.statusCode, 400);
        await empty.drain<void>();
        final post = await client.postUrl(link.uri);
        post.add([7, 8, 9]);
        final answer = await post.close();
        expect(answer.statusCode, 200);
        await answer.drain<void>();
      });
      expect(await link.received.timeout(const Duration(seconds: 5)),
          [7, 8, 9]);
    });
  });
}

class _RealHttp extends HttpOverrides {}
