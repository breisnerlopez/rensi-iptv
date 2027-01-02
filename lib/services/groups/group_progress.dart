import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/groups/group_private.dart';
import 'package:rensi_iptv/services/groups/group_store.dart';
import 'package:rensi_iptv/services/history_received.dart';
import 'package:rensi_iptv/services/sync/merge_rules.dart' show SyncLocalItem;
import 'package:rensi_iptv/services/trakt/trakt_library.dart';
import 'package:rensi_iptv/services/trakt/trakt_match.dart';
import 'package:rensi_iptv/services/trakt/trakt_models.dart';
import 'package:rensi_iptv/services/trakt/trakt_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';

/// Identidad de un título que vale con cualquier proveedor. Cada miembro tiene
/// el suyo, así que nada de lo que el proveedor pone (identificadores,
/// carátulas, categorías) sirve ni debe salir del aparato.
///
/// - `m:603` película y `e:1399:1:3` episodio por su id de TMDb: las mismas
///   claves que usa Trakt ([TraktRef.key]).
/// - `mt:<título normalizado>:<año>` para una película sin id. Sin año en el
///   nombre no se comparte: el título solo da falsos positivos. Un episodio sin
///   id de TMDb tampoco.
abstract final class GroupContent {
  static String? keyOf(TraktIdentity id) {
    if (id.private) return null;
    final ref = id.ref;
    if (ref != null) return ref.tmdb > 0 ? ref.key : null;
    if (id.isShow || id.year == null) return null;
    final title = TraktMatch.normalize(id.title);
    return title.isEmpty ? null : 'mt:$title:${id.year}';
  }

  /// Título y año de una clave `mt:`.
  static ({String title, int year})? titleOf(String key) {
    if (!key.startsWith('mt:')) return null;
    final cut = key.lastIndexOf(':');
    final year = int.tryParse(key.substring(cut + 1));
    if (cut <= 3 || year == null) return null;
    return (title: key.substring(3, cut), year: year);
  }

  static bool isValid(String key) =>
      TraktRef.fromKey(key) != null || titleOf(key) != null;

  /// El avance es lo único que se compara: el título lo escribe cada
  /// proveedor a su manera, y la duración depende de su copia. Ninguno de los
  /// dos es un cambio del usuario.
  static bool same(Map<String, dynamic> a, Map<String, dynamic> b) =>
      a['p'] == b['p'];
}

/// Una fila del historial de este aparato, con su identidad común.
class GroupLocalRow {
  const GroupLocalRow(this.row, this.title, this.year);
  final WatchHistory row;

  /// Título limpio de la película o de la serie.
  final String title;
  final int? year;
}

/// Puente entre el historial y el catálogo de este aparato y las claves
/// comunes del grupo.
class GroupProgress {
  GroupProgress(
    this._db,
    this._base, {
    String? Function()? preferred,
    TraktStore? links,
    Future<Map<String, int>> Function()? matches,
  })  : _preferred = preferred ?? (() => null),
        _links = links,
        _matches = matches ?? manualMatches;

  final AppDatabase _db;
  final TraktLibrary _base;

  /// El almacén de [_base]: sus emparejamientos (los de Trakt) se respetan
  /// junto a los de las fichas.
  final TraktStore? _links;
  final Future<Map<String, int>> Function() _matches;

  /// Lo que el usuario emparejó a mano en una ficha («Corregir
  /// coincidencia»): `lista|movie|id` o `lista|tv|id` → id de TMDb; 0 =
  /// «ninguna es correcta».
  static Future<Map<String, int>> manualMatches() async {
    try {
      final raw = (await SharedPreferences.getInstance()).get('tmdb.matches');
      final json = raw is String ? jsonDecode(raw) : null;
      return {
        if (json is Map)
          for (final e in json.entries)
            if (e.value is int) '${e.key}': e.value as int,
      };
    } catch (_) {
      return const {};
    }
  }

