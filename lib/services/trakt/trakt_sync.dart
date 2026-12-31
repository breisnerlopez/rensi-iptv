import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/favorites_repository.dart';
import 'package:rensi_iptv/repositories/prefs/drive_prefs.dart';
import 'package:rensi_iptv/services/tmdb_wishlist_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/utils/adult_content.dart';

import 'trakt_client.dart';
import 'trakt_library.dart';
import 'trakt_merge.dart';
import 'trakt_models.dart';
import 'trakt_outbox.dart';
import 'trakt_store.dart';

/// Qué parte de la sincronización quiere el usuario.
class TraktSyncOptions {
  const TraktSyncOptions({
    this.history = true,
    this.progress = true,
    this.watchlist = true,
  });
  final bool history;
  final bool progress;
  final bool watchlist;
}

/// Lo que ya estaba en este aparato y falta en Trakt: se enseña y espera el
/// permiso del usuario. Lo que se ve después de conectar se envía solo.
class TraktUploadPlan {
  const TraktUploadPlan(this.ops);
  static const empty = TraktUploadPlan([]);

  final List<TraktOp> ops;

  int _count(TraktOpType t) => ops.where((o) => o.type == t).length;
  int get watched => _count(TraktOpType.history);
  int get positions => _count(TraktOpType.pause);
  int get wishes => _count(TraktOpType.wishAdd);
  bool get isEmpty => ops.isEmpty;

  /// Lo de aquí que también estaba en [other].
  TraktUploadPlan only(TraktUploadPlan other) {
    final keys = {for (final o in other.ops) (o.type, o.target)};
    return TraktUploadPlan([
      for (final o in ops)
        if (keys.contains((o.type, o.target))) o,
    ]);
  }
}

class TraktSyncResult {
  const TraktSyncResult({required this.localWrites, required this.plan});
  final int localWrites;

  /// Vacío salvo que haga falta preguntar.
  final TraktUploadPlan plan;
}

/// Lo que falta en Trakt, separado por si necesita permiso.
class _Uploads {
  /// Anterior a conectar la cuenta o a restaurar una copia.
  final List<TraktOp> old = [];
  final List<TraktOp> recent = [];
}

typedef TraktPosterLookup = Future<String?> Function(TraktTitle title);

class TraktSync {
  TraktSync({
    required this.store,
    required this.client,
    required this.outbox,
    required this.library,
    WatchHistoryService? history,
    this.posterOf,
    DateTime Function()? now,
  })  : _history = history ?? WatchHistoryService(),
        _now = now ?? DateTime.now;

  final TraktStore store;
  final TraktClient client;
  final TraktOutbox outbox;
  final TraktLibrary library;
  final TraktPosterLookup? posterOf;
  final WatchHistoryService _history;
  final DateTime Function() _now;

  /// Una vuelta completa. [preferred] es la lista activa.
  Future<TraktSyncResult> run(
    TraktSyncOptions options, {
    String? preferred,
  }) async {
    final media = options.history || options.progress;
    final first = store.lastSyncAt == null;
    final old = store.activities;
    // Primero se baja: con lo que hay en Trakt a la vista, lo pendiente no pisa
    // algo más nuevo hecho desde otro aparato.
    final act = media ? await refreshRemote() : await client.lastActivities();
    await dropPrivate();
    await outbox.flush(fresh: media);

    final up = _Uploads();
    final writes = media ? await _merge(options, preferred, up) : 0;
    if (options.watchlist) {
      await _syncWatchlist(up, changed: first || act.watchlist != old.watchlist);
      // La marca solo avanza si todo lo anterior salió bien; apagado, conserva
      // la suya para bajarlo al encenderlo.
      store.activities = store.activities.withWatchlist(act.watchlist);
      // La lista de seguimiento trae títulos que quizá no se habían visto.
      await library.linkByTitle();
    }
    store.lastSyncAt = _now();
    await _countReceived(options);

    // Lo de antes de conectar (o de restaurar una copia) pide permiso, salvo
    // que ya lo diera y no cupiera entonces en la cola.
    final ask = [
      for (final o in up.old)
        if (!store.approved.contains(o.target) &&
            store.decision != TraktUploadDecision.downloadOnly &&
            outbox.admits(o))
          o,
    ]..sort((a, b) => a.at.compareTo(b.at));
    final plan = TraktUploadPlan(ask);
    _queue(up.old.where((o) => store.approved.contains(o.target)));
    (up.recent..sort((a, b) => a.at.compareTo(b.at))).forEach(outbox.add);
    await store.save();
    await store.saveCache();
    await outbox.flush(fresh: media);
    return TraktSyncResult(localWrites: writes, plan: plan);
  }

