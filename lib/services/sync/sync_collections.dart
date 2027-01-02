import 'dart:convert';
import 'dart:math' show max;

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/favorite.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/prefs/drive_prefs.dart';
import 'package:rensi_iptv/repositories/prefs/pref_key.dart';
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/backup/device_fit.dart';
import 'package:rensi_iptv/services/backup/source_references.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart' show castSourceKey;
import 'package:rensi_iptv/repositories/prefs/vivo_prefs.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/live/live_rules.dart';
import 'package:rensi_iptv/services/history_received.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/sync/history_origin.dart';
import 'package:rensi_iptv/services/sync/merge_rules.dart';
import 'package:rensi_iptv/services/tmdb_wishlist_service.dart';
import 'package:rensi_iptv/services/trakt/trakt_library.dart';
import 'package:rensi_iptv/services/trakt/trakt_store.dart';
import 'package:rensi_iptv/utils/adult_content.dart';
import 'package:rensi_iptv/utils/resume_position.dart';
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

  /// [key] como se escribe hoy: lo que otro aparato (o este, antes de
  /// actualizarse) guardó con la huella antigua de una fuente es el mismo
  /// elemento.
  String canonical(String key, SyncSources sources) {
    final source = sourceOf(key);
    if (source == null) return key;
    final now = sources.current(source);
    return now == source ? key : '$now${key.substring(source.length)}';
  }

  /// Si lo quitado aquí vuelve cuando cambia en otro aparato.
  bool get returns => true;

  /// Fecha de lo que se ve por primera vez y no debe imponerse a los demás.
  int? get firstSeenAt => null;

  /// Qué abarca la colección ahora mismo. Si cambia (más ajustes que antes),
  /// lo que aparece de golpe no son cambios del usuario: se trata como al
  /// sumarse ([firstSeenAt]).
  String get scope => '';

  /// De qué aparato viene cada cambio que se va a aplicar (clave → nombre).
  /// Lo pone la sincronización justo antes de [apply].
  Map<String, String> origins = const {};

  /// Claves que [apply] dejó sin guardar porque aquí no se pueden clasificar
  /// (hay algo bloqueado y el catálogo no las conoce). Este aparato no las
  /// tiene ni sabe si debería: tampoco las repite en su archivo.
  final withheld = <String>{};

  /// Cuánto se espera a poder clasificar algo recibido antes de descartarlo.
  static const withheldLife = Duration(days: 30);

  /// Si lo que lleva [r] ya esperó demasiado.
  bool expired(SyncRecord r, SyncSources sources) {
    final now = sources.now;
    return now != null && now - r.stamp > withheldLife.inMilliseconds;
  }

  /// La pasada terminó de guardarse: lo leído en [read] ya consta.
  Future<void> committed() async {}

  /// Claves que [apply] no pudo entender (un tipo que no toca, una clave mal
  /// formada). Se saltan sin tumbar el resto.
  final rejected = <String>{};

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
  SyncSources(this.playlists, {this.skewMs = 0, this.now}) {
    for (final p in playlists) {
      final key = sourceKey(p);
      _byKey.putIfAbsent(key, () => p);
      (_allByKey[key] ??= []).add(p.id);
      _keyOf[p.id] = key;
      _current.putIfAbsent(legacySourceKey(p), () => key);
    }
  }

  static Future<SyncSources> load({int skewMs = 0, int? now}) async =>
      SyncSources(await PlaylistService.getPlaylists(),
          skewMs: skewMs, now: now);

  /// La hora de esta pasada, en la de Google. Null: no se sabe (pruebas de
  /// una colección suelta) y nada caduca.
  final int? now;

  final List<Playlist> playlists;

  /// Lo que hay que sumar a la hora de este aparato para tener la de Google.
  final int skewMs;

  final _allByKey = <String, List<String>>{};
  final _byKey = <String, Playlist>{};
  final _keyOf = <String, String>{};

  /// Particiones del historial que no son una lista pero valen en cualquier
  /// aparato: los identificadores de Drive son los mismos.
  static const _shared = {'__drive__'};

  /// La huella de una fuente: la misma del envío por la red local
  /// ([castSourceKey]), para que los dos caminos hablen del mismo título con
  /// la misma clave. Una lista sin dirección (cargada de un archivo) no tiene
  /// esa huella y conserva la de antes.
  static String sourceKey(Playlist p) {
    final key = castSourceKey(url: p.url, username: p.username);
    return key.isEmpty ? legacySourceKey(p) : key;
  }

  /// La huella que escribían las versiones anteriores. Se sigue leyendo:
  /// [current] la pasa a la de ahora.
  static String legacySourceKey(Playlist p) => _hash([
        p.type.name,
        (p.url ?? '').trim().toLowerCase().replaceAll(RegExp(r'/+$'), ''),
        p.username ?? '',
      ]);

  static String _hash(List<String> parts) => sha256
      .convert(utf8.encode(jsonEncode(parts)))
      .toString()
      .substring(0, 16);

  /// Huella antigua → la de ahora, para las fuentes de este aparato.
  final _current = <String, String>{};

  /// [source] con la huella de ahora, si venía con la antigua.
  String current(String source) => _current[source] ?? source;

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

String? _text(Object? v) => v is String ? v : null;
int _whole(Object? v) => v is int ? v : 0;

/// Las claves de una fuente de este aparato y con la forma esperada. Las mal
/// formadas (otra versión, un archivo tocado a mano) van a [rejected].
List<String> _wellFormed(Iterable<String> keys, int parts, SyncSources sources,
    Set<String> rejected) {
  final out = <String>[];
  for (final k in keys) {
    try {
      final split = k.split('|');
      if (split.length != parts) throw const FormatException('clave');
      split.forEach(Uri.decodeComponent);
      if (sources.has(split.first)) out.add(k);
    } catch (_) {
      rejected.add(k);
    }
  }
  return out;
}

String _encode(String s) => Uri.encodeComponent(s);
String _decode(String s) => Uri.decodeComponent(s);

/// Lo que la privacidad dice de unos elementos: [private] no sale ni entra;
/// [unknown] no se pudo clasificar habiendo algo oculto o bloqueado: ni sale
/// ni entra hasta que se pueda (falla en cerrado; se vuelve a intentar).
typedef SyncPrivate = ({Set<String> private, Set<String> unknown});