  /// El catálogo visto con lo que el usuario corrigió a mano, que manda sobre
  /// lo que dice el proveedor en los dos sentidos: un título sin identidad (o
  /// con otra) que él ató a una, y uno que el proveedor ata a una que él dijo
  /// que no es. Vale igual para listas Xtream y M3U.
  Future<TraktLibrary> get _library async {
    final manual = await _matches();
    if (manual.isEmpty) return _base;
    final store = TraktStore(_NoStorage());
    final base = _links;
    if (base != null) {
      store.links.addAll(base.links);
      store.ignored.addAll(base.ignored);
    }
    for (final e in manual.entries) {
      for (final (mark, isShow) in const [('|tv|', true), ('|movie|', false)]) {
        final at = e.key.indexOf(mark);
        if (at <= 0) continue;
        store.links[traktLinkKey(
          isShow: isShow,
          playlistId: e.key.substring(0, at),
          id: e.key.substring(at + mark.length),
        )] = TraktLink(e.value, '', null);
        break;
      }
    }
    return TraktLibrary(_db, store);
  }

  /// La lista en uso: si un título está en varias, se prefiere esa.
  final String? Function() _preferred;

  /// Cuántos títulos sin id se buscan por nombre en cada pasada.
  static const _titleSearches = 40;

  /// Lo visto en este aparato (cine y series; nunca el directo ni lo de
  /// categorías ocultas, bloqueadas o de adultos), por clave común.
  Future<Map<String, GroupLocalRow>> read() async {
    final rows = await (_db.select(_db.watchHistories)
          ..where((t) =>
              t.contentType.equalsValue(ContentType.liveStream).not())
          ..orderBy([(t) => OrderingTerm.asc(t.lastWatched)]))
        .get();
    final out = <String, GroupLocalRow>{};
    // Lo de una sesión que pasó a incógnito no sale. Su marca solo sobra
    // cuando la fila del historial es posterior: se volvió a ver, a la vista.
    // Se decide con el historial tal cual, NUNCA con lo que el catálogo sabe
    // resolver: una lista que se está recargando (o una copia recién
    // restaurada) deja filas sin resolver un rato, y olvidar entonces la marca
    // sería compartirlas en cuanto el catálogo volviera. La de una fila que no
    // está tampoco se olvida: puede estar llegando.
    final private = await GroupPrivateSessions.read();
    final stale = <String>{};
    if (private.isNotEmpty) {
      final newest = <String, int>{};
      for (final r in rows) {
        final id = GroupPrivateSessions.idOf(r.playlistId, r.streamId);
        if (!private.containsKey(id)) continue;
        final at = r.lastWatched.millisecondsSinceEpoch;
        if (at > (newest[id] ?? -1)) newest[id] = at;
      }
      for (final e in newest.entries) {
        if (e.value > private[e.key]!) stale.add(e.key);
      }
    }
    // De la más antigua a la más reciente: si el mismo título está dos veces
    // (otra calidad, otra lista) queda lo último visto.
    for (final e in await (await _library)
        .resolve([for (final r in rows) WatchHistory.fromDrift(r)])) {
      final id = GroupPrivateSessions.idOf(e.row.playlistId, e.row.streamId);
      final until = private[id];
      if (until != null &&
          e.row.lastWatched.millisecondsSinceEpoch <= until) {
        continue;
      }
      final key = GroupContent.keyOf(e.id);
      if (key == null) continue;
      final old = out[key];
      if (old != null && old.row.lastWatched.isAfter(e.row.lastWatched)) {
        continue;
      }
      out[key] = GroupLocalRow(e.row, e.id.title, e.id.year);
    }
    await GroupPrivateSessions.forget(stale);
    return out;
  }