  /// Cuánto hay de Trakt aquí y cuánto está en las listas: lo que enseña la
  /// línea «Última sincronización».
  Future<void> _countReceived(TraktSyncOptions options) async {
    final all = store.remote.received(
      history: options.history,
      progress: options.progress,
      watchlist: options.watchlist,
    );
    store.received = all.length;
    store.matched = (await library.availableWishes(all)).length;
  }

  /// Quita de la cola lo que se ocultó o bloqueó mientras esperaba. Quitar algo
  /// de Trakt sí sale: no cuenta nada nuevo.
  Future<void> dropPrivate() async {
    String keyOf(TraktOp o) {
      if (o.type == TraktOpType.wishAdd) return o.target;
      final p = o.target.split(':'); // m:603, e:1399:1:2
      return '${p[1]}|${p[0] == 'm' ? 'movie' : 'tv'}';
    }

    bool sends(TraktOp o) =>
        o.type == TraktOpType.history ||
        o.type == TraktOpType.pause ||
        o.type == TraktOpType.wishAdd;
    if (!store.outbox.any(sends)) return;
    await outbox.idle;
    final private = await library
        .privateTitles({for (final o in store.outbox.where(sends)) keyOf(o)});
    store.outbox.removeWhere((o) =>
        sends(o) && (private.contains(keyOf(o)) || isAdultTitle(o.title)));
  }

  /// Lo aprobado en la vista previa: un envío que se puede deshacer.
  void enqueue(List<TraktOp> ops) {
    store.session++;
    store.approved.addAll(ops.map((o) => o.target));
    _queue(ops);
  }

  void _queue(Iterable<TraktOp> ops) {
    for (final o in ops) {
      outbox.add(TraktOp(
        type: o.type,
        target: o.target,
        title: o.title,
        year: o.year,
        at: o.at,
        progress: o.progress,
        bulk: true,
        ambiguous: o.ambiguous,
        session: store.session,
      ));
    }
  }

  // ── Bajada ────────────────────────────────────────────────────────────────

  /// Baja los vistos y posiciones que hayan cambiado.
  Future<TraktActivities> refreshRemote() async {
    final act = await client.lastActivities();
    final old = store.activities;
    final first = store.lastSyncAt == null;
    final uncounted = store.remote.plays == null;
    final moviesNew =
        first || uncounted || act.moviesWatched != old.moviesWatched;
    final showsNew =
        first || uncounted || act.episodesWatched != old.episodesWatched;
    final playbackNew = first ||
        moviesNew ||
        showsNew ||
        act.moviesPaused != old.moviesPaused ||
        act.episodesPaused != old.episodesPaused;
    try {
      if (moviesNew) await _pullMovies();
      if (showsNew) await _pullShows();
    } catch (_) {
      // Contadas a medias no valen: la próxima vez se bajan otra vez las dos.
      if (uncounted) store.remote.plays = null;
      rethrow;
    }
    if (!playbackNew) {
      // Aunque en Trakt no haya cambiado nada, el catálogo de aquí sí pudo: los
      // títulos se buscaron quizá antes de que se cargara.
      if (await library.linkByTitle() > 0) await store.saveCache();
      return act;
    }
    await _pullPlayback();
    await library.linkByTitle();
    // Primero la copia y luego la marca: al revés, un cierre entre medias daría
    // por bajado algo que no se guardó.
    await store.saveCache();
    store.activities = act.withWatchlist(old.watchlist);
    return act;
  }

  Future<void> _pullMovies() async {
    final list = await client.watchedMovies();
    final r = store.remote;
    r.watched.removeWhere((k, _) => k.startsWith('m:'));
    final plays = r.plays ??= {}
      ..removeWhere((k, _) => k.startsWith('m:'));
    for (final m in list) {
      r.watched[m.ref.key] = m.watchedAt;
      plays[m.ref.key] = m.plays;
      r.titles[m.ref.key] = (m.ref.title, m.ref.year, m.runtimeMinutes);
    }
  }