/// Lo que no se cuenta a los otros aparatos ni se acepta de ellos: lo que
/// AQUÍ está en una categoría oculta, bloqueada o de adultos, o tiene título
/// de adultos. Es la misma regla del envío por la red local (`CastPrivacy`).
///
/// Lo que no está en el catálogo (se está recargando) no tiene categoría. Si
/// el usuario no oculta ni bloquea nada, no hay nada que proteger y sale. Si
/// oculta o bloquea algo, ni sale ni se guarda al recibirlo hasta que se
/// pueda clasificar: que falte aquí no borra nada en los demás.
class SyncPrivacy {
  final _known = <String, bool>{};
  String _signature = '';
  bool _guarded = false;
  DateTime _since = DateTime.fromMillisecondsSinceEpoch(0);

  static const _life = Duration(minutes: 30);

  /// Particiones que no son de un proveedor: no tienen categorías.
  static const _open = {'__drive__'};

  static String rowKey(WatchHistory h) =>
      '${h.playlistId}|${h.contentType.index}|${h.streamId}';

  static String favoriteKey(Favorite f) =>
      '${f.playlistId}|${f.contentType.index}|${f.streamId}|'
      '${f.episodeId ?? ''}';

  Future<Set<String>> _categories() async {
    final hidden = await UserPreferences.getHiddenCategories();
    final locked = await UserPreferences.getLockedCategories();
    // Canales ocultos o con candado de uno en uno (`LiveRules`).
    final channels = [
      await liveHiddenChannels.read(),
      await liveLockedChannels.read(),
    ];
    final signature = jsonEncode([hidden, locked, channels]);
    final now = DateTime.now();
    if (signature != _signature || now.difference(_since) > _life) {
      _known.clear();
      _signature = signature;
      _since = now;
    }
    _guarded = hidden.isNotEmpty ||
        locked.isNotEmpty ||
        channels.any((c) => c.length > 2);
    return {...hidden, ...locked};
  }

  /// Categorías de adultos por su nombre: `lista|tipo|categoría`.
  Future<Set<String>> _adultCategories() async => {
        for (final r in await _db
            .customSelect('SELECT playlist_id AS p, type AS t, '
                'category_id AS c, category_name AS n FROM categories')
            .get())
          if (isAdultCategory(r.read<String>('n')))
            '${r.read<String>('p')}|${r.read<String>('t')}|'
                '${r.read<String>('c')}',
      };

  /// Un episodio cuya serie nunca se abrió aquí no está en `episodes`, pero
  /// su serie sí está en el catálogo: se clasifica por ella.
  Future<void> _bySeries(List<WatchHistory> rows, Set<String> closed) async {
    final wanted = [
      for (final h in rows)
        if (h.contentType == ContentType.series &&
            (h.seriesId ?? '').isNotEmpty &&
            !_known.containsKey(rowKey(h)))
          h,
    ];
    if (wanted.isEmpty) return;
    final adult = await _adultCategories();
    final byPlaylist = <String, List<WatchHistory>>{};
    for (final h in wanted) {
      (byPlaylist[h.playlistId] ??= []).add(h);
    }
    for (final MapEntry(key: pid, value: list) in byPlaylist.entries) {
      final found = <String, bool>{};
      final series = _db.seriesStreams, m3u = _db.m3uSeries;
      for (final part in _chunks({for (final h in list) h.seriesId!})) {
        final q = _db.selectOnly(series)
          ..addColumns([series.seriesId, series.categoryId, series.name])
          ..where(series.playlistId.equals(pid) & series.seriesId.isIn(part));
        for (final r in await q.get()) {
          final c = r.read(series.categoryId);
          found[r.read(series.seriesId)!] = closed.contains(c) ||
              adult.contains('$pid|series|$c') ||
              isAdultTitle(r.read(series.name));
        }
        final q2 = _db.selectOnly(m3u)
          ..addColumns([m3u.seriesId, m3u.categoryId, m3u.name])
          ..where(m3u.playlistId.equals(pid) & m3u.seriesId.isIn(part));
        for (final r in await q2.get()) {
          final c = r.read(m3u.categoryId);
          found[r.read(m3u.seriesId)!] = closed.contains(c) ||
              adult.contains('$pid|series|$c') ||
              isAdultTitle(r.read(m3u.name));
        }
      }
      for (final h in list) {
        if (found[h.seriesId] case final p?) _known[rowKey(h)] = p;
      }
    }
  }

  /// Historial: [rowKey] de cada fila.
  Future<SyncPrivate> history(List<WatchHistory> rows) async {
    if (rows.isEmpty) return (private: const <String>{}, unknown: const <String>{});
    final closed = await _categories();
    final missing = [
      for (final h in rows)
        if (!_known.containsKey(rowKey(h))) h,
    ];
    if (missing.isNotEmpty) {
      final library =
          TraktLibrary(_db, TraktStore(MemoryTraktStorage()));
      // Lo que no se reconoce no se apunta: se volverá a mirar.
      for (final e in await library.resolve(missing)) {
        _known[rowKey(e.row)] = e.id.private;
      }
      await _bySeries(missing, closed);
    }
    final private = <String>{}, unknown = <String>{};
    for (final h in rows) {
      final key = rowKey(h), known = _known[key];
      if (isAdultTitle(h.title) || (known ?? false)) {
        private.add(key);
      } else if (known == null &&
          _guarded &&
          !_open.contains(h.playlistId)) {
        unknown.add(key);
      }
    }
    return (private: private, unknown: unknown);
  }

