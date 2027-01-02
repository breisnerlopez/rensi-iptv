import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:drift/drift.dart' show DriftSqlType, Variable;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:rensi_iptv/controllers/m3u_controller.dart';
import 'package:rensi_iptv/diagnostics/diagnostic_log.dart';
import 'package:rensi_iptv/diagnostics/diagnostic_report.dart';
import 'package:rensi_iptv/diagnostics/sensitive_mask.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/favorite.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/prefs/pref_key.dart';
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';
import 'package:rensi_iptv/services/backup/auto_backup.dart';
import 'package:rensi_iptv/services/backup/backup_format.dart';
import 'package:rensi_iptv/security/public_media.dart';
import 'package:rensi_iptv/services/backup/backup_local_store.dart';
import 'package:rensi_iptv/services/backup/backup_tables.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/services/drive/drive_backup.dart';
import 'package:rensi_iptv/services/drive/drive_device.dart';
import 'package:rensi_iptv/services/drive/drive_library.dart';
import 'package:rensi_iptv/services/drive/drive_link.dart';
import 'package:rensi_iptv/services/drive/drive_source.dart';
import 'package:rensi_iptv/services/drive/drive_sync.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/utils/source_privacy.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../backup/backup_env.dart';
import 'drive_test_support.dart';

/// Una clave trampa en todos los sitios donde puede haber una, y se busca en
/// todo lo que sale del aparato sin cifrar.
void main() {
  const user = 'usuarioTrampa', pass = 'claveTrampa99';
  const host = 'http://panel.example.org:8080';
  const film = '$host/movie/$user/$pass/1.mp4';
  const bare = 'panel.example.org/$user/$pass/2.ts'; // sin esquema
  const art = '$host/images/$user/$pass/1.jpg';
  const guide = '$host/xmltv.php?username=$user&password=$pass';
  const agent = 'Reproductor/$pass';
  // De quién es cada cuenta: el correo de Drive y el usuario de Trakt.
  const mail = 'correo.trampa@example.org', person = 'personaTrampa';
  const poster = 'https://image.tmdb.org/t/p/w500/abc.jpg';
  final t = DateTime(2026);
  final env = BackupEnv();

  setUp(env.setUp);
  tearDown(() async {
    LocalBackupStore.instance = LocalBackupStore();
    await env.tearDown();
  });

  void expectClean(String text, String where) {
    for (final s in [
      pass, user, 'panel.example.org', mail, 'correo.trampa', person, //
    ]) {
      final at = text.indexOf(s);
      expect(at, -1,
          reason: at < 0
              ? null
              : '$where: ${text.substring(at < 150 ? 0 : at - 150, at + s.length)}');
    }
  }

  /// Todo lo que hay dentro de una copia, ya descomprimido.
  Future<String> inside(List<int> bytes) async {
    final d = await BackupCodec.decode(Uint8List.fromList(bytes));
    return [
      utf8.decode(bytes),
      jsonEncode(d.header.toJson()),
      jsonEncode(d.payload),
      for (final p in d.pages()) '${p.table}${jsonEncode(p.rows)}',
    ].join('\n');
  }

  M3uItem item(String list, int i, String url) => M3uItem(
        id: '$list-$i',
        playlistId: list,
        url: url,
        contentType: ContentType.vod,
        name: 'Peli $i',
        tvgLogo: art,
        tvgUrl: guide,
        userAgent: agent,
        referrer: '$host/$pass',
      );

  Favorite favorite(String id, String list, String stream,
          {String? item, String? image = art}) =>
      Favorite(
        id: id,
        playlistId: list,
        contentType: ContentType.vod,
        streamId: stream,
        m3uItemId: item,
        name: 'Fav $id',
        imagePath: image,
        createdAt: t,
        updatedAt: t,
      );

  Playlist list(String id, PlaylistType type, String? url,
          {String? user, String? pass, String? name}) =>
      Playlist(
        id: id,
        name: name ?? 'Lista $id',
        type: type,
        url: url,
        username: user,
        password: pass,
        createdAt: t,
      );

  Future<void> seed() async {
    for (final p in [
      list('x', PlaylistType.xtream, host, user: user, pass: pass),
      list('f', PlaylistType.m3u, 'mi lista.m3u'),
      list('c', PlaylistType.m3u, 'https://corto.example/abc'),
      list('u', PlaylistType.m3u,
          '$host/get.php?username=$user&password=$pass',
          name: '$host/get.php?username=$user&password=$pass'),
      // Listas que se llaman como la cuenta.
      list('n', PlaylistType.xtream, host,
          user: user, pass: pass, name: 'IPTV de $user'),
      list('m', PlaylistType.m3u, 'otra.m3u', name: mail),
      list('k', PlaylistType.xtream, host,
          user: user, pass: pass, name: 'Casa $pass'),
    ]) {
      await PlaylistService.savePlaylist(p);
    }
    for (final l in ['f', 'c', 'u']) {
      await env.db.insertM3uItems([item(l, 0, film), item(l, 1, bare)]);
      await env.db.insertFavorite(favorite('$l-a', l, film, item: '$l-0'));
      await env.db.insertFavorite(favorite('$l-b', l, bare, item: '$l-1'));
    }
    await env.db.insertFavorite(favorite('x-a', 'x', '77'));
    await env.db.insertFavorite(favorite('x-b', 'x', '78', image: poster));
    for (final (l, s) in [('x', '77'), ('f', 'f-0'), ('c', 'c-0'), ('u', 'u-0')]) {
      await WatchHistoryService().saveWatchHistory(WatchHistory(
        playlistId: l,
        contentType: ContentType.vod,
        streamId: s,
        imagePath: art,
        watchDuration: const Duration(minutes: 5),
        totalDuration: const Duration(minutes: 50),
        lastWatched: t,
        title: 'Vista $l',
      ));
    }

    // Y en CADA columna de texto de cada tabla que viaja, aunque hoy nadie
    // guarde ahí una dirección: así una columna nueva entra sola en la prueba.
    final tables = BackupTables(env.db);
    for (final table in env.db.allTables) {
      final name = table.actualTableName;
      if (!tables.travelling.contains(name)) continue;
      var n = 0;
      for (final trap in table.$columns) {
        if (trap.type != DriftSqlType.string || trap.name == 'playlist_id') {
          continue;
        }
        for (final value in [film, bare]) {
          n++;
          final row = {
            for (final c in table.$columns)
              c.name: switch (c.type) {
                DriftSqlType.string =>
                  c == trap ? value : c.name == 'playlist_id' ? 'f' : 't$n',
                DriftSqlType.double => 0.0,
                _ => 0,
              },
          };
          await env.db.customInsert(
            'INSERT INTO $name (${row.keys.join(',')}) '
            'VALUES (${List.filled(row.length, '?').join(',')})',
            variables: [for (final v in row.values) Variable(v)],
          );
        }
      }
      expect(n, greaterThan(0), reason: name);
    }

    // Cada ajuste de texto que viaja.
    final prefs = await SharedPreferences.getInstance();
    var traps = 0;
    for (final key in PrefsRegistry.keys) {
      if (!key.scope.travels) continue;
      final name = key.family ? '${key.name}f' : key.name;
      final value = switch (key.defaultValue) {
        List<String>() => ['bien', guide, film],
        String() => name.startsWith('user_agent') ? agent : guide,
        _ => null,
      };
      if (value == null || PrefsRegistry.normalize(key, name, value) == null) {
        continue;
      }
      await PrefKey.writeRaw(prefs, name, value);
      traps++;
    }
    expect(traps, greaterThan(5));
    // Los datos de cuenta, con lo que de verdad guardan. Y cualquier ajuste
    // de texto libre con un correo dentro, se declare como se declare.
    await prefs.setString('drive_account_label', mail);
    await prefs.setString(
        'drive_folders', jsonEncode([{'id': person, 'name': 'De $person'}]));
    await prefs.setString('trakt_client_id_custom', person);
    await prefs.setString('trakt_matches', jsonEncode({'ignored': [mail]}));
    await prefs.setStringList('recent.searches',
        ['bien', mail, mail.replaceFirst('@', '%40')]);
    // Nombres que alguien puso a sus aparatos.
    await prefs.setString('cast_tv_name', 'TV de $person');
    await prefs.setString('cast_last_tv', '{"name":"TV de $person"}');
    await prefs.setString('epg_sources', jsonEncode([{'url': guide}]));
    const storage = FlutterSecureStorage();
    await storage.write(key: 'trakt.tokens', value: '{"access_token":"$pass"}');
    await storage.write(
        key: 'drive.tokens.backup', value: '{"account":"$mail"}');
    await storage.write(key: 'tmdb.credential', value: pass);
    await storage.write(key: 'parental.pin', value: pass);
  }

  test('la copia local sin contraseña lo lleva todo, a mano y automática',
      () async {
    await seed();
    Future<void> expectWhole(List<int> bytes) async {
      expect(BackupCodec.looksEncrypted(Uint8List.fromList(bytes)), isFalse);
      final d = await BackupCodec.decode(Uint8List.fromList(bytes));
      expect(d.header.includesSecrets, isTrue);
      final playlists = jsonEncode(d.payload['playlists']);
      for (final s in [host, user, pass]) {
        expect(playlists, contains(s));
      }
      final secrets = d.payload['credentials'] as Map;
      expect(secrets.keys,
          containsAll(['trakt.tokens', 'tmdb.credential']));
      expect(jsonEncode(d.payload['settings']), contains(mail));
    }

    await expectWhole(await BackupService.exportLocal());
    final folder = Directory('${env.support.path}/visible')..createSync();
    LocalBackupStore.instance = LocalBackupStore(
        appDirectories: () async => [folder], downloadRoots: const []);
    expect(await AutoBackup.runIfDue(now: t), isTrue);
    final file = (await LocalBackupStore.instance.list()).single.file;
    await expectWhole(file.readAsBytesSync());
  });

  test('lo que sale del aparato sin contraseña: copia y solo ajustes',
      () async {
    await seed();
    final open = await inside(await BackupService.exportOutside());
    expectClean(open, 'la copia');
    for (final kept in ['Fav f-a', 'Fav x-a', 'Vista c', 'Lista f', poster]) {
      expect(open, contains(kept));
    }
    expectClean(await inside(await BackupService.exportOutside(settingsOnly: true)),
        'solo ajustes');

    // Con contraseña sí va todo, y nada se lee desde fuera.
    final locked = await BackupService.exportOutside(passphrase: 'abcd');
    expectClean(latin1.decode(locked), 'la copia cifrada');
    final back = await BackupCodec.decode(locked, passphrase: 'abcd');
    expect(jsonEncode(back.payload), allOf(contains(pass), contains(mail)));
  });

  test('Drive: la copia sin contraseña y la sincronización', () async {
    await seed();
    final drive = FakeGoogleDrive();
    final auth = fakeAuth(drive);
    await connect(drive, auth, DriveGrant.backup);
    const device = DriveDevice(id: 'tv', name: 'TV');
    await DriveBackup(
            auth: auth, device: () async => device, retryDelay: Duration.zero)
        .backupNow(automatic: true);

    // Con categorías ocultas o bloqueadas solo sale lo que se puede
    // clasificar: estos dos favoritos están en el catálogo, en una abierta.
    for (final id in ['77', '78']) {
      await env.db.customStatement(
        'INSERT OR REPLACE INTO vod_streams (stream_id, name, stream_icon, '
        'category_id, rating, rating5based, container_extension, '
        "playlist_id) VALUES (?, 'Libre', '', 'abierta', '0', 0, 'mp4', 'x')",
        [id],
      );
    }
    await PrefKey.writeRaw(
        await SharedPreferences.getInstance(), 'drive_sync_enabled', true);
    final sync = DriveSync(
      auth: auth,
      store: DriveSyncStore(directory: env.support),
      device: () async => device,
      retryDelay: Duration.zero,
      isBusy: () => false,
    );
    addTearDown(sync.dispose);
    expect(await sync.run(), isTrue, reason: '${sync.error}');

    var backups = 0, syncs = 0;
    for (final f in drive.files.values) {
      expectClean('${f.name} ${f.properties}', 'el nombre de un archivo');
      switch (f.properties['rensi_kind']) {
        case 'backup':
          backups++;
          expectClean(await inside(f.bytes), 'la copia de Drive');
        case 'sync':
          syncs++;
          final text = utf8.decode(f.bytes);
          expectClean(text, 'la sincronización');
          expectClean(Uri.decodeFull(text), 'la sincronización');
          expect(text, contains('Fav f-a'));
          expect(text, contains(poster));
      }
    }
    expect((backups, syncs), (1, 1));
  });

  test('Drive como lista: el testigo no sale de este aparato', () async {
    final drive = FakeGoogleDrive()
      ..addFolder('cine', 'Cine')
      ..add(FakeFile(
          id: 'v1', name: 'Faro (2020).mkv', parents: const ['cine']));
    final auth = fakeAuth(drive);
    final library = DriveLibrary(
      auth: auth,
      store: DriveIndexStore(directory: env.support),
      retryDelay: Duration.zero,
      tmdbDelay: Duration.zero,
      tmdb: (t, {year, required mediaType}) async => const [],
    )..onIndexed = DriveSource.publish;
    await connect(drive, auth, DriveGrant.library);
    await library.setFolders(const [DriveFolderRef('cine', 'Cine')]);
    // El testigo trampa, donde estaría el de verdad.
    await auth.save(
        DriveGrant.library,
        (await auth.tokens(DriveGrant.library))!
            .copyWith(accessToken: pass, refreshToken: user));

    final rows = await env.db.getM3uItemsByPlaylist(DriveLink.playlistId);
    expectClean('${rows.map((r) => '$r ${r.url}')}', 'el catálogo');
    expect(rows.single.url, startsWith('gdrive://'));
    expectClean(
        File('${env.support.path}/drive_library.json').readAsStringSync(),
        'el índice');
    expectClean(await inside(await BackupService.exportOutside()), 'la copia');
    final locked = await BackupCodec.decode(
        await BackupService.exportOutside(passphrase: 'abcd'),
        passphrase: 'abcd');
    expectClean(jsonEncode(locked.payload), 'la copia con contraseña');
  });

  test('sesión multimedia: ni dirección ni identificador que lo sea', () {
    const local = 'http://127.0.0.1:4000/$pass/v1/Faro.mkv';
    for (final url in [film, local]) {
      final m = publicMediaItem(
          MediaItem(id: url, title: 'Faro', extras: {'url': url}), 0);
      expectClean('$m ${m.id} ${m.extras}', 'la sesión multimedia');
      expect(m.title, 'Faro');
    }
  });

  test('diagnóstico', () async {
    await initializeDateFormatting('es');
    final loc = await AppLocalizations.delegate.load(const Locale('es'));
    final log = [
      for (final s in [
        'Failed to open $film',
        'Failed to open http://127.0.0.1:4000/$pass/v1/Faro.mkv',
        'carátula $art',
        'guía $guide',
        'GET $bare',
        'GET panel.example.org:8080/$user/$pass/3',
        '//panel.example.org/$user/$pass/1.jpg',
        'panel.example.org/$pass.ts',
        'panel.example.org:8080/$pass',
        'panel.example.org/p.php?token=$pass',
        'http%3A%2F%2Fpanel.example.org%2F$user%2F$pass%2F1.ts',
        'http:/panel.example.org/$user/$pass/1.ts',
        'open /storage/$pass/1.ts',
        'open /storage/emulated/0/Mis cosas/$pass/lista.m3u failed',
        'User-Agent: $agent',
        'M3uItem(url: $film, userAgent: $agent, referrer: $host/$pass)',
        '{"X-Clave":"$pass","Authorization":"Bearer $pass"}',
      ])
        LogEntry(t, LogLevel.error, 'prueba', s),
    ];
    final text = DiagnosticReport(const DiagnosticData(), loc, now: t)
        .toText(SensitiveMask(salt: 's'), log: log);
    expectClean(text, 'el diagnóstico');
  });

  test('en otro aparato, los favoritos se enlazan al cargar la lista',
      () async {
    await PlaylistService.savePlaylist(list('f', PlaylistType.m3u, 'a.m3u'));
    await env.db.insertM3uItems([item('f', 0, film)]);
    await env.db.insertFavorite(favorite('a', 'f', film, item: 'f-0'));
    final copy = await BackupService.exportOutside();

    await env.wipe();
    await BackupService.importBackupBytes(copy);
    var f = (await env.db.getAllFavorites()).single;
    expect(SourcePrivacy.isReference(f.streamId), isTrue);
    expect(f.imagePath, isNull);

    // La misma lista, leída otra vez: otros identificadores.
    final load = M3uController(playlistId: 'f', m3uItems: [
      M3uItem(
          id: 'nuevo',
          playlistId: 'f',
          url: film,
          contentType: ContentType.vod,
          name: 'Peli',
          tvgLogo: art),
    ]);
    expect(await load.loadAllData(), isTrue);
    f = (await env.db.getAllFavorites()).single;
    expect((f.streamId, f.m3uItemId, f.imagePath), (film, 'nuevo', art));
  });

  test('en este aparato, restaurar no pierde direcciones ni repite', () async {
    await PlaylistService.savePlaylist(list('f', PlaylistType.m3u, 'a.m3u'));
    await env.db.insertM3uItems([item('f', 0, film)]);
    // El segundo ya no está en el catálogo: solo se sabe por el favorito.
    await env.db.insertFavorite(favorite('a', 'f', film, item: 'f-0'));
    await env.db.insertFavorite(favorite('b', 'f', '$film?x', item: 'f-9'));
    final copy = await BackupService.exportOutside();
    await env.db.deleteFavorite('a');
    await env.db.insertFavorite(favorite('otro', 'f', film, item: 'f-0'));

    await BackupService.importBackupBytes(copy);
    final all = {for (final f in await env.db.getAllFavorites()) f.id: f};
    expect(all.keys.toSet(), {'otro', 'b'});
    expect(all['b']!.streamId, '$film?x');
    expect(all['b']!.imagePath, art);
  });
}