  Future<void> _pullShows() async {
    final list = await client.watchedShows();
    final r = store.remote;
    r.watched.removeWhere((k, _) => k.startsWith('e:'));
    final plays = r.plays ??= {}
      ..removeWhere((k, _) => k.startsWith('e:'));
    for (final s in list) {
      r.titles['s:${s.tmdb}'] = (s.title, s.year, s.runtimeMinutes);
      for (final e in s.episodes.entries) {
        final key = 'e:${s.tmdb}:${e.key.$1}:${e.key.$2}';
        r.watched[key] = e.value;
        plays[key] = s.plays[e.key] ?? 1;
      }
    }
  }

  Future<void> _pullPlayback() async {
    final list = await client.playback();
    final r = store.remote;
    r.playback.clear();
    for (final p in list) {
      final key = p.ref.key;
      final had = r.playback[key];
      if (had != null && had.pausedAt.isAfter(p.pausedAt)) continue;
      r.playback[key] = p;
      final t = TraktRemoteCache.titleKey(p.ref);
      r.titles[t] ??= (p.ref.title, p.ref.year, p.runtimeMinutes);
    }
  }

  // ── Fusión con el historial ───────────────────────────────────────────────

  TraktRemoteState _remoteState(String key) {
    final p = store.remote.playback[key];
    return TraktRemoteState(
      watchedAt: store.remote.watched[key],
      progress: p == null ? null : p.progress / 100,
      pausedAt: p?.pausedAt,
    );
  }

  int _remoteStamp(String key) {
    final w = store.remote.watched[key]?.millisecondsSinceEpoch ?? 0;
    final p =
        store.remote.playback[key]?.pausedAt.millisecondsSinceEpoch ?? 0;
    return w > p ? w : p;
  }

  /// El usuario quitó estos vistos aquí: lo que Trakt sabe hoy de ellos no se
  /// vuelve a escribir; lo que cambie allí después, sí.
  void keepAway(Iterable<String> keys) {
    for (final k in keys) {
      final stamp = _remoteStamp(k);
      if (stamp > 0) store.applied[k] = stamp;
    }
  }

  /// Aplica lo de Trakt aquí y apunta en [up] lo que falta allí.
  Future<int> _merge(
    TraktSyncOptions options,
    String? preferred,
    _Uploads up,
  ) async {
    final rows = (await _history.getAllWatchHistory())
        .where((r) => r.contentType != ContentType.liveStream)
        .toList();
    final entries = await library.resolve(rows);
    store.forgetLostSources(
        await library.existingSources(store.appliedTo.values.toSet()));
    final present = <String, Set<String>>{};
    final unsure = <String>{};
    for (final e in entries) {
      final ref = e.id.ref;
      ref == null
          ? unsure.add(e.row.playlistId)
          : (present[ref.key] ??= {}).add(e.row.playlistId);
    }
    store.forgetRemovedRows(present, unsure);

    // Un título puede tener varias filas (dos copias, dos listas): la más
    // reciente representa la posición; con que una esté entera, está visto.
    final latest = <String, TraktLocalEntry>{};
    final seen = <String, TraktLocalEntry>{};
    final unmatched = <String, TraktUnmatched>{};
    for (final e in entries) {
      final ref = e.id.ref;
      if (ref == null || !e.id.confident) _noteUnmatched(unmatched, e);
      if (ref == null) continue;
      final had = latest[ref.key];
      if (had == null || e.row.lastWatched.isAfter(had.row.lastWatched)) {
        latest[ref.key] = e;
      }
      if (e.state().watched && !e.id.private) {
        final w = seen[ref.key];
        if (w == null || e.row.lastWatched.isAfter(w.row.lastWatched)) {
          seen[ref.key] = e;
        }
      }
    }
    store.unmatched
      ..clear()
      ..addAll(unmatched.values.take(500));

    var writes = 0;
    final toWrite = <TraktRef>[];
    final keys = {
      ...latest.keys,
      ...store.remote.watched.keys,
      ...store.remote.playback.keys,
    };
    final delivered = {for (final s in store.sent) s.key};
    for (final key in keys) {
      final entry = latest[key];
      final local = entry?.state(store.clockOffset);
      final remote = _remoteState(key);
      final action = mergeTraktTitle(
        local,
        remote,
        reconciled: store.agreed.containsKey(key) ||
            store.applied.containsKey(key) ||
            delivered.contains(key),
      );
      if (local != null &&
          remote.resumable &&
          (action == TraktMergeAction.none ||
              action == TraktMergeAction.uploadWatched)) {
        if ((remote.progress! - local.fraction).abs() < 0.01) {
          store.agree(key, local.at);
        } else if (remote.pausedAt!.difference(local.at) >=
            const Duration(minutes: 1)) {
          // Se decidió conservar lo de aquí frente a ESTA posición de Trakt:
          // no volver a planteárselo hasta que allí cambie algo.
          store.applied[key] = _remoteStamp(key);
        }
      }
      switch (action) {
        case TraktMergeAction.applyWatched || TraktMergeAction.applyPosition:
          final wanted = action == TraktMergeAction.applyWatched
              ? options.history
              : options.progress;
          if (!wanted || store.applied[key] == _remoteStamp(key)) break;
          // Se desmarcó aquí después de eso: no se repone, aunque Trakt lo
          // devuelva con otra fecha (redondea) o acabe de recibirlo.
          if (_remoteStamp(key) <= (store.unwatched[key] ?? 0)) break;
          if (entry != null) {
            if (await _write(key, action, entry: entry)) writes++;
          } else {
            final ref = store.remote.refFor(key);
            if (ref != null) toWrite.add(ref);
          }
        case TraktMergeAction.uploadPosition:
          if (options.progress) _uploadPosition(entry!, up);
        case TraktMergeAction.uploadWatched || TraktMergeAction.none:
          break;
      }
      final whole = seen[key];
      if (options.history &&
          whole != null &&
          !store.remote.watched.containsKey(key)) {
        _uploadWatched(whole, up);
      }
    }

    writes += await _writeNew(toWrite, preferred);
    return writes;
  }