  /// Favoritos (canales, películas, series, episodios): [favoriteKey].
  Future<SyncPrivate> favorites(List<Favorite> rows) async {
    if (rows.isEmpty) return (private: const <String>{}, unknown: const <String>{});
    final closed = await _categories();
    final adult = await _adultCategories();
    bool hides(String pid, Iterable<String> types, String? category,
            {String? name, String? group}) =>
        closed.contains(category) ||
        types.any((t) => adult.contains('$pid|$t|$category')) ||
        isAdultCategory(group) ||
        isAdultTitle(name);

    // Clave → si es privado. Lo que no aparece no está en el catálogo.
    final seen = <String, bool>{};
    void note(String key, bool private) =>
        seen[key] = (seen[key] ?? false) || private;

    final byPlaylist = <String, List<Favorite>>{};
    for (final f in rows) {
      (byPlaylist[f.playlistId] ??= []).add(f);
    }
    for (final MapEntry(key: pid, value: list) in byPlaylist.entries) {
      // Canales ocultos o con candado de uno en uno.
      final rules = await LiveRules.load(pid);
      final channels = {...rules.hidden, ...rules.locked};
      Set<String> ids(ContentType type) => {
            for (final f in list)
              if (f.contentType == type) f.streamId,
          };
      final live = _db.liveStreams, vod = _db.vodStreams;
      final series = _db.seriesStreams, m3uSeries = _db.m3uSeries;
      final items = _db.m3uItems;
      final found = <(ContentType, String), bool>{};
      for (final part in _chunks(ids(ContentType.liveStream))) {
        final q = _db.selectOnly(live)
          ..addColumns([live.streamId, live.categoryId, live.name])
          ..where(live.playlistId.equals(pid) & live.streamId.isIn(part));
        for (final r in await q.get()) {
          final id = r.read(live.streamId)!;
          found[(ContentType.liveStream, id)] = channels.contains(id) ||
              hides(pid, const ['live'], r.read(live.categoryId),
                  name: r.read(live.name));
        }
      }
      for (final part in _chunks(ids(ContentType.vod))) {
        final q = _db.selectOnly(vod)
          ..addColumns([vod.streamId, vod.categoryId, vod.name])
          ..where(vod.playlistId.equals(pid) & vod.streamId.isIn(part));
        for (final r in await q.get()) {
          found[(ContentType.vod, r.read(vod.streamId)!)] = hides(
              pid, const ['vod'], r.read(vod.categoryId),
              name: r.read(vod.name));
        }
      }
      for (final part in _chunks(ids(ContentType.series))) {
        final q = _db.selectOnly(series)
          ..addColumns([series.seriesId, series.categoryId, series.name])
          ..where(series.playlistId.equals(pid) & series.seriesId.isIn(part));
        for (final r in await q.get()) {
          found[(ContentType.series, r.read(series.seriesId)!)] = hides(
              pid, const ['series'], r.read(series.categoryId),
              name: r.read(series.name));
        }
        final m = _db.selectOnly(m3uSeries)
          ..addColumns(
              [m3uSeries.seriesId, m3uSeries.categoryId, m3uSeries.name])
          ..where(m3uSeries.playlistId.equals(pid) &
              m3uSeries.seriesId.isIn(part));
        for (final r in await m.get()) {
          found[(ContentType.series, r.read(m3uSeries.seriesId)!)] = hides(
              pid, const ['series'], r.read(m3uSeries.categoryId),
              name: r.read(m3uSeries.name));
        }
      }
      // En una lista M3U el favorito guarda la dirección y enlaza al elemento.
      final byItem = <String, bool>{};
      final wanted = {
        for (final f in list) ...[f.streamId, if (f.m3uItemId != null) f.m3uItemId!],
      };
      for (final part in _chunks(wanted)) {
        final q = _db.selectOnly(items)
          ..addColumns([
            items.id,
            items.url,
            items.name,
            items.categoryId,
            items.groupTitle,
            items.groupName,
            items.tvgId,
          ])
          ..where(items.playlistId.equals(pid) &
              (items.id.isIn(part) | items.url.isIn(part)));
        for (final r in await q.get()) {
          final private = channels.contains(EpgChannelRef.m3uKey(
                  r.read(items.tvgId), r.read(items.name))) ||
              hides(
                pid,
                const ['live', 'vod', 'series'],
                r.read(items.categoryId),
                name: r.read(items.name),
                group: '${r.read(items.groupTitle) ?? ''} '
                    '${r.read(items.groupName) ?? ''}',
              );
          for (final k in [r.read(items.id)!, r.read(items.url)!]) {
            byItem[k] = (byItem[k] ?? false) || private;
          }
        }
      }
      for (final f in list) {
        final key = favoriteKey(f);
        // Aunque el canal ya no esté en el catálogo, su candado sigue dicho.
        if (f.contentType == ContentType.liveStream &&
            channels.contains(f.streamId)) {
          note(key, true);
        }
        if (found[(f.contentType, f.streamId)] case final p?) note(key, p);
        if (byItem[f.streamId] case final p?) note(key, p);
        if (byItem[f.m3uItemId] case final p?) note(key, p);
      }
    }
    final private = <String>{}, unknown = <String>{};
    for (final f in rows) {
      final key = favoriteKey(f), known = seen[key];
      if (isAdultTitle(f.name) || (known ?? false)) {
        private.add(key);
      } else if (known == null && _guarded && !_open.contains(f.playlistId)) {
        unknown.add(key);
      }
    }
    return (private: private, unknown: unknown);
  }

  /// Mi lista (`603|movie`): los títulos que aquí solo están en sitios
  /// privados, o con título de adultos.
  Future<Set<String>> wishes(Map<String, String> titles) async {
    if (titles.isEmpty) return const {};
    final library = TraktLibrary(_db, TraktStore(MemoryTraktStorage()));
    return {
      ...await library.privateTitles(titles.keys.toSet()),
      for (final e in titles.entries)
        if (isAdultTitle(e.value)) e.key,
    };
  }
}

class HistorySync extends SyncCollection {
  static const collection = 'history';

  final _privacy = SyncPrivacy();

  @override
  String get name => collection;

  @override
  int get publishLimit => 3000;

  /// Lo que llega de otro aparato se retoma un poco antes: al cambiar de
  /// habitación se pierde la última frase.
  static const resumeBack = Duration(seconds: 10);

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