  /// Lo que viaja de una fila. [skewMs] pasa su fecha a la hora del servicio.
  static SyncLocalItem itemOf(GroupLocalRow local, int skewMs) {
    final h = local.row;
    return (
      at: h.lastWatched.millisecondsSinceEpoch + skewMs,
      data: {
        'n': local.title,
        if (local.year != null) 'y': local.year,
        'p': h.watchDuration?.inMilliseconds ?? 0,
        'd': h.totalDuration?.inMilliseconds ?? 0,
        if (h.isWatched) 'w': 1,
      },
    );
  }

  /// Dónde está cada título en MI catálogo. Lo que no tengo no aparece.
  Future<Map<String, TraktLocalTarget>> locate(Iterable<String> keys) async {
    final refs = <TraktRef>[];
    final titles = <String, ({String title, int year})>{};
    for (final k in keys) {
      final ref = TraktRef.fromKey(k);
      if (ref != null) {
        refs.add(ref);
      } else if (GroupContent.titleOf(k) case final t?) {
        if (titles.length < _titleSearches) titles[k] = t;
      }
    }
    final preferred = _preferred();
    final out = refs.isEmpty
        ? <String, TraktLocalTarget>{}
        : {...await (await _library).locate(refs, preferred: preferred)};
    for (final e in titles.entries) {
      final hit = await _byTitle(e.value.title, e.value.year, preferred);
      if (hit != null) out[e.key] = hit;
    }
    return out;
  }

  /// Película por título normalizado idéntico y mismo año. La base no sabe
  /// normalizar: se acota por la palabra más larga y el año, y se compara aquí.
  Future<TraktLocalTarget?> _byTitle(
      String normalized, int year, String? preferred) async {
    final words = normalized
        .split(' ')
        .where((w) => w.length >= 3 && RegExp(r'^[a-z0-9]+$').hasMatch(w))
        .toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    if (words.isEmpty) return null;
    final word = '%${words.first}%', y = '%$year%';
    final found = <TraktLocalTarget>[];
    bool isIt(String name) =>
        TraktMatch.yearOf(name) == year &&
        TraktMatch.normalize(name) == normalized;

    final v = _db.vodStreams;
    final vod = _db.selectOnly(v)
      ..addColumns([v.streamId, v.playlistId, v.name, v.streamIcon])
      ..where(v.name.like(word) & v.name.like(y))
      ..limit(200);
    for (final r in await vod.get()) {
      final name = r.read(v.name)!;
      if (!isIt(name)) continue;
      found.add(TraktLocalTarget(
        playlistId: r.read(v.playlistId)!,
        streamId: r.read(v.streamId)!,
        title: name,
        type: ContentType.vod,
        image: r.read(v.streamIcon),
      ));
    }
    final i = _db.m3uItems;
    final m3u = _db.selectOnly(i)
      ..addColumns([i.id, i.playlistId, i.name, i.tvgLogo])
      ..where(i.contentType.equals(ContentType.vod.index) &
          i.name.like(word) &
          i.name.like(y))
      ..limit(200);
    for (final r in await m3u.get()) {
      final name = r.read(i.name) ?? '';
      if (!isIt(name)) continue;
      found.add(TraktLocalTarget(
        playlistId: r.read(i.playlistId)!,
        streamId: r.read(i.id)!,
        title: name,
        type: ContentType.vod,
        image: r.read(i.tvgLogo),
      ));
    }
    if (found.isEmpty) return null;
    return found.firstWhere((t) => t.playlistId == preferred,
        orElse: () => found.first);
  }

  /// De estos títulos de la lista (`movie|603`, `tv|1399`), cuáles están en mi
  /// catálogo y se pueden abrir.
  Future<Set<String>> available(Iterable<String> listKeys) async {
    String flip(String k) {
      final p = k.split('|');
      return p.length == 2 ? '${p[1]}|${p[0]}' : k;
    }

    final found = await (await _library).availableWishes({
      for (final k in listKeys) flip(k),
    });
    return {for (final k in found) flip(k)};
  }