  void _noteUnmatched(Map<String, TraktUnmatched> out, TraktLocalEntry e) {
    final id = e.id;
    // Emparejarlo a mano busca su título en Trakt.
    if (id.private || id.link.isEmpty || store.ignored.contains(id.link)) return;
    if (!e.state().started && !e.state().watched) return;
    // Deducido por título y ya visto allí: no hay nada que decidir.
    final ref = id.ref;
    if (ref != null && store.remote.watched.containsKey(ref.key)) return;
    out[id.link] = TraktUnmatched(
      link: id.link,
      isShow: id.isShow,
      title: id.title,
      year: id.year,
      count: (out[id.link]?.count ?? 0) + 1,
    );
  }

  /// Lo anterior a «Solo lo nuevo» no se envía nunca. Lo visto con el envío
  /// apagado lo para después [TraktOutbox.admits].
  bool _mayUpload(TraktLocalEntry e) {
    final ref = e.id.ref!;
    // Fechado en el futuro (el reloj de la TV estaba mal): no se sabe si se vio
    // con el envío encendido, y Trakt lo registraría en una fecha absurda.
    if (e.row.lastWatched.difference(_now()) > const Duration(days: 1)) {
      return false;
    }
    if (e.id.private || !e.id.confident || store.excluded.contains(ref.key)) return false;
    // Se vio en otro aparato: contarlo a Trakt es cosa de aquel.
    if (store.isForeign(e.row.playlistId, e.row.lastWatched)) {
      return false;
    }
    final since = store.connectedAt;
    return store.decision != TraktUploadDecision.downloadOnly ||
        since == null ||
        e.row.lastWatched.isAfter(since);
  }

  bool _markedUnwatched(String key, DateTime at) {
    final since = store.unwatched[key];
    return since != null && at.millisecondsSinceEpoch <= since;
  }

  bool _queued(String key, TraktOpType type) =>
      store.outbox.any((o) => o.target == key && o.type == type);

  /// La fila la escribió una sincronización: si ya no está en Trakt es porque el
  /// usuario lo quitó allí, y subirla de nuevo se lo devolvería.
  bool _cameFromTrakt(String key, DateTime at) {
    final stamp = store.applied[key];
    return stamp != null &&
        (at.millisecondsSinceEpoch - stamp).abs() < 60 * 1000;
  }

  /// ¿Ya estaba aquí al conectar o al restaurar la copia?
  List<TraktOp> _bucket(_Uploads up, TraktLocalEntry e) {
    final since = store.connectedAt;
    return since != null && e.row.lastWatched.isAfter(since)
        ? up.recent
        : up.old;
  }

