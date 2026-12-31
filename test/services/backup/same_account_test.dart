import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/backup/same_account.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/services/epg/epg_settings.dart';
import 'package:rensi_iptv/services/playlist_service.dart';

import 'backup_env.dart';

/// Tras borrar los datos, quien vuelve a añadir su lista a mano y después
/// restaura la copia no puede acabar con la lista dos veces.
void main() {
  final env = BackupEnv();
  setUp(env.setUp);
  tearDown(env.tearDown);

  const old = '1767190000000_0';
  const here = '1767199999999_0';
  final start = DateTime.now().add(const Duration(days: 2));

  Playlist list(
    String id, {
    PlaylistType type = PlaylistType.xtream,
    String url = 'http://tv.example:8080',
    String? user = 'ana',
    String name = 'Salón',
  }) =>
      Playlist(
        id: id,
        name: name,
        type: type,
        url: url,
        username: user,
        password: user == null ? null : 'secreta',
        createdAt: DateTime(2026),
      );

  Future<void> watch(String playlist, String stream, int ms) => env.db
      .into(env.db.watchHistories)
      .insertOnConflictUpdate(WatchHistoriesCompanion.insert(
        playlistId: playlist,
        contentType: ContentType.vod,
        streamId: stream,
        watchDuration: Value(ms),
        lastWatched: DateTime(2026, 3, 4),
        title: stream,
      ));

  Future<void> favorite(String id, String playlist, String stream) => env.db
      .into(env.db.favorites)
      .insert(FavoritesCompanion.insert(
        id: id,
        playlistId: playlist,
        contentType: ContentType.vod.index,
        streamId: stream,
        name: stream,
      ));

  Future<Uint8List> copyThenAddAgain({
    Playlist? before,
    Playlist? after,
    bool open = false,
  }) async {
    await PlaylistService.savePlaylist(before ?? list(old));
    await watch(old, '10', 1000);
    await favorite('f1', old, '20');
    await favorite('f2', old, '21');
    await env.db.upsertReminder(RemindersCompanion.insert(
      id: '$old:canal:${start.millisecondsSinceEpoch}',
      channelId: 'canal',
      playlistId: old,
      title: 'Partido',
      start: start,
      notificationId: 7,
    ));
    await userAgentBySource.of(old).write('Agente/1');
    await EpgSettings.setManual(old, 'canal', 'guia');
    await UserPreferences.setLastPlaylist(old);
    final bytes = open
        ? await BackupService.exportOutside()
        : await BackupService.exportBackupBytes();
    await env.wipe();
    await PlaylistService.savePlaylist(
        after ?? list(here, url: 'http://TV.example:8080/', name: 'A mano'));
    await watch(here, '11', 2000);
    await favorite('f9', here, '20');
    return bytes;
  }

  for (final strategy in BackupMergeStrategy.values) {
    test('${strategy.name}: una sola lista, con todo lo de la copia', () async {
      final report = await BackupService.importBackupBytes(
        await copyThenAddAgain(),
        strategy: strategy,
      );
      final keep = strategy == BackupMergeStrategy.keepLocal;
      final replace = strategy == BackupMergeStrategy.replace;
      expect((report.created, report.updated, report.skipped, report.removed),
          keep ? (0, 0, 1, 0) : (0, 1, 0, 0));

      final lists = await PlaylistService.getPlaylists();
      expect(lists.single.id, here);
      expect(lists.single.name, keep ? 'A mano' : 'Salón');
      expect(lists.single.password, 'secreta');

      final history = await env.db.select(env.db.watchHistories).get();
      expect({for (final h in history) h.playlistId}, {here});
      expect({for (final h in history) h.streamId},
          replace ? {'10'} : {'10', '11'});
      final favorites = await env.db.getAllFavorites();
      expect({for (final f in favorites) f.playlistId}, {here});
      expect([for (final f in favorites) f.streamId]..sort(), ['20', '21'],
          reason: 'lo marcado en los dos sitios no se repite');
      final reminder = (await env.db.getAllReminders()).single;
      expect(reminder.id, startsWith('$here:'));
      expect(reminder.playlistId, here);

      expect(await userAgentBySource.of(here).read(), 'Agente/1');
      expect(await userAgentBySource.of(old).read(), isEmpty);
      expect(await EpgSettings.manual(here), {'canal': 'guia'});
      expect(await UserPreferences.getLastPlaylist(), here);
    });
  }

  group('copia sin contraseña, que no dice de qué cuenta es', () {
    for (final strategy in BackupMergeStrategy.values) {
      test('${strategy.name}: mismo nombre, una sola lista y con acceso',
          () async {
        await BackupService.importBackupBytes(
          await copyThenAddAgain(
              open: true, after: list(here, name: ' salón', url: 'http://n.example')),
          strategy: strategy,
        );
        final p = (await PlaylistService.getPlaylists()).single;
        expect((p.id, p.url, p.username, p.password),
            (here, 'http://n.example', 'ana', 'secreta'));
        final favorites = await env.db.getAllFavorites();
        expect({for (final f in favorites) f.playlistId}, {here});
        expect([for (final f in favorites) f.streamId]..sort(), ['20', '21']);
        final history = await env.db.select(env.db.watchHistories).get();
        expect({for (final h in history) h.playlistId}, {here});
        expect(await UserPreferences.getLastPlaylist(), here);
      });
    }

    test('una lista que se llama como su dirección también se reconoce',
        () async {
      const url = 'http://tv.example/get.php?username=ana&password=secreta';
      Playlist m3u(String id) =>
          list(id, type: PlaylistType.m3u, url: url, user: null, name: url);
      await BackupService.importBackupBytes(await copyThenAddAgain(
          open: true, before: m3u(old), after: m3u(here)));
      expect((await PlaylistService.getPlaylists()).single.url, url);
    });

    test('con otro nombre, otro tipo o dos que se llaman igual no se adivina',
        () async {
      Future<int> lists(List<Playlist> copy, List<Playlist> local) async {
        await env.wipe();
        for (final p in copy) {
          await PlaylistService.savePlaylist(p);
        }
        final bytes = await BackupService.exportOutside();
        await env.wipe();
        for (final p in local) {
          await PlaylistService.savePlaylist(p);
        }
        await BackupService.importBackupBytes(bytes);
        return (await PlaylistService.getPlaylists()).length;
      }

      expect(await lists([list(old)], [list(here, name: 'Cocina')]), 2);
      expect(
          await lists([list(old)],
              [list(here, type: PlaylistType.m3u, user: null)]),
          2);
      expect(await lists([list(old)], [list(here), list('${here}1')]), 3);
      expect(await lists([list(old), list('${old}1')], [list(here)]), 3);
    });
  });

  test('deshacer devuelve la lista como estaba', () async {
    final bytes = await copyThenAddAgain();
    final before = await env.dump();
    await BackupService.importBackupBytes(bytes);
    await BackupService.undoLastRestore();
    expect(await env.dump(), before);
  });

  test('dos listas que ya estaban repetidas en la copia no se pierden',
      () async {
    await PlaylistService.savePlaylist(list(old));
    await PlaylistService.savePlaylist(list('1767190000001_1', name: 'Otra'));
    final bytes = await BackupService.exportBackupBytes();
    await env.wipe();
    await PlaylistService.savePlaylist(list(here));
    await BackupService.importBackupBytes(bytes);
    expect(await PlaylistService.getPlaylists(), hasLength(2));
  });

  test('otra cuenta del mismo servidor, u otro archivo, es otra lista',
      () async {
    await BackupService.importBackupBytes(await copyThenAddAgain(
      after: list(here, user: 'luis', name: 'Luis'),
    ));
    expect(await PlaylistService.getPlaylists(), hasLength(2));
  });

  group('la misma cuenta', () {
    test('Xtream: servidor sin distinguir mayúsculas, barra final ni http(s)',
        () {
      final a = accountOf(list('a', url: 'http://tv.example'));
      expect(a, isNotNull);
      expect(accountOf(list('b', url: 'https://TV.example/ ')), a);
      expect(accountOf(list('b', url: 'http://tv.example:8080')), isNot(a));
      expect(accountOf(list('b', url: 'http://tv.example', user: 'Ana')),
          isNot(a));
      expect(accountOf(list('b', url: 'http://tv.example', user: null)),
          isNull);
    });

    test('M3U: la dirección entera; un archivo nunca se da por igual', () {
      Playlist m3u(String url) => list('a', type: PlaylistType.m3u, url: url);
      final a = accountOf(m3u('http://tv.example/get.php?u=ana'));
      expect(accountOf(m3u('http://tv.example/get.php?u=ana')), a);
      expect(accountOf(m3u('http://tv.example/get.php?u=luis')), isNot(a));
      expect(accountOf(m3u('canales.m3u')), isNull);
    });
  });
}