  /// Las filas que salen de este aparato, con su clave, y las fuentes de las
  /// que ahora mismo no se puede decir todo.
  Future<({Map<String, WatchHistory> rows, Set<String> incomplete})> visible(
      SyncSources sources) async {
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
    final out = <String, WatchHistory>{};
    final incomplete = <String>{};
    final privacy = await _privacy.history(all);
    // De la más antigua a la más reciente: si la misma fuente está dos veces,
    // queda lo último visto.
    for (final h in all) {
      final source = sources.keyOf(h.playlistId);
      if (source == null) continue;
      // Lo oculto, bloqueado o de adultos no sale de este aparato.
      if (privacy.private.contains(SyncPrivacy.rowKey(h))) continue;
      // Ni lo que ahora mismo no se puede clasificar: que falte no borra nada.
      if (privacy.unknown.contains(SyncPrivacy.rowKey(h))) {
        incomplete.add(source);
        continue;
      }
      final id =
          m3u(h) ? urls[h.streamId] : SourcePrivacy.mark(h.streamId);
      if (id == null) {
        // Los identificadores M3U cambian al recargar la lista.
        incomplete.add(source);
        continue;
      }
      out['$source|${_encode(id)}'] = h;
    }
    return (rows: out, incomplete: incomplete);
  }

  @override
  Future<SyncContents> read(SyncSources sources) async {
    final seen = await visible(sources);
    final out = <String, SyncLocalItem>{};
    seen.rows.forEach((key, h) {
      final m3u = sources.isM3u(_part(key, 0));
      out[key] = (
        at: sources.toShared(h.lastWatched),
        data: {
          't': h.contentType.index,
          'n': SourcePrivacy.text(h.title) ?? '',
          if (SourcePrivacy.image(h.imagePath) case final i?) 'i': i,
          // El de una lista M3U también se inventa en cada aparato.
          if (h.seriesId case final s? when !m3u)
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
    });
    return SyncContents(out, seen.incomplete);
  }

  @override
  String sourceOf(String key) => _part(key, 0);

  @override
  bool belongs(String key, SyncSources sources) => sources.has(_part(key, 0));

  @override
  Future<Set<String>> apply(SyncRecords changes, SyncSources sources) async {
    final keys = _wellFormed(changes.keys, 2, sources, rejected);
    final ids = await _references.find(
      {
        for (final k in keys)
          if (sources.isM3u(_part(k, 0))) _decode(_part(k, 1)),
      },
      {for (final p in sources.playlists) p.id},
    );
    final service = WatchHistoryService();
    final done = <String>{};
    final received =
        <({String playlistId, String streamId, String device, DateTime at})>[];
    String? idOf(String k) {
      final source = _part(k, 0), raw = _decode(_part(k, 1));
      return sources.isM3u(source)
          ? ids[(sources.idOf(source)!, raw)]?.id
          : raw;
    }

    // Lo que AQUÍ está oculto, bloqueado o es de adultos no se guarda, aunque
    // el otro aparato no lo sepa o sea de una versión que no filtra.
    final privacy = await _privacy.history([
      for (final k in keys)
        if (changes[k]!.data case final d? when changes[k]!.isAlive)
          if (d['t'] case final int t
              when t >= 0 && t < ContentType.values.length)
            if (idOf(k) case final id?)
              WatchHistory(
                playlistId: sources.idOf(_part(k, 0))!,
                contentType: ContentType.values[t],
                streamId: id,
                seriesId: _text(d['s']),
                lastWatched: DateTime.fromMillisecondsSinceEpoch(0),
                title: _text(d['n']) ?? '',
              ),
    ]);
    final private = privacy.private;
    for (final k in keys) {
      // Un registro que no se entiende se salta él solo.
      try {
        final source = _part(k, 0), playlistId = sources.idOf(source)!;
        final raw = _decode(_part(k, 1));
        final id = idOf(k);
        if (id == null) continue;
        final r = changes[k]!, d = r.data;
        if (d != null &&
            r.isAlive &&
            d['t'] is int &&
            private.contains('$playlistId|${d['t']}|$id')) {
          // Consta como visto, para no volver a intentarlo en cada pasada.
          done.add(k);
          continue;
        }
        if (d != null &&
            r.isAlive &&
            privacy.unknown.contains('$playlistId|${d['t']}|$id')) {
          // Con algo bloqueado aquí, lo que no se puede clasificar no se
          // guarda: queda pendiente hasta que el catálogo lo diga. Pasado un
          // mes sin poder, se da por visto y no se vuelve a mirar.
          // Caducado o no, este aparato no lo tiene: no va a su archivo.
          withheld.add(k);
          if (expired(r, sources)) done.add(k);
          continue;
        }
        withheld.remove(k);
        if (d == null || !r.isAlive) {
          for (final p in sources.idsOf(source)) {
            await service.deleteWatchHistory(
                p, sources.isM3u(source) ? ids[(p, raw)]?.id ?? id : id);
          }
        } else {
          final type = d['t'];
          if (type is! int || type < 0 || type >= ContentType.values.length) {
            rejected.add(k);
            continue;
          }
          final existing = await service.getWatchHistory(playlistId, id);
          final series = _text(d['s']) ?? existing?.seriesId;
          final at = sources.toLocal(r.at);
          final total = _whole(d['d']);
          var position = _whole(d['p']);
          final from = origins[k];
          if (from != null) {
            // Lo terminado sigue terminado; lo demás, diez segundos antes.
            if (!isFinished(position, total)) {
              position = max(0, position - resumeBack.inMilliseconds);
            }
            received.add(
                (playlistId: playlistId, streamId: id, device: from, at: at));
          }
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
            watchDuration: Duration(milliseconds: position),
            totalDuration: Duration(milliseconds: total),
            lastWatched: at,
            imagePath: _text(d['i']) ??
                existing?.imagePath ??
                await _references.image(
                    playlistId, ContentType.values[type], id,
                    series: series),
            title: _text(d['n']) ?? '',
            containerExtension: _text(d['x']),
            providerId: existing?.providerId,
            watchedAt: switch (d['w']) {
              final int at => sources.toLocal(at),
              _ => null,
            },
          ));
        }
        done.add(k);
      } catch (_) {
        rejected.add(k);
      }
    }
    // Antes de avisar: quien repinte ya sabe de dónde viene cada avance.
    await HistoryOrigin.record(received);
    return done;
  }

  @override
  void announce() => EventBus().emit('history_changed', null);
}