  void _uploadWatched(TraktLocalEntry e, _Uploads up) {
    final ref = e.id.ref!;
    final at = store.toServer(e.row.lastWatched);
    if (!_mayUpload(e) ||
        store.alreadySent(ref.key, at) ||
        _markedUnwatched(ref.key, at) ||
        _cameFromTrakt(ref.key, at) ||
        _queued(ref.key, TraktOpType.history)) {
      return;
    }
    _bucket(up, e).add(TraktOp(
      type: TraktOpType.history,
      target: ref.key,
      title: ref.title,
      year: ref.year,
      at: at,
      bulk: true,
    ));
  }

  /// Una posición no posterior a la última que Trakt tuvo ya se entregó: si no
  /// está allí, el usuario la quitó (o Trakt no guarda las de ese tramo).
  bool _alreadyDelivered(String key, DateTime at) {
    final last = store.agreed[key];
    return last != null && at.millisecondsSinceEpoch <= last + 60 * 1000;
  }

  void _uploadPosition(TraktLocalEntry e, _Uploads up) {
    final ref = e.id.ref!;
    final at = store.toServer(e.row.lastWatched);
    final f = e.state().fraction;
    // Trakt fecha la pausa al recibirla: subir algo de hace meses lo pondría
    // el primero de «Continuar viendo» en todos los aparatos.
    final fresh = _now().difference(e.row.lastWatched).inDays <= 30;
    if (!_mayUpload(e) ||
        f < 0.01 ||
        !fresh ||
        _alreadyDelivered(ref.key, at) ||
        _queued(ref.key, TraktOpType.pause)) {
      return;
    }
    _bucket(up, e).add(TraktOp(
      type: TraktOpType.pause,
      target: ref.key,
      title: ref.title,
      year: ref.year,
      at: at,
      progress: f * 100,
      bulk: true,
    ));
  }

  /// Vuelca en el historial títulos que aquí no tenían fila.
  Future<int> _writeNew(List<TraktRef> refs, String? preferred) async {
    if (refs.isEmpty) return 0;
    final targets = await library.locate(refs, preferred: preferred);
    var n = 0;
    // En una transacción: la primera vez pueden ser miles de filas.
    await library.transaction(() async {
      for (final ref in refs) {
        final t = targets[ref.key];
        if (t == null) continue; // no está en las listas (o aún sin cargar)
        final action = _remoteState(ref.key).resumable
            ? TraktMergeAction.applyPosition
            : TraktMergeAction.applyWatched;
        if (await _write(ref.key, action, target: t)) n++;
      }
    });
    return n;
  }

  Future<bool> _write(
    String key,
    TraktMergeAction action, {
    TraktLocalEntry? entry,
    TraktLocalTarget? target,
  }) async {
    final remote = _remoteState(key);
    final ref = store.remote.refFor(key)!;
    final minutes = store.remote.runtimeOf(ref);
    final known = entry?.row.totalDuration;
    var total = known != null && known > Duration.zero ? known : null;
    total ??= target?.duration;
    if (total == null && minutes != null && minutes > 0) {
      total = Duration(minutes: minutes);
    }
    final position = action == TraktMergeAction.applyPosition;
    // Sin duración, un porcentaje no dice dónde reanudar.
    if (total == null && position) return false;
    total ??= Duration(minutes: ref.kind == TraktKind.movie ? 100 : 45);

    final at = position ? remote.pausedAt! : remote.watchedAt!;
    final row = entry?.row;
    await _history.saveWatchHistory(WatchHistory(
      playlistId: row?.playlistId ?? target!.playlistId,
      contentType: row?.contentType ?? target!.type,
      streamId: row?.streamId ?? target!.streamId,
      seriesId: row?.seriesId ?? target?.seriesId,
      watchDuration: position ? total * remote.progress! : total,
      totalDuration: total,
      lastWatched: store.toLocal(at),
      imagePath: row?.imagePath ?? target?.image,
      title: (row?.title ?? '').isNotEmpty ? row!.title : target?.title ?? '',
      containerExtension: row?.containerExtension,
      providerId: row?.providerId,
    ));
    store.applied[key] = _remoteStamp(key);
    store.appliedTo[key] = row?.playlistId ?? target!.playlistId;
    if (position) store.agree(key, at);
    return true;
  }

