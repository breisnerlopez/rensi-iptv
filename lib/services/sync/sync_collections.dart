import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/favorite.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/backup/source_references.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/groups/group_private.dart';
import 'package:rensi_iptv/services/history_received.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/sync/merge_rules.dart';
import 'package:rensi_iptv/services/tmdb_wishlist_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/utils/source_privacy.dart';
import 'package:uuid/uuid.dart';

/// Una familia de elementos que viaja entre aparatos.
abstract class SyncCollection {
  String get name;

  /// Todo lo que hay, sin recortes.
  Future<SyncContents> read(SyncSources sources);

  /// Aplica los cambios y devuelve los que de verdad quedaron puestos. Lo que
  /// no se pueda poner (falta su fuente) se intentará la próxima vez.
  Future<Set<String>> apply(SyncRecords changes, SyncSources sources);

  /// Si dos contenidos son el mismo para el usuario. Solo debe mirar lo que
  /// [apply] escribe de verdad: con cualquier otra cosa los aparatos se
  /// corregirían sin fin.
  bool same(Map<String, dynamic> a, Map<String, dynamic> b) =>
      jsonEncode(a) == jsonEncode(b);

  /// Si [key] es de una fuente que está en este aparato. Lo de una fuente que
  /// se quitó no se da por borrado: vuelve si se vuelve a añadir.
  bool belongs(String key, SyncSources sources) => true;

  /// La fuente de [key], o null si no cuelga de ninguna.
  String? sourceOf(String key) => null;

  /// Si lo quitado aquí vuelve cuando cambia en otro aparato.
  bool get returns => true;

  /// Fecha de lo que se ve por primera vez y no debe imponerse a los demás.
  int? get firstSeenAt => null;

  /// Cuántos elementos, los más recientes, se publican. Es un límite de tamaño
  /// del archivo: lo que no cabe no se da por borrado.
  int? get publishLimit => null;

  void announce() {}
}

/// Lo que hay en el aparato. [incomplete] son las fuentes cuyo catálogo no
/// permite reconocer todo ahora mismo: en ellas, que falte algo no dice nada.
class SyncContents {
  const SyncContents(this.items, [this.incomplete = const {}]);
  final Map<String, SyncLocalItem> items;
  final Set<String> incomplete;
}

/// Las fuentes de este aparato. El identificador de una lista es distinto en
/// cada uno: lo común es su dirección y su usuario.
class SyncSources {
  SyncSources(this.playlists, {this.skewMs = 0}) {
    for (final p in playlists) {
      final key = sourceKey(p);
      _byKey.putIfAbsent(key, () => p);
      (_allByKey[key] ??= []).add(p.id);
      _keyOf[p.id] = key;
    }
  }

  static Future<SyncSources> load({int skewMs = 0}) async =>
      SyncSources(await PlaylistService.getPlaylists(), skewMs: skewMs);

  final List<Playlist> playlists;

  /// Lo que hay que sumar a la hora de este aparato para tener la de Google.
  final int skewMs;

  final _allByKey = <String, List<String>>{};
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

  /// Todas las listas de este aparato que son esa misma fuente.
  List<String> idsOf(String key) =>
      _shared.contains(key) ? [key] : _allByKey[key] ?? const [];

  /// Qué lista es cada fuente, para notar que se quitó y se volvió a añadir.
  Map<String, String> get ids =>
      {for (final e in _byKey.entries) e.key: e.value.id};

  bool has(String key) => idOf(key) != null;

  int toShared(DateTime local) => local.millisecondsSinceEpoch + skewMs;
  DateTime toLocal(int shared) =>
      DateTime.fromMillisecondsSinceEpoch(shared - skewMs);

  bool isM3u(String key) => _byKey[key]?.type == PlaylistType.m3u;
}

String _part(String key, int i) => key.split('|')[i];

AppDatabase get _db => getIt<AppDatabase>();

SourceReferences get _references => SourceReferences(_db);