/// Una marca puesta a una fila del historial: de qué sesión ([at], la fecha
/// local de la fila) y qué dice ([marks], nombre → valor).
typedef HistoryMark = ({
  String playlistId,
  String streamId,
  DateTime at,
  Map<String, int> marks,
});

/// Marcas opcionales que acompañan a una fila del historial (quien las pone
/// decide qué significan). Viajan en su propia colección, con su propia
/// fecha: poner o cambiar una marca no toca la fila ni su fecha, así que no
/// puede hacer retroceder ni pisar el avance de otro aparato.
///
/// Una marca es de UNA sesión: lleva la fecha de la fila a la que se puso. Se
/// publica mientras la fila de aquí siga siendo esa sesión y se entrega en el
/// otro aparato solo cuando su fila también lo es. Si la fila de allí ya es
/// posterior (alguien siguió viendo), la marca es de una sesión pasada y se
/// descarta; si aún no ha llegado, espera.
///
/// No hay «quitar la marca»: deja de publicarse cuando [marks] deja de darla
/// o la fila avanza, pero lo ya entregado no se retira en los demás.
class HistoryMarksSync extends SyncCollection {
  HistoryMarksSync(this.history);

  static const collection = 'history_marks';

  /// Para avisar de que una marca cambió sin que cambiara el historial.
  static const changedEvent = 'history_marks_changed';

  /// Las marcas que hay ahora en este aparato. Sin nadie que las dé, la
  /// colección no hace nada.
  static Future<List<HistoryMark>> Function()? marks;

  /// Marcas llegadas de otro aparato para filas que aquí son esa misma
  /// sesión ([HistoryMark.at] es la fecha de la fila de aquí). Puede repetir.
  static Future<void> Function(List<HistoryMark> marks)? onMarks;

  /// Cuánto pueden diferir dos fechas de la misma sesión (redondeos y el
  /// ajuste de reloj entre pasadas).
  static const tolerance = Duration(seconds: 2);

  static const _maxMarks = 8;
  static final _markName = RegExp(r'^\w{1,16}$');

  final HistorySync history;

  @override
  String get name => collection;

  static Map<String, int>? _clean(Object? raw) {
    if (raw is! Map || raw.isEmpty || raw.length > _maxMarks) return null;
    final out = <String, int>{};
    for (final e in raw.entries) {
      final k = e.key, v = e.value;
      if (k is! String || !_markName.hasMatch(k) || v is! int) return null;
      out[k] = v;
    }
    return Map.fromEntries(
        out.entries.toList()..sort((a, b) => a.key.compareTo(b.key)));
  }

  bool _sameSession(int a, int b) =>
      (a - b).abs() <= tolerance.inMilliseconds;

  @override
  Future<SyncContents> read(SyncSources sources) async {
    final given = await marks?.call() ?? const <HistoryMark>[];
    if (given.isEmpty) return const SyncContents({});
    // Solo de lo que sale: lo oculto o bloqueado tampoco cuenta sus marcas.
    final seen = await history.visible(sources);
    final byRow = <(String, String), String>{
      for (final e in seen.rows.entries)
        (e.value.playlistId, e.value.streamId): e.key,
    };
    final out = <String, SyncLocalItem>{};
    for (final m in given) {
      final key = byRow[(m.playlistId, m.streamId)];
      final clean = _clean(m.marks);
      if (key == null || clean == null) continue;
      final row = sources.toShared(seen.rows[key]!.lastWatched);
      // La marca de una sesión anterior ya no es de esta fila.
      if (!_sameSession(row, sources.toShared(m.at))) continue;
      out[key] = (at: null, data: {'a': row, 'm': clean});
    }
    return SyncContents(out, seen.incomplete);
  }

  /// La fecha de la sesión puede bailar unos milisegundos entre aparatos.
  @override
  bool same(Map<String, dynamic> a, Map<String, dynamic> b) {
    final x = a['a'], y = b['a'];
    return x is int &&
        y is int &&
        _sameSession(x, y) &&
        jsonEncode(_clean(a['m'])) == jsonEncode(_clean(b['m']));
  }

  @override
  String sourceOf(String key) => _part(key, 0);

  @override
  bool belongs(String key, SyncSources sources) => sources.has(_part(key, 0));

  @override
  Future<Set<String>> apply(SyncRecords changes, SyncSources sources) async {
    final keys = _wellFormed(changes.keys, 2, sources, rejected);
    final ids = await _references.find(
      {
        for (final k in keys)
          if (sources.isM3u(_part(k, 0))) _decode(_part(k, 1)),
      },
      {for (final p in sources.playlists) p.id},
    );
    final service = WatchHistoryService();
    final done = <String>{};
    final out = <HistoryMark>[];
    for (final k in keys) {
      try {
        final r = changes[k]!, d = r.data;
        // Que en otro aparato ya no esté no retira nada aquí.
        if (d == null || !r.isAlive) {
          done.add(k);
          continue;
        }
        final session = d['a'], clean = _clean(d['m']);
        if (session is! int || clean == null) {
          rejected.add(k);
          continue;
        }
        final source = _part(k, 0), playlistId = sources.idOf(source)!;
        final raw = _decode(_part(k, 1));
        final id =
            sources.isM3u(source) ? ids[(playlistId, raw)]?.id : raw;
        final row =
            id == null ? null : await service.getWatchHistory(playlistId, id);
        final here = row == null ? null : sources.toShared(row.lastWatched);
        if (here == null || here < session - tolerance.inMilliseconds) {
          // La fila aún no está (o no puede estar: es privada aquí). Espera;
          // pasado un mes se deja de mirar. Caducada o no, este aparato no
          // la tiene: no va a su archivo.
          withheld.add(k);
          if (expired(r, sources)) done.add(k);
          continue;
        }
        withheld.remove(k);
        if (_sameSession(here, session)) {
          out.add((
            playlistId: playlistId,
            streamId: id!,
            at: row!.lastWatched,
            marks: clean,
          ));
        }
        // Si la fila de aquí es posterior, la marca es de una sesión pasada.
        done.add(k);
      } catch (_) {
        rejected.add(k);
      }
    }
    if (out.isNotEmpty) await onMarks?.call(out);
    return done;
  }
}


