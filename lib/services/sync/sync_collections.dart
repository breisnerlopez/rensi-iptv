import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/favorite.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/sync/merge_rules.dart';
import 'package:rensi_iptv/services/tmdb_wishlist_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:uuid/uuid.dart';

/// Una familia de elementos que viaja entre aparatos.
abstract class SyncCollection {
  String get name;

  Future<Map<String, SyncLocalItem>> read(SyncSources sources);

  /// Aplica los cambios y devuelve los que de verdad quedaron puestos. Lo que
  /// no se pueda poner (falta su fuente) se intentará la próxima vez.
  Future<Set<String>> apply(SyncRecords changes, SyncSources sources);

  /// Si [key] es de una fuente que está en este aparato. Lo de una fuente que
  /// se quitó no se da por borrado: vuelve si se vuelve a añadir.
  bool belongs(String key, SyncSources sources) => true;

  /// Si la ausencia de un elemento es una baja que deba llegar a los demás.
  bool get deletionsTravel => true;

  /// Fecha de lo que se ve por primera vez sin fecha propia.
  int? get firstSeenAt => null;

  void announce() {}
}

/// Las fuentes de este aparato. El identificador de una lista es distinto en
/// cada uno: lo común es su dirección y su usuario.
class SyncSources {
  SyncSources(this.playlists) {
    for (final p in playlists) {
      _byKey.putIfAbsent(sourceKey(p), () => p);
      _keyOf[p.id] = sourceKey(p);
    }
  }

  static Future<SyncSources> load() async =>
      SyncSources(await PlaylistService.getPlaylists());

  final List<Playlist> playlists;
  final _byKey = <String, Playlist>{};
  final _keyOf = <String, String>{};

  /// Particiones del historial que no son una lista pero valen en cualquier
  /// aparato: los identificadores de Drive son los mismos.
  static const _shared = {'__drive__'};

  static String sourceKey(Playlist p) => _hash([
        p.type.name,
        (p.url ?? '').trim().toLowerCase().replaceAll(RegExp(r'/+$'), ''),
        p.username ?? '',
      ]);

  static String _hash(List<String> parts) => sha256
      .convert(utf8.encode(jsonEncode(parts)))
      .toString()
      .substring(0, 16);

  String? keyOf(String playlistId) =>
      _shared.contains(playlistId) ? playlistId : _keyOf[playlistId];

  String? idOf(String key) =>
      _shared.contains(key) ? key : _byKey[key]?.id;

  bool has(String key) => idOf(key) != null;

  bool isM3u(String key) => _byKey[key]?.type == PlaylistType.m3u;
}

String _part(String key, int i) => key.split('|')[i];

AppDatabase get _db => getIt<AppDatabase>();

/// Los identificadores de los elementos de una lista M3U se inventan al leerla
/// y no coinciden entre aparatos; su dirección sí.
Future<Map<String, String>> _m3uUrls(Set<String> ids) async {
  final out = <String, String>{};
  for (final chunk in _chunks(ids)) {
    final rows =
        await (_db.select(_db.m3uItems)..where((t) => t.id.isIn(chunk))).get();
    for (final r in rows) {
      out[r.id] = r.url;
    }
  }
  return out;
}

Future<Map<(String, String), String>> _m3uIds(
  Set<String> urls,
  Set<String> playlistIds,
) async {
  final out = <(String, String), String>{};
  for (final chunk in _chunks(urls)) {
    final rows = await (_db.select(_db.m3uItems)
          ..where((t) => t.url.isIn(chunk) & t.playlistId.isIn(playlistIds)))
        .get();
    for (final r in rows) {
      out[(r.playlistId, r.url)] = r.id;
    }
  }
  return out;
}

Iterable<List<String>> _chunks(Set<String> all) sync* {
  final list = all.toList();
  for (var i = 0; i < list.length; i += 500) {
    yield list.sublist(i, i + 500 > list.length ? list.length : i + 500);
  }
}

String _encode(String s) => Uri.encodeComponent(s);
String _decode(String s) => Uri.decodeComponent(s);

class HistorySync extends SyncCollection {
  @override
  String get name => 'history';

  static const _max = 3000;

