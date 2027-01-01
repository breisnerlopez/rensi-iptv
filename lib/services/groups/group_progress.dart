import 'package:drift/drift.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/history_received.dart';
import 'package:rensi_iptv/services/sync/merge_rules.dart';
import 'package:rensi_iptv/services/trakt/trakt_library.dart';
import 'package:rensi_iptv/services/trakt/trakt_match.dart';
import 'package:rensi_iptv/services/trakt/trakt_models.dart';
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
  GroupProgress(this._db, this._library, {String? Function()? preferred})
      : _preferred = preferred ?? (() => null);

  final AppDatabase _db;
  final TraktLibrary _library;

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
    // De la más antigua a la más reciente: si el mismo título está dos veces
    // (otra calidad, otra lista) queda lo último visto.
    for (final e in await _library
        .resolve([for (final r in rows) WatchHistory.fromDrift(r)])) {
      final key = GroupContent.keyOf(e.id);
      if (key == null) continue;
      final old = out[key];
      if (old != null && old.row.lastWatched.isAfter(e.row.lastWatched)) {
        continue;
      }
      out[key] = GroupLocalRow(e.row, e.id.title, e.id.year);
    }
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
        : {...await _library.locate(refs, preferred: preferred)};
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

  /// Pone en mi historial los avances que llegan del grupo. Devuelve los que
  /// quedaron puestos; lo que no está en mi catálogo se intentará otra vez.
  /// Aquí nunca se borra: en un grupo nadie quita nada del historial de otro.
  Future<Set<String>> apply(
    SyncRecords changes,
    Map<String, GroupLocalRow> current,
    int skewMs,
  ) async {
    final wanted = {
      for (final e in changes.entries)
        if (e.value.isAlive) e.key: e.value,
    };
    final targets = await locate(
        [for (final k in wanted.keys) if (!current.containsKey(k)) k]);
    final service = WatchHistoryService();
    final done = <String>{};
    for (final MapEntry(:key, value: r) in wanted.entries) {
      final d = r.data!, mine = current[key]?.row, target = targets[key];
      if (mine == null && target == null) continue;
      final position = d['p'], total = d['d'];
      if (position is! int || total is! int || position < 0 || total < 0) {
        continue;
      }
      final at = DateTime.fromMillisecondsSinceEpoch(r.at - skewMs);
      final playlistId = mine?.playlistId ?? target!.playlistId;
      // Antes de guardarla: quien la vea (Trakt) ya sabe que no es de aquí.
      HistoryReceived([(playlistId: playlistId, at: at)]).emit();
      await service.saveWatchHistory(WatchHistory(
        playlistId: playlistId,
        contentType: mine?.contentType ?? target!.type,
        streamId: mine?.streamId ?? target!.streamId,
        seriesId: mine?.seriesId ?? target?.seriesId,
        watchDuration: Duration(milliseconds: position),
        // La duración es la de MI copia si la conozco: otro proveedor puede
        // tener otro montaje.
        totalDuration: mine?.totalDuration ??
            target?.duration ??
            Duration(milliseconds: total),
        lastWatched: at,
        imagePath: mine?.imagePath ?? target?.image,
        title: mine?.title ?? target!.title,
        containerExtension: mine?.containerExtension,
        providerId: mine?.providerId,
        watchedAt: mine?.watchedAt ?? (d['w'] == 1 ? at : null),
      ));
      done.add(key);
    }
    return done;
  }

  void announce() => EventBus().emit('history_changed', null);
}