  /// Me pongo donde iba otro miembro en [key], porque lo he pedido. Null si el
  /// título no está en mi catálogo. Guarda lo que había para deshacerlo.
  Future<GroupFollow?> take(
    String key,
    Map<String, dynamic> data, {
    required String from,
    required DateTime now,
  }) async {
    final position = data['p'], total = data['d'];
    if (position is! int || total is! int || position < 0 || total < 0) {
      return null;
    }
    final mine = (await read())[key]?.row;
    final target = mine == null ? (await locate([key]))[key] : null;
    if (mine == null && target == null) return null;
    final playlistId = mine?.playlistId ?? target!.playlistId;
    final streamId = mine?.streamId ?? target!.streamId;
    // Antes de guardarla: quien reenvía lo visto (Trakt) sabe que esto no se
    // ha visto aquí.
    HistoryReceived([(playlistId: playlistId, at: now)]).emit();
    await WatchHistoryService().saveWatchHistory(WatchHistory(
      playlistId: playlistId,
      contentType: mine?.contentType ?? target!.type,
      streamId: streamId,
      seriesId: mine?.seriesId ?? target?.seriesId,
      watchDuration: Duration(milliseconds: position),
      // La duración es la de MI copia si la conozco: otro proveedor puede
      // tener otro montaje.
      totalDuration: mine?.totalDuration ??
          target?.duration ??
          Duration(milliseconds: total),
      lastWatched: now,
      imagePath: mine?.imagePath ?? target?.image,
      title: mine?.title ?? target!.title,
      containerExtension: mine?.containerExtension,
      providerId: mine?.providerId,
      watchedAt: mine?.watchedAt,
    ));
    announce();
    return GroupFollow(
      key: key,
      from: from,
      playlistId: playlistId,
      streamId: streamId,
      at: now.millisecondsSinceEpoch,
      before: mine == null
          ? null
          : {
              'p': mine.watchDuration?.inMilliseconds ?? 0,
              'd': mine.totalDuration?.inMilliseconds ?? 0,
              'at': mine.lastWatched.millisecondsSinceEpoch,
              if (mine.watchedAt != null)
                'w': mine.watchedAt!.millisecondsSinceEpoch,
            },
    );
  }

  /// Deshace [take]: vuelve mi avance de antes, o quita la fila si no había.
  Future<void> restore(GroupFollow f) async {
    final service = WatchHistoryService();
    final now = await service.getWatchHistory(f.playlistId, f.streamId);
    if (now == null) return;
    // Borrar primero: guardar encima conservaría la posición y la marca nuevas.
    await service.deleteWatchHistory(f.playlistId, f.streamId);
    final before = f.before;
    if (before != null) {
      DateTime date(Object? ms) =>
          DateTime.fromMillisecondsSinceEpoch(ms is int ? ms : 0);
      final at = date(before['at']);
      HistoryReceived([(playlistId: f.playlistId, at: at)]).emit();
      await service.saveWatchHistory(WatchHistory(
        playlistId: now.playlistId,
        contentType: now.contentType,
        streamId: now.streamId,
        seriesId: now.seriesId,
        watchDuration: Duration(milliseconds: before['p'] as int? ?? 0),
        totalDuration: Duration(milliseconds: before['d'] as int? ?? 0),
        lastWatched: at,
        imagePath: now.imagePath,
        title: now.title,
        containerExtension: now.containerExtension,
        providerId: now.providerId,
        watchedAt: before['w'] is int ? date(before['w']) : null,
      ));
    }
    announce();
  }

  void announce() => EventBus().emit('history_changed', null);
}

/// Un almacén que no se guarda: solo presta sus emparejamientos.
class _NoStorage implements TraktStorage {
  @override
  Future<Map<String, dynamic>?> read(String name) async => null;
  @override
  Future<void> write(String name, Map<String, dynamic>? value) async {}
}