  @override
  Future<Map<String, SyncLocalItem>> read(SyncSources sources) async {
    final rows = await (_db.select(_db.watchHistories)
          ..where((t) => t.contentType
              .equalsValue(ContentType.liveStream)
              .not())
          ..orderBy([(t) => OrderingTerm.desc(t.lastWatched)])
          ..limit(_max))
        .get();
    final all = [for (final r in rows) WatchHistory.fromDrift(r)];
    bool m3u(WatchHistory h) => sources.isM3u(sources.keyOf(h.playlistId) ?? '');
    final urls = await _m3uUrls({
      for (final h in all)
        if (m3u(h)) h.streamId,
    });
    final out = <String, SyncLocalItem>{};
    for (final h in all) {
      final source = sources.keyOf(h.playlistId);
      final id = m3u(h) ? urls[h.streamId] : h.streamId;
      if (source == null || id == null) continue;
      out['$source|${_encode(id)}'] = (
        at: h.lastWatched.millisecondsSinceEpoch,
        data: {
          't': h.contentType.index,
          'n': h.title,
          if (h.imagePath != null) 'i': h.imagePath,
          // El de una lista M3U también se inventa en cada aparato.
          if (h.seriesId != null && !m3u(h)) 's': h.seriesId,
          'p': h.watchDuration?.inMilliseconds ?? 0,
          'd': h.totalDuration?.inMilliseconds ?? 0,
          if (h.containerExtension != null) 'x': h.containerExtension,
        },
      );
    }
    return out;
  }

  @override
  bool belongs(String key, SyncSources sources) => sources.has(_part(key, 0));

  @override
  Future<Set<String>> apply(SyncRecords changes, SyncSources sources) async {
    final keys = changes.keys.where((k) => sources.has(_part(k, 0))).toList();
    final ids = await _m3uIds(
      {
        for (final k in keys)
          if (sources.isM3u(_part(k, 0))) _decode(_part(k, 1)),
      },
      {for (final p in sources.playlists) p.id},
    );
    final service = WatchHistoryService();
    final done = <String>{};
    for (final k in keys) {
      final source = _part(k, 0), playlistId = sources.idOf(source)!;
      final raw = _decode(_part(k, 1));
      final id = sources.isM3u(source) ? ids[(playlistId, raw)] : raw;
      if (id == null) continue;
      final r = changes[k]!, d = r.data;
      if (d == null) {
        await service.deleteWatchHistory(playlistId, id);
      } else {
        final type = d['t'];
        if (type is! int || type < 0 || type >= ContentType.values.length) {
          continue;
        }
        final existing = await service.getWatchHistory(playlistId, id);
        await service.saveWatchHistory(WatchHistory(
          playlistId: playlistId,
          contentType: ContentType.values[type],
          streamId: id,
          seriesId: d['s'] as String? ?? existing?.seriesId,
          watchDuration: Duration(milliseconds: d['p'] as int? ?? 0),
          totalDuration: Duration(milliseconds: d['d'] as int? ?? 0),
          lastWatched: DateTime.fromMillisecondsSinceEpoch(r.at),
          imagePath: d['i'] as String?,
          title: d['n'] as String? ?? '',
          containerExtension: d['x'] as String?,
          providerId: existing?.providerId,
        ));
      }
      done.add(k);
    }
    return done;
  }

  @override
  void announce() => EventBus().emit('history_changed', null);
}

class FavoritesSync extends SyncCollection {
  @override
  String get name => 'favorites';

  static String _key(String source, Favorite f) => '$source|'
      '${f.contentType.index}|${_encode(f.streamId)}|${_encode(f.episodeId ?? '')}';

  @override
  Future<Map<String, SyncLocalItem>> read(SyncSources sources) async => {
        for (final f in await _db.getAllFavorites())
          if (sources.keyOf(f.playlistId) case final source?)
            _key(source, f): (
              at: f.updatedAt.millisecondsSinceEpoch,
              data: {
                'n': f.name,
                if (f.imagePath != null) 'i': f.imagePath,
                'c': f.createdAt.millisecondsSinceEpoch,
              },
            ),
      };

  @override
  bool belongs(String key, SyncSources sources) => sources.has(_part(key, 0));

  @override
  Future<Set<String>> apply(SyncRecords changes, SyncSources sources) async {
    final local = {
      for (final f in await _db.getAllFavorites())
        if (sources.keyOf(f.playlistId) case final source?) _key(source, f): f,
    };
    final keys = changes.keys.where((k) => sources.has(_part(k, 0))).toList();
    // En M3U el favorito se guarda por dirección, pero enlaza con el elemento.
    final ids = await _m3uIds(
      {
        for (final k in keys)
          if (sources.isM3u(_part(k, 0))) _decode(_part(k, 2)),
      },
      {for (final p in sources.playlists) p.id},
    );
    final done = <String>{};
    for (final k in keys) {
      final r = changes[k]!, d = r.data, mine = local[k];
      if (d == null) {
        if (mine != null) await _db.deleteFavorite(mine.id);
        done.add(k);
        continue;
      }
      final source = _part(k, 0), playlistId = sources.idOf(source)!;
      final stream = _decode(_part(k, 2)), episode = _decode(_part(k, 3));
      final type = int.parse(_part(k, 1));
      if (type < 0 || type >= ContentType.values.length) continue;
      final m3uId = ids[(playlistId, stream)];
      if (sources.isM3u(source) && m3uId == null) continue;
      final at = DateTime.fromMillisecondsSinceEpoch(r.at);
      await _db.restoreFavorite(Favorite(
        id: mine?.id ?? const Uuid().v4(),
        playlistId: playlistId,
        contentType: ContentType.values[type],
        streamId: stream,
        episodeId: episode.isEmpty ? null : episode,
        m3uItemId: m3uId,
        name: d['n'] as String? ?? '',
        imagePath: d['i'] as String?,
        createdAt: d['c'] is int
            ? DateTime.fromMillisecondsSinceEpoch(d['c'] as int)
            : at,
        updatedAt: at,
      ));
      done.add(k);
    }
    return done;
  }

