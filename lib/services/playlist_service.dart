import '../models/playlist_model.dart';
import 'backup/upgrade_guard.dart';
import 'playlist_secrets_service.dart';
import 'database_service.dart';
import 'download_service.dart';
import 'event_bus.dart';
import 'tv_home_service.dart';

class PlaylistService {
  static final Map<String, Playlist> _hydratedCache = {};

  static Future<void> savePlaylist(Playlist playlist) async {
    // Las credenciales van fuera de la base: sin ella no deben cambiar.
    UpgradeGuard.ensureWritable();
    await PlaylistSecretsService.save(playlist);
    _hydratedCache[playlist.id] = playlist;
    await DatabaseService.savePlaylist(playlist.withoutSecrets());
    _changed();
  }

  static Future<List<Playlist>> getPlaylists() async {
    final playlists = await DatabaseService.getPlaylists();
    return _hydrateAll(playlists);
  }

  static Future<void> deletePlaylist(String id) async {
    UpgradeGuard.ensureWritable();
    await PlaylistSecretsService.delete(id);
    _hydratedCache.remove(id);
    // Reap the playlist's offline downloads (files on disk + rows) BEFORE the
    // DB cascade removes the rows — otherwise the downloaded files would be
    // orphaned on disk forever. Best-effort: a failure here (plugin/file IO)
    // must never block deleting the playlist itself.
    try {
      await DownloadService.instance.deleteDownloadsForPlaylist(id);
    } catch (_) {}
    // Its cards would stay on the TV's home screen (no-op elsewhere). First, or
    // a process killed in between would leave them there.
    await TvHomeService.instance.playlistDeleted(id);
    await DatabaseService.deletePlaylist(id);
    _changed();
  }

  static void _changed() => EventBus().emit('playlists_changed', null);

  static Future<void> updatePlaylist(Playlist playlist) async {
    UpgradeGuard.ensureWritable();
    await PlaylistSecretsService.save(playlist);
    _hydratedCache[playlist.id] = playlist;
    await DatabaseService.updatePlaylist(playlist.withoutSecrets());
    _changed();
  }

  static Future<Playlist?> getPlaylistById(String id) async {
    final cached = _hydratedCache[id];
    if (cached != null) return cached;
    final playlist = await DatabaseService.getPlaylistById(id);
    if (playlist == null) return null;
    final hydrated = await _hydrateAndMigrate(playlist);
    _hydratedCache[id] = hydrated;
    return hydrated;
  }

  static Future<List<Playlist>> getXStreamPlaylists() async {
    final playlists = await DatabaseService.getPlaylistsByType(
      PlaylistType.xtream,
    );
    return _hydrateAll(playlists);
  }

  static Future<List<Playlist>> getM3UPlaylists() async {
    final playlists = await DatabaseService.getPlaylistsByType(
      PlaylistType.m3u,
    );
    return _hydrateAll(playlists);
  }

  /// Las ya leídas, con sus claves y sin esperar.
  static Iterable<Playlist> get loaded => _hydratedCache.values;

  static void invalidateCache() {
    _hydratedCache.clear();
  }

  static Future<List<Playlist>> _hydrateAll(List<Playlist> playlists) async {
    final hydrated = await Future.wait(playlists.map(_hydrateAndMigrate));
    for (final playlist in hydrated) {
      _hydratedCache[playlist.id] = playlist;
    }
    return hydrated;
  }

  static Future<Playlist> _hydrateAndMigrate(Playlist playlist) async {
    final cached = _hydratedCache[playlist.id];
    if (cached != null) return cached;

    final hasLegacySecrets = playlist.url != null ||
        playlist.username != null ||
        playlist.password != null;

    if (hasLegacySecrets) {
      final alreadyMigrated = await PlaylistSecretsService.hasMigrated();
      if (!alreadyMigrated) {
        await PlaylistSecretsService.migrateLegacyIfNeeded(playlist);
      }
      await DatabaseService.updatePlaylist(playlist.withoutSecrets());
    }

    return PlaylistSecretsService.hydrate(playlist);
  }

  static Future<void> completeMigration() async {
    await PlaylistSecretsService.markMigrated();
  }
}