  /// Reaplica lo ya bajado, sin red: tras abrir por primera vez una serie, sus
  /// episodios acaban de aparecer en el catálogo.
  /// O tras cargar el catálogo: los títulos sin id se buscan en él otra vez.
  Future<int> applyKnown(TraktSyncOptions options, {String? preferred}) async {
    final linked = await library.linkByTitle();
    final n = await _merge(options, preferred, _Uploads());
    if (store.lastSyncAt != null) await _countReceived(options);
    if (n > 0 || linked > 0) {
      await store.save();
      await store.saveCache();
    }
    return n;
  }

  /// Solo las posiciones: barato, para llamarlo al abrir una ficha.
  Future<int> pullPositions(
    TraktSyncOptions options, {
    String? preferred,
  }) async {
    if (!options.progress) return 0;
    await _pullPlayback();
    return applyKnown(options, preferred: preferred);
  }

  /// El envío se enciende de nuevo: lo añadido y quitado en «Mi lista» mientras
  /// estuvo apagado se queda solo aquí.
  Future<void> muteWishes() async {
    // Sin copia común aún no se ha comparado nada: ya se pedirá permiso.
    if (store.wishBefore == null) return;
    final local = {
      for (final i in await TmdbWishlistService.getItems())
        '${i.id}|${i.mediaType.name}',
      ...(await library.favorites()).byKey.keys,
    };
    store.mutedAdds.addAll(local.difference(store.wishBase));
    store.mutedRemovals.addAll(store.wishBase.difference(local));
  }

  /// Hasta cuándo llega lo visto aquí. Con el reloj atrasado respecto a cuando
  /// se vio, «ahora» no bastaría para dejarlo atrás.
  Future<DateTime> seenUntil() async {
    final now = _now();
    var last = now;
    for (final r in await _history.getAllWatchHistory()) {
      if (r.lastWatched.isAfter(last) &&
          r.lastWatched.difference(now) <= const Duration(days: 1)) {
        last = r.lastWatched;
      }
    }
    return last;
  }

  // ── Deseos ────────────────────────────────────────────────────────────────