  @override
  void announce() => EventBus().emit('favorites_changed', null);
}

class WishlistSync extends SyncCollection {
  @override
  String get name => 'wishlist';

  static String _key(TmdbSearchResult r) => '${r.mediaType.name}|${r.id}';

  @override
  Future<Map<String, SyncLocalItem>> read(SyncSources sources) async => {
        for (final r in await TmdbWishlistService.getItems())
          _key(r): (at: null, data: r.toJson()),
      };

  @override
  Future<Set<String>> apply(SyncRecords changes, SyncSources sources) async {
    // Los nuevos van delante, como al añadirlos a mano: del más antiguo al más
    // reciente.
    final ordered = changes.entries.toList()
      ..sort((a, b) => a.value.at.compareTo(b.value.at));
    final done = <String>{};
    for (final MapEntry(:key, :value) in ordered) {
      final items = {
        for (final r in await TmdbWishlistService.getItems()) _key(r): r,
      };
      final mine = items[key], data = value.data;
      if (data == null) {
        if (mine != null) await TmdbWishlistService.remove(mine);
      } else if (mine == null) {
        try {
          await TmdbWishlistService.toggle(TmdbSearchResult.fromJson(data));
        } catch (_) {
          continue;
        }
      }
      done.add(key);
    }
    return done;
  }
}

/// Fuentes. Solo se añaden: quitar una aquí no la quita en los demás aparatos
/// (arrastraría sus favoritos, historial y descargas). Dos con la misma
/// dirección y distinta contraseña se conservan las dos.
class PlaylistsSync extends SyncCollection {
  @override
  String get name => 'playlists';

  static String _key(Playlist p) => SyncSources._hash([
        SyncSources.sourceKey(p),
        p.password ?? '',
      ]);

  @override
  Future<Map<String, SyncLocalItem>> read(SyncSources sources) async => {
        for (final p in sources.playlists)
          _key(p): (
            at: null,
            data: {
              'n': p.name,
              't': p.type.name,
              'u': p.url,
              if (p.username != null) 'l': p.username,
              if (p.password != null) 'p': p.password,
            },
          ),
      };

  @override
  bool get deletionsTravel => false;

  @override
  Future<Set<String>> apply(SyncRecords changes, SyncSources sources) async {
    final mine = {for (final p in sources.playlists) _key(p): p};
    final done = <String>{};
    for (final MapEntry(:key, :value) in changes.entries) {
      final d = value.data;
      if (d == null) continue;
      final type =
          PlaylistType.values.where((t) => t.name == d['t']).firstOrNull;
      final url = d['u'], name = d['n'];
      if (type == null || url is! String || name is! String) continue;
      final old = mine[key];
      if (old != null) {
        await PlaylistService.updatePlaylist(old.copyWith(name: name));
      } else {
        await PlaylistService.savePlaylist(Playlist(
          id: const Uuid().v4(),
          name: name,
          type: type,
          url: url,
          username: d['l'] as String?,
          password: d['p'] as String?,
          createdAt: DateTime.now(),
        ));
      }
      done.add(key);
    }
    return done;
  }
}

/// Ajustes que son de la persona y no del aparato (idioma, idiomas de audio y
/// subtítulos, apariencia…).
class SettingsSync extends SyncCollection {
  @override
  String get name => 'settings';

  /// Un aparato que se suma adopta los ajustes de los demás en vez de
  /// imponerles los suyos.
  @override
  int get firstSeenAt => 1;

  @override
  bool get deletionsTravel => false;

  @override
  Future<Map<String, SyncLocalItem>> read(SyncSources sources) async {
    final all = await UserPreferences.exportSettings();
    return {
      for (final k in UserPreferences.driveSyncedKeys)
        if (all[k] case final v?) k: (at: null, data: {'v': v}),
    };
  }

  @override
  Future<Set<String>> apply(SyncRecords changes, SyncSources sources) async {
    final values = {
      for (final MapEntry(:key, :value) in changes.entries)
        if (UserPreferences.driveSyncedKeys.contains(key) &&
            value.data?['v'] != null)
          key: value.data!['v'],
    };
    await UserPreferences.importSettings(values);
    return values.keys.toSet();
  }
}