class FavoritesSync extends SyncCollection {
  static const collection = 'favorites';

  @override
  String get name => collection;

  static String keyOf(String source, Favorite f) => '$source|'
      '${f.contentType.index}|${_encode(SourcePrivacy.mark(f.streamId))}|'
      '${_encode(SourcePrivacy.mark(f.episodeId ?? ''))}';

  final _privacy = SyncPrivacy();

  @override
  Future<SyncContents> read(SyncSources sources) async {
    final all = (await _db.getAllFavorites())
      ..sort((a, b) => a.updatedAt.compareTo(b.updatedAt));
    final privacy = await _privacy.favorites(all);
    final out = <String, SyncLocalItem>{};
    final incomplete = <String>{};
    // Si la misma fuente está dos veces, queda el último.
    for (final f in all) {
      final source = sources.keyOf(f.playlistId);
      if (source == null) continue;
      // Lo oculto, bloqueado o de adultos no sale de este aparato: el nombre
      // de un favorito dice tanto como el de lo visto.
      final key = SyncPrivacy.favoriteKey(f);
      if (privacy.private.contains(key)) continue;
      if (privacy.unknown.contains(key)) {
        incomplete.add(source);
        continue;
      }
      out[keyOf(source, f)] = (
        at: sources.toShared(f.updatedAt),
        data: {
          'n': SourcePrivacy.text(f.name) ?? '',
          if (SourcePrivacy.image(f.imagePath) case final i?) 'i': i,
          'c': sources.toShared(f.createdAt),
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
    final local = <String, List<Favorite>>{};
    for (final f in (await _db.getAllFavorites())
      ..sort((a, b) => a.updatedAt.compareTo(b.updatedAt))) {
      final source = sources.keyOf(f.playlistId);
      if (source != null) (local[keyOf(source, f)] ??= []).add(f);
    }
    final keys = _wellFormed(changes.keys, 4, sources, rejected);
    // En M3U el favorito se guarda por dirección, pero enlaza con el elemento.
    final ids = await _references.find(
      {
        for (final k in keys)
          if (sources.isM3u(_part(k, 0))) _decode(_part(k, 2)),
      },
      {for (final p in sources.playlists) p.id},
    );
    // Lo que llega vivo, ya como quedaría aquí.
    final incoming = <String, Favorite>{};
    for (final k in keys) {
      try {
        final r = changes[k]!, d = r.data, mine = local[k]?.last;
        if (d == null || !r.isAlive) continue;
        final source = _part(k, 0), playlistId = sources.idOf(source)!;
        final stream = _decode(_part(k, 2)), episode = _decode(_part(k, 3));
        final type = int.tryParse(_part(k, 1));
        if (type == null || type < 0 || type >= ContentType.values.length) {
          rejected.add(k);
          continue;
        }
        final m3u = ids[(playlistId, stream)];
        if (sources.isM3u(source) && m3u == null) continue;
        final at = sources.toLocal(r.at);
        incoming[k] = Favorite(
          id: mine?.id ?? const Uuid().v4(),
          playlistId: playlistId,
          contentType: ContentType.values[type],
          streamId: m3u?.url ?? stream,
          episodeId: episode.isEmpty ? null : episode,
          m3uItemId: m3u?.id,
          name: _text(d['n']) ?? '',
          imagePath: _text(d['i']) ??
              mine?.imagePath ??
              await _references.image(
                  playlistId, ContentType.values[type], m3u?.id ?? stream),
          createdAt: d['c'] is int ? sources.toLocal(d['c'] as int) : at,
          updatedAt: at,
        );
      } catch (_) {
        rejected.add(k);
      }
    }
    // Lo que AQUÍ está oculto, bloqueado o es de adultos no se crea.
    final privacy = await _privacy.favorites(incoming.values.toList());
    final private = privacy.private;
    final done = <String>{};
    for (final k in keys) {
      if (rejected.contains(k)) continue;
      try {
        final r = changes[k]!, d = r.data, mine = local[k]?.last;
        if (d == null || !r.isAlive) {
          final gone = local[k] ?? const <Favorite>[];
          SavedReceived(goneFavorites: {for (final f in gone) _rowOf(f)})
              .emit();
          for (final f in gone) {
            await _db.deleteFavorite(f.id);
          }
          done.add(k);
          continue;
        }
        final saved = incoming[k];
        if (saved == null) continue;
        if (private.contains(SyncPrivacy.favoriteKey(saved))) {
          // Consta como visto, para no volver a intentarlo en cada pasada.
          done.add(k);
          continue;
        }
        // Sin poder clasificarlo y con algo bloqueado aquí: pendiente, y
        // pasado un mes, descartado.
        if (privacy.unknown.contains(SyncPrivacy.favoriteKey(saved))) {
          // Caducado o no, este aparato no lo tiene: no va a su archivo.
          withheld.add(k);
          if (expired(r, sources)) done.add(k);
          continue;
        }
        withheld.remove(k);
        // Antes de guardarlo: quien lo vea ya sabe que no es de aquí.
        SavedReceived(favorites: [
          (row: _rowOf(saved), at: saved.createdAt, had: mine?.createdAt),
        ]).emit();
        await _db.restoreFavorite(saved);
        done.add(k);
      } catch (_) {
        rejected.add(k);
      }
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

  final _privacy = SyncPrivacy();

  /// Un título que aquí solo está en una categoría oculta, bloqueada o de
  /// adultos no sale: su nombre lo delataría.
  @override
  Future<SyncContents> read(SyncSources sources) async {
    final items = await TmdbWishlistService.getItems();
    final private = await _privacy.wishes({
      for (final r in items) _wishOf(r): r.title,
    });
    return SyncContents({
      for (final r in items)
        if (!private.contains(_wishOf(r)))
          keyOf(r): (at: null, data: r.toJson()),
    });
  }

  @override
  Future<Set<String>> apply(SyncRecords changes, SyncSources sources) async {
    // Los nuevos van delante, como al añadirlos a mano: del más antiguo al más
    // reciente.
    final ordered = changes.entries.toList()
      ..sort((a, b) => a.value.stamp.compareTo(b.value.stamp));
    final done = <String>{};
    // Lo que llega vivo y aquí sería privado no se crea.
    final arriving = <String, TmdbSearchResult>{};
    for (final MapEntry(:key, :value) in ordered) {
      final data = value.data;
      if (data == null || !value.isAlive) continue;
      try {
        arriving[key] = TmdbSearchResult.fromJson(data);
      } catch (_) {
        rejected.add(key);
      }
    }
    final private = await _privacy.wishes({
      for (final r in arriving.values) _wishOf(r): r.title,
    });
    for (final MapEntry(:key, :value) in ordered) {
      if (rejected.contains(key)) continue;
      try {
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
          final wish = arriving[key]!;
          if (!private.contains(_wishOf(wish))) {
            SavedReceived(wishes: {_wishOf(wish)}).emit();
            await TmdbWishlistService.toggle(wish);
          }
        }
        done.add(key);
      } catch (_) {
        rejected.add(key);
      }
    }
    return done;
  }
}

/// Los ajustes de la aplicación: cruzan a cualquier aparato, sea del modelo
/// que sea. Sale del registro de preferencias, no de una lista propia: cruza
/// toda clave que la copia lleva a cualquier aparato (`PrefScope.backup`) y
/// que sea un valor suelto. Lo físicamente del aparato (`backupPerModel`:
/// volumen, retraso del sonido, carpetas, nombre en la red), lo que aprende o
/// mide (`device`) y las cuentas no cruzan.
///
/// Quedan fuera, además, las claves de [notPersonal] (viajan en la copia pero
/// no son una preferencia que tenga sentido en otro aparato encendido) y las
/// de [deviceTied] (atadas a lo que tiene cada aparato).
class SettingsSync extends SyncCollection {
  @override
  String get name => 'settings';

  /// Claves que la copia lleva y que aquí NO cruzan, con su porqué.
  static const notPersonal = <String, String>{
    // Datos que hablan de una lista, un canal o un título de ESTE aparato
    // (sus identificadores no son los de otro) o que ya viajan por su cuenta.
    'last_playlist': 'identificador de una lista de este aparato',
    'grupos_privado':
        'filas del historial de este aparato; viaja como marca de su fila '
            '(HistoryMarksSync)',
    'source_order': 'identificadores de listas de este aparato',
    'home_rows': 'filas que dependen de las listas de este aparato',
    'live_hidden_channels': 'canales de una lista de este aparato',
    'live_locked_channels': 'canales de una lista de este aparato',
    'live_list_order': 'canales de una lista de este aparato',
    'live_recent_channels': 'canales vistos en este aparato',
    'epg_overrides': 'canales de una lista de este aparato',
    'subtitle_delay_by_title': 'títulos de una lista de este aparato',
    'skip_intro_by_series': 'series de una lista de este aparato',
    'trakt_matches': 'títulos de una lista de este aparato',
    'tmdb.matches': 'títulos de una lista de este aparato',
    'tmdb.wishlist': 'Mi lista viaja como colección propia',
    'recent.searches': 'lo buscado en este aparato',
    'discovery_dismissed': 'avisos ya vistos en este aparato',
    'remote_hint_counts': 'avisos ya vistos en este aparato',
    'setup_card_dismissed': 'avisos ya vistos en este aparato',
    'update_skipped_tag': 'una versión descartada en este aparato',
    // Control parental: lo que se oculta o bloquea se decide en cada aparato;
    // que otro lo relaje desde lejos sería un agujero.
    'hidden_categories': 'control parental de este aparato',
    'locked_categories': 'control parental de este aparato',
    'parental_grace_min': 'control parental de este aparato',
    'parental_scope': 'control parental de este aparato',
    // Direcciones: suelen llevar usuario y clave.
    'xmltv_url': 'dirección de la guía',
    'epg_sources': 'direcciones de la guía',
    'user_agent_global': 'cómo se presenta este aparato al proveedor',
    // Cuentas y servicios que se vinculan en cada aparato.
    'trakt_enabled': 'Trakt se vincula en cada aparato',
    'trakt_send': 'Trakt se vincula en cada aparato',
    'trakt_sync_scrobble': 'Trakt se vincula en cada aparato',
    'trakt_sync_history': 'Trakt se vincula en cada aparato',
    'trakt_sync_progress': 'Trakt se vincula en cada aparato',
    'trakt_sync_watchlist': 'Trakt se vincula en cada aparato',
    'backup_auto': 'la copia automática es de cada aparato',
    'backup_auto_target': 'la copia automática es de cada aparato',
    'drive_backup_auto': 'la copia automática es de cada aparato',
    // La instalación.
    'update_check': 'las actualizaciones son de cada instalación',
    'update_channel': 'las actualizaciones son de cada instalación',
    'tv_standalone_allowed': 'permiso dado en este aparato',
    'dvr_experimental_enabled': 'función experimental activada en este aparato',
  };

  /// Ajustes que la copia lleva a cualquier aparato pero que la sincronía
  /// continua NO mueve: dependen de lo que tiene enchufado o instalado cada
  /// aparato (su pantalla, su equipo de sonido, su almacenamiento, su
  /// lanzador). Una copia se restaura a sabiendas; esto pasaría solo.
  static const deviceTied = <String, String>{
    'video_decoder_mode': 'decodificador de cada aparato',
    'video_surface': 'salida de vídeo de cada aparato',
    'interlaced_copy': 'decodificador de cada aparato',
    'index_ahead': 'decodificador de cada aparato',
    'audio_passthrough': 'equipo de sonido de cada aparato',
    'afr_mode': 'pantalla de cada aparato',
    'afr_scope': 'pantalla de cada aparato',
    'tv_overscan': 'pantalla de cada aparato',
    'launch_on_boot': 'arranque de cada aparato',
    'cast_receive': 'qué aparato recibe envíos',
    // Nacen apagados en cada aparato: encenderlos en uno no abre los demás.
    'cast_handoff': 'qué aparato atiende lo que le envían otros',
    'companion_control': 'qué aparato se deja manejar desde el móvil',
    'companion_web': 'qué aparato se deja manejar desde el navegador',
    // La clave del asistente se escribe en cada aparato: encenderlo en uno no
    // lo enciende (ni le pone servicio o tope) en otro que no la tiene.
    'assistant_on': 'el asistente se enciende en cada aparato, con su clave',
    'assistant_provider': 'servicio del asistente de cada aparato',
    'assistant_daily_cap': 'tope de gasto del asistente de cada aparato',
    'external_player_default': 'apps instaladas en cada aparato',
    'dl_quota_gb': 'almacenamiento de cada aparato',
    'live_shift_level': 'almacenamiento de cada aparato',
    'live_buffer_seconds': 'memoria de cada aparato',
    'tv_home_publish_movies': 'lanzador de cada tele',
    'tv_home_publish_series': 'lanzador de cada tele',
    'tv_home_publish_live': 'lanzador de cada tele',
    'tv_home_watch_next': 'lanzador de cada tele',
  };

  /// Los seis que ya cruzaban en la 2.24.1.
  static const basic = {
    'locale',
    'audio_track',
    'subtitle_track',
    'theme_mode',
    'amoled_enabled',
    'accent_id',
  };

  /// Si el ajuste [name] cruza entre aparatos.
  static bool crosses(String name) {
    final key = PrefsRegistry.find(name);
    return key != null &&
        key.scope == PrefScope.backup &&
        !key.family &&
        !key.isAccount &&
        !notPersonal.containsKey(key.name) &&
        !deviceTied.containsKey(key.name);
  }

  /// El usuario dejó solo los de [basic]. Se lee en cada pasada.
  bool _basicOnly = false;

  @override
  String get scope => md5
      .convert(utf8.encode([
        _basicOnly,
        ...[
          for (final k in PrefsRegistry.keys)
            if (_mine(k.name)) k.name,
        ]..sort(),
      ].join('|')))
      .toString();

  bool _mine(String name) =>
      crosses(name) && (!_basicOnly || basic.contains(name));

  static bool _scalar(Object? v) => v is bool || v is num || v is String;

  /// Un aparato que se suma adopta lo que los demás CAMBIARON, sin imponerles
  /// lo suyo. Lo que nadie ha cambiado desde que se juntaron no se mezcla:
  /// cada uno conserva lo suyo hasta que el usuario lo toque.
  @override
  int get firstSeenAt => 1;

  @override
  Future<SyncContents> read(SyncSources sources) async {
    _basicOnly = await driveSyncSettingsBasic.read();
    final all = await UserPreferences.exportSettings();
    // Todos los que podrían cruzar, crucen hoy o no: así, cuando uno empieza
    // a viajar (se amplía el alcance), se sabe si «ya estaba así» o si el
    // usuario lo acaba de cambiar, y en ese caso lleva su fecha y cruza.
    final seen = await _seenBefore();
    final current = {
      for (final MapEntry(key: k, value: v) in all.entries)
        if (crosses(k) && _scalar(v)) k: jsonEncode(v),
    };
    // Lo que se puso aquí porque llegó de otro aparato conserva la fecha con
    // la que llegó (`@clave`) mientras siga con ese valor: si la pasada que
    // lo aplicó murió antes de guardarse, la siguiente no lo toma por un
    // cambio de este aparato.
    int? received(String k) => seen == null || seen[k] != current[k]
        ? null
        : int.tryParse(seen['@$k'] ?? '');
    _seenNow = {
      ...current,
      for (final k in current.keys)
        if (received(k) case final at?) '@$k': '$at',
    };
    final changedAt = sources.toShared(DateTime.now());
    return SyncContents({
      for (final MapEntry(key: k, value: v) in all.entries)
        if (_mine(k) && _scalar(v) && SourcePrivacy.setting(v) != null)
          k: (
            at: seen != null && seen[k] != current[k]
                ? changedAt
                : received(k),
            data: {'v': v},
          ),
    });
  }

  Map<String, String>? _seenNow;

  /// Null si este aparato aún no había mirado nunca sus ajustes.
  static Future<Map<String, String>?> _seenBefore() async {
    try {
      final raw = await driveSyncSettingsSeen.read();
      if (raw.isEmpty) return null;
      return {
        for (final e in (jsonDecode(raw) as Map).entries)
          '${e.key}': '${e.value}',
      };
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> committed() async {
    final seen = _seenNow;
    if (seen != null) await driveSyncSettingsSeen.write(jsonEncode(seen));
  }

  /// Lo que otro aparato (de otra versión) publique y aquí no cruza no se
  /// guarda ni se reenvía desde este.
  @override
  bool belongs(String key, SyncSources sources) => _mine(key);

  /// Quien pinta con ajustes leídos al arrancar (tema, idioma) se entera.
  static const receivedEvent = 'settings_received';

  @override
  void announce() => EventBus().emit(receivedEvent, null);

  @override
  Future<Set<String>> apply(SyncRecords changes, SyncSources sources) async {
    final values = <String, Object>{
      for (final MapEntry(:key, :value) in changes.entries)
        if (_mine(key))
          if (value.data?['v'] case final Object v when _scalar(v)) key: v,
    };
    final before = await UserPreferences.exportSettings();
    // Hoy no cruzan ([deviceTied]); si algún día cruzaran, lo elegido a mano
    // en otro aparato no se fuerza aquí sin validarlo.
    (await DeviceFit.apply({...values}, current: before))
        .forEach(values.remove);
    await UserPreferences.importSettings(values);
    // Una versión distinta de la app puede no admitir un valor: entonces no
    // consta como puesto, y el de aquí no pasa por un cambio nuevo.
    final now = await UserPreferences.exportSettings();
    // Lo que se acaba de poner no es un cambio hecho aquí, y tiene que
    // constar YA: si la pasada falla después (la subida, la red), la
    // siguiente no puede fecharlo como propio.
    final applied = {
      for (final k in values.keys)
        if (now[k] case final v?) ...{
          k: jsonEncode(v),
          '@$k': '${changes[k]!.at}',
        },
    };
    _seenNow?.addAll(applied);
    if (applied.isNotEmpty) {
      final known = await _seenBefore() ?? {...?_seenNow};
      await driveSyncSettingsSeen.write(jsonEncode(known..addAll(applied)));
    }
    return {
      for (final e in values.entries)
        if (jsonEncode(now[e.key]) == jsonEncode(e.value)) e.key,
    };
  }
}