/// Los identificadores de los elementos de una lista M3U se inventan al leerla
/// y no coinciden entre aparatos; la huella de su dirección sí.
Future<Map<String, String>> _m3uUrls(Set<String> ids) async {
  final out = <String, String>{};
  for (final chunk in _chunks(ids)) {
    final rows =
        await (_db.select(_db.m3uItems)..where((t) => t.id.isIn(chunk))).get();
    for (final r in rows) {
      out[r.id] = SourcePrivacy.mark(r.url);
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
  static const collection = 'history';

  @override
  String get name => collection;

  @override
  int get publishLimit => 3000;

  /// La clave de una entrada, o null si no se puede saber.
  static Future<String?> keyOf(
      SyncSources sources, String playlistId, String streamId) async {
    final source = sources.keyOf(playlistId);
    if (source == null) return null;
    final id = sources.isM3u(source)
        ? (await _m3uUrls({streamId}))[streamId]
        : SourcePrivacy.mark(streamId);
    return id == null ? null : '$source|${_encode(id)}';
  }

  @override
  Future<SyncContents> read(SyncSources sources) async {
    final rows = await (_db.select(_db.watchHistories)
          ..where((t) => t.contentType
              .equalsValue(ContentType.liveStream)
              .not())
          ..orderBy([(t) => OrderingTerm.asc(t.lastWatched)]))
        .get();
    final all = [for (final r in rows) WatchHistory.fromDrift(r)];
    bool m3u(WatchHistory h) => sources.isM3u(sources.keyOf(h.playlistId) ?? '');
    final urls = await _m3uUrls({
      for (final h in all)
        if (m3u(h)) h.streamId,
    });
    final out = <String, SyncLocalItem>{};
    final incomplete = <String>{};
    // Lo de una sesión que pasó a incógnito a mitad: el historial viaja a mis
    // otros aparatos, y con él la marca de que no se comparte con el grupo.
    final private = await GroupPrivateSessions.read();
    // De la más antigua a la más reciente: si la misma fuente está dos veces,
    // queda lo último visto.
    for (final h in all) {
      final source = sources.keyOf(h.playlistId);
      if (source == null) continue;
      final until =
          private[GroupPrivateSessions.idOf(h.playlistId, h.streamId)];
      final hidden = until != null &&
          h.lastWatched.millisecondsSinceEpoch <= until;
      final id =
          m3u(h) ? urls[h.streamId] : SourcePrivacy.mark(h.streamId);
      if (id == null) {
        // Los identificadores M3U cambian al recargar la lista.
        incomplete.add(source);
        continue;
      }
      out['$source|${_encode(id)}'] = (
        // Sin fecha propia: la marca puede ponerse sin que la fila cambie, y
        // así llega igual a los demás (la primera vez cuenta como cambio de
        // ahora; después ya no difiere).
        at: hidden ? null : sources.toShared(h.lastWatched),
        data: {
          if (hidden) 'g': 1,
          't': h.contentType.index,
          'n': SourcePrivacy.text(h.title) ?? '',
          if (SourcePrivacy.image(h.imagePath) case final i?) 'i': i,
          // El de una lista M3U también se inventa en cada aparato.
          if (h.seriesId case final s? when !m3u(h))
            's': SourcePrivacy.mark(s),
          'p': h.watchDuration?.inMilliseconds ?? 0,
          'd': h.totalDuration?.inMilliseconds ?? 0,
          if (h.containerExtension case final x?
              when RegExp(r'^\w{1,8}$').hasMatch(x))
            'x': x,
          if (h.watchedAt != null)
            'w': sources.toShared(h.watchedAt!),
        },
      );
    }
    return SyncContents(out, incomplete);
  }

  @override
  String sourceOf(String key) => _part(key, 0);

  @override
  bool belongs(String key, SyncSources sources) => sources.has(_part(key, 0));

  @override
  Future<Set<String>> apply(SyncRecords changes, SyncSources sources) async {
    final keys = changes.keys.where((k) => sources.has(_part(k, 0))).toList();
    final ids = await _references.find(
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
      final id = sources.isM3u(source) ? ids[(playlistId, raw)]?.id : raw;
      if (id == null) continue;
      final r = changes[k]!, d = r.data;
      if (d == null || !r.isAlive) {
        for (final p in sources.idsOf(source)) {
          await service.deleteWatchHistory(
              p, sources.isM3u(source) ? ids[(p, raw)]?.id ?? id : id);
        }
      } else {
        final type = d['t'];
        if (type is! int || type < 0 || type >= ContentType.values.length) {
          continue;
        }
        final existing = await service.getWatchHistory(playlistId, id);
        final series = d['s'] as String? ?? existing?.seriesId;
        final at = sources.toLocal(r.at);
        // Antes de guardarla: quien la vea ya sabe que no es de aquí.
        if (existing == null ||
            existing.lastWatched.difference(at).inSeconds != 0) {
          HistoryReceived([(playlistId: playlistId, at: at)]).emit();
        }
        await service.saveWatchHistory(WatchHistory(
          playlistId: playlistId,
          contentType: ContentType.values[type],
          streamId: id,
          seriesId: series,
          watchDuration: Duration(milliseconds: d['p'] as int? ?? 0),
          totalDuration: Duration(milliseconds: d['d'] as int? ?? 0),
          lastWatched: at,
          imagePath: d['i'] as String? ??
              existing?.imagePath ??
              await _references.image(playlistId, ContentType.values[type], id,
                  series: series),
          title: d['n'] as String? ?? '',
          containerExtension: d['x'] as String?,
          providerId: existing?.providerId,
          watchedAt: switch (d['w']) {
            final int at => sources.toLocal(at),
            _ => null,
          },
        ));
        // Vista en incógnito en otro aparato mío: aquí tampoco se comparte.
        if (d['g'] == 1) {
          for (final p in sources.idsOf(source)) {
            await GroupPrivateSessions.mark(p, id, at);
          }
        }
      }
      done.add(k);
    }
    return done;
  }

  @override
  void announce() => EventBus().emit('history_changed', null);
}

class FavoritesSync extends SyncCollection {
  static const collection = 'favorites';

  @override
  String get name => collection;

  static String keyOf(String source, Favorite f) => '$source|'
      '${f.contentType.index}|${_encode(SourcePrivacy.mark(f.streamId))}|'
      '${_encode(SourcePrivacy.mark(f.episodeId ?? ''))}';

  @override
  Future<SyncContents> read(SyncSources sources) async => SyncContents({
        // Si la misma fuente está dos veces, queda el último.
        for (final f in (await _db.getAllFavorites())
          ..sort((a, b) => a.updatedAt.compareTo(b.updatedAt)))
          if (sources.keyOf(f.playlistId) case final source?)
            keyOf(source, f): (
              at: sources.toShared(f.updatedAt),
              data: {
                'n': SourcePrivacy.text(f.name) ?? '',
                if (SourcePrivacy.image(f.imagePath) case final i?) 'i': i,
                'c': sources.toShared(f.createdAt),
              },
            ),
      });

  @override
  String sourceOf(String key) => _part(key, 0);

  @override
  bool belongs(String key, SyncSources sources) => sources.has(_part(key, 0));

  @override
  Future<Set<String>> apply(SyncRecords changes, SyncSources sources) async {
    final local = <String, List<Favorite>>{};
    for (final f in (await _db.getAllFavorites())
      ..sort((a, b) => a.updatedAt.compareTo(b.updatedAt))) {
      final source = sources.keyOf(f.playlistId);
      if (source != null) (local[keyOf(source, f)] ??= []).add(f);
    }
    final keys = changes.keys.where((k) => sources.has(_part(k, 0))).toList();
    // En M3U el favorito se guarda por dirección, pero enlaza con el elemento.
    final ids = await _references.find(
      {
        for (final k in keys)
          if (sources.isM3u(_part(k, 0))) _decode(_part(k, 2)),
      },
      {for (final p in sources.playlists) p.id},
    );
    final done = <String>{};
    for (final k in keys) {
      final r = changes[k]!, d = r.data, mine = local[k]?.last;
      if (d == null || !r.isAlive) {
        final gone = local[k] ?? const <Favorite>[];
        SavedReceived(goneFavorites: {for (final f in gone) _rowOf(f)}).emit();
        for (final f in gone) {
          await _db.deleteFavorite(f.id);
        }
        done.add(k);
        continue;
      }
      final source = _part(k, 0), playlistId = sources.idOf(source)!;
      final stream = _decode(_part(k, 2)), episode = _decode(_part(k, 3));
      final type = int.parse(_part(k, 1));
      if (type < 0 || type >= ContentType.values.length) continue;
      final m3u = ids[(playlistId, stream)];
      if (sources.isM3u(source) && m3u == null) continue;
      final at = sources.toLocal(r.at);
      final saved = Favorite(
        id: mine?.id ?? const Uuid().v4(),
        playlistId: playlistId,
        contentType: ContentType.values[type],
        streamId: m3u?.url ?? stream,
        episodeId: episode.isEmpty ? null : episode,
        m3uItemId: m3u?.id,
        name: d['n'] as String? ?? '',
        imagePath: d['i'] as String? ??
            mine?.imagePath ??
            await _references.image(
                playlistId, ContentType.values[type], m3u?.id ?? stream),
        createdAt: d['c'] is int
            ? sources.toLocal(d['c'] as int)
            : at,
        updatedAt: at,
      );
      // Antes de guardarlo: quien lo vea ya sabe que no es de aquí.
      SavedReceived(favorites: [
        (row: _rowOf(saved), at: saved.createdAt, had: mine?.createdAt),
      ]).emit();
      await _db.restoreFavorite(saved);
      done.add(k);
    }
    return done;
  }

  static String _rowOf(Favorite f) =>
      '${f.playlistId}|${f.contentType.name}|${f.streamId}';

  @override
  void announce() => EventBus().emit('favorites_changed', null);
}

class WishlistSync extends SyncCollection {
  static const collection = 'wishlist';

  @override
  String get name => collection;

  /// Está o no está. La ficha (nota, textos en el idioma de la app) es de cada
  /// aparato y no es un cambio del usuario.
  @override
  bool same(Map<String, dynamic> a, Map<String, dynamic> b) => true;

  static String keyOf(TmdbSearchResult r) => '${r.mediaType.name}|${r.id}';
  static String _wishOf(TmdbSearchResult r) => '${r.id}|${r.mediaType.name}';

  @override
  Future<SyncContents> read(SyncSources sources) async => SyncContents({
        for (final r in await TmdbWishlistService.getItems())
          keyOf(r): (at: null, data: r.toJson()),
      });

  @override
  Future<Set<String>> apply(SyncRecords changes, SyncSources sources) async {
    // Los nuevos van delante, como al añadirlos a mano: del más antiguo al más
    // reciente.
    final ordered = changes.entries.toList()
      ..sort((a, b) => a.value.stamp.compareTo(b.value.stamp));
    final done = <String>{};
    for (final MapEntry(:key, :value) in ordered) {
      final items = {
        for (final r in await TmdbWishlistService.getItems()) keyOf(r): r,
      };
      final mine = items[key], data = value.data;
      if (data == null || !value.isAlive) {
        if (mine != null) {
          SavedReceived(goneWishes: {_wishOf(mine)}).emit();
          await TmdbWishlistService.remove(mine);
        }
      } else if (mine == null) {
        try {
          final wish = TmdbSearchResult.fromJson(data);
          SavedReceived(wishes: {_wishOf(wish)}).emit();
          await TmdbWishlistService.toggle(wish);
        } catch (_) {
          continue;
        }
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
  Future<SyncContents> read(SyncSources sources) async {
    final all = await UserPreferences.exportSettings();
    return SyncContents({
      for (final k in UserPreferences.driveSyncedKeys)
        if (all[k] case final v?
            when SourcePrivacy.setting(v) != null &&
                !(PrefsRegistry.find(k)?.isAccount ?? false))
          k: (at: null, data: {'v': v}),
    });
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
    // Una versión distinta de la app puede no admitir un valor: entonces no
    // consta como puesto, y el de aquí no pasa por un cambio nuevo.
    final now = await UserPreferences.exportSettings();
    return {
      for (final e in values.entries)
        if (jsonEncode(now[e.key]) == jsonEncode(e.value)) e.key,
    };
  }
}