  /// «Mi lista» es una sola: los títulos guardados sin estar en ninguna lista
  /// (los deseos) y los favoritos de película y serie. Con el envío encendido,
  /// añadir o quitar en un sitio lo hace en el otro. Apagado, los favoritos no
  /// se mueven por lo que pase en Trakt: solo entran y salen deseos.
  Future<void> _syncWatchlist(
    _Uploads up, {
    required bool changed,
  }) async {
    final items = await TmdbWishlistService.getItems();
    String keyOf(TmdbSearchResult i) => '${i.id}|${i.mediaType.name}';
    final byKey = {for (final i in items) keyOf(i): i};
    await store.keepForeignWishes(byKey.keys.toSet());
    final favs = await library.favorites();
    final known = store.wishFavorites;
    final local = {
      ...byKey.keys,
      ...favs.byKey.keys,
      // Su favorito sigue ahí, pero hoy no se reconoce (catálogo sin cargar,
      // categoría recién ocultada): no se ha quitado.
      for (final e in (known ?? const {}).entries)
        if (e.value.any(favs.rows.contains)) e.key,
    };
    var lost = false;
    for (final e in (known ?? const <String, List<String>>{}).entries) {
      // Se fue con su lista: si está en Trakt, vuelve como deseo.
      if (!local.contains(e.key) &&
          !e.value.any((r) => favs.playlists.contains(r.split('|').first))) {
        if (store.wishBase.remove(e.key)) lost = true;
      }
    }
    store.wishFavorites = {
      for (final e in (known ?? const <String, List<String>>{}).entries)
        if (local.contains(e.key) && e.value.any(favs.rows.contains))
          e.key: e.value,
      for (final e in favs.byKey.entries)
        e.key: [for (final f in e.value) TraktFavorites.rowKey(f)],
    };
    final before = store.wishBefore ??= {...local};
    // Los favoritos de antes de que contaran no suben sin permiso.
    if (known == null) before.addAll(favs.byKey.keys);
    // Lo que aún no está en Trakt pudo llegar de otro aparato antes de que se
    // señalara: con la sincronización de Drive encendida, se pregunta.
    if (!store.savedOriginKnown) {
      if (await driveSyncEnabled.read()) {
        before.addAll(local.difference(store.wishBase));
      }
      store.savedOriginKnown = true;
    }
    // Callados mientras sigan como estaban: si después se quita y se vuelve a
    // añadir con el envío encendido, eso ya es algo nuevo.
    store.mutedAdds.retainAll(local);
    store.mutedRemovals.removeAll(local);
    before.retainAll(local);
    store.excluded.removeWhere((k) => k.contains('|') && !local.contains(k));
    if (!changed &&
        !lost &&
        store.remote.wishes != null &&
        local.length == store.wishBase.length &&
        local.containsAll(store.wishBase)) {
      return;
    }
    final remoteItems = await client.watchlist();
    final remote = {for (final t in remoteItems) t.wishKey: t};
    store.remote.wishes = remote.keys.toSet();
    for (final t in remoteItems) {
      store.remote.titles['${t.isShow ? 's' : 'm'}:${t.tmdb}'] ??=
          (t.title, t.year, null);
    }
    // Lo que espera en la cola ya cuenta como hecho.
    final there = remote.keys.toSet();
    for (final o in store.outbox) {
      if (o.type == TraktOpType.wishAdd) there.add(o.target);
      if (o.type == TraktOpType.wishRemove) there.remove(o.target);
    }
    final m = mergeTraktWishlist(
      base: store.wishBase,
      local: local,
      remote: there,
    );

    // Vuelve desde Trakt: quitarlo aquí después ya es cosa de este aparato.
    store.mutedRemovals.removeAll(m.addLocal);

    for (final k in m.removeLocal) {
      if (byKey[k] case final item?) await TmdbWishlistService.remove(item);
      final rows = favs.byKey[k];
      // Solo recibiendo, un favorito es de este aparato: no se toca.
      if (rows == null || !client.mayWrite()) {
        // Tampoco se devuelve allí lo que el usuario quitó allí.
        if (byKey[k] == null) store.mutedAdds.add(k);
        continue;
      }
      await FavoritesRepository()
          .removeFavorites([for (final f in rows) f.id], forgetWish: false);
      store.wishFavorites!.remove(k);
    }
    // Se insertan al principio: del más antiguo al más reciente.
    for (final t in remoteItems.reversed) {
      if (!m.addLocal.contains(t.wishKey)) continue;
      String? poster;
      try {
        poster = await posterOf?.call(t);
      } catch (_) {
        // Sin carátula se ve el título.
      }
      final item = TmdbSearchResult(
        id: t.tmdb,
        mediaType: t.isShow ? TmdbMediaType.tv : TmdbMediaType.movie,
        title: t.title,
        posterPath: poster,
        releaseDate: t.year == null ? null : '${t.year}-01-01',
        voteAverage: 0,
      );
      // `toggle` lo quitaría si el usuario lo añadió mientras tanto.
      if (!await TmdbWishlistService.contains(item)) {
        await TmdbWishlistService.toggle(item);
      }
    }

    final now = _now();
    final private = await library.privateTitles(m.addRemote.toSet());
    for (final k in m.addRemote) {
      final title = byKey[k]?.title ?? favs.byKey[k]?.first.name;
      // Sin título: un favorito que hoy no se reconoce.
      if (title == null || private.contains(k) || isAdultTitle(title)) continue;
      // Se guardó en otro aparato: contarlo a Trakt es cosa de aquel.
      final own = byKey.containsKey(k) && !store.isForeignWish(k) ||
          (favs.byKey[k] ?? const []).any((f) =>
              !store.isForeignFavorite(TraktFavorites.rowKey(f), f.createdAt));
      if (!own) continue;
      // Con la lista de Trakt llena, insistir en cada vuelta no la vacía.
      if (store.excluded.contains(k) || store.accountLimitHit) continue;
      (before.contains(k) ? up.old : up.recent).add(TraktOp(
        type: TraktOpType.wishAdd,
        target: k,
        title: title,
        at: now,
        bulk: true,
      ));
    }
    for (final k in m.removeRemote) {
      up.recent.add(TraktOp(type: TraktOpType.wishRemove, target: k, at: now));
    }
    // La copia común es SOLO lo que ambos tienen de verdad. Si incluyera lo que
    // aún no ha llegado a Trakt, la siguiente vuelta lo tomaría por borrado
    // allí y lo quitaría también de aquí.
    final here = local.difference(m.removeLocal).union(m.addLocal);
    store.wishBase
      ..clear()
      ..addAll(here.intersection(remote.keys.toSet()))
      ..addAll(m.removeRemote);
  }
}
