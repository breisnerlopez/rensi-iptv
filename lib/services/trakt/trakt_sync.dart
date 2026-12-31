import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/services/tmdb_wishlist_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';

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

/// Lo que falta en Trakt. En la primera sincronización se enseña y espera el
/// permiso del usuario; después se envía solo.
class TraktUploadPlan {
  const TraktUploadPlan(this.ops);
  static const empty = TraktUploadPlan([]);

  final List<TraktOp> ops;

  int _count(TraktOpType t) => ops.where((o) => o.type == t).length;
  int get watched => _count(TraktOpType.history);
  int get positions => _count(TraktOpType.pause);
  int get wishes => _count(TraktOpType.wishAdd);
  bool get isEmpty => ops.isEmpty;
}

class TraktSyncResult {
  const TraktSyncResult({required this.localWrites, required this.plan});
  final int localWrites;

  /// Vacío salvo que haga falta preguntar.
  final TraktUploadPlan plan;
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
    // Primero lo pendiente: así lo que se baja ya lo incluye.
    await outbox.flush();

    final act = await client.lastActivities();
    final old = store.activities;
    final first = store.lastSyncAt == null;
    var watchedChanged = false, playbackChanged = false;

    if (options.history || options.progress) {
      final moviesNew = first || act.moviesWatched != old.moviesWatched;
      final showsNew = first || act.episodesWatched != old.episodesWatched;
      if (moviesNew) await _pullMovies();
      if (showsNew) await _pullShows();
      watchedChanged = moviesNew || showsNew;
      playbackChanged = first ||
          watchedChanged ||
          act.moviesPaused != old.moviesPaused ||
          act.episodesPaused != old.episodesPaused;
      if (playbackChanged) await _pullPlayback();
    }
    if (watchedChanged || playbackChanged) {
      await library.linkByTitle();
    }

    final ops = <TraktOp>[];
    var writes = 0;
    if (options.history || options.progress) {
      writes = await _merge(options, preferred, ops);
    }
    if (options.watchlist) {
      await _syncWatchlist(
        ops,
        changed: first || act.watchlist != old.watchlist,
      );
    }

    // Las marcas solo avanzan si todo lo anterior salió bien.
    // Lo que está apagado conserva la suya: al encenderlo se bajará.
    final media = options.history || options.progress;
    store.activities = TraktActivities(
      moviesWatched: media ? act.moviesWatched : old.moviesWatched,
      episodesWatched: media ? act.episodesWatched : old.episodesWatched,
      moviesPaused: media ? act.moviesPaused : old.moviesPaused,
      episodesPaused: media ? act.episodesPaused : old.episodesPaused,
      watchlist: options.watchlist ? act.watchlist : old.watchlist,
    );
    store.lastSyncAt = _now();

    var plan = TraktUploadPlan.empty;
    if (store.decision == TraktUploadDecision.pending) {
      if (ops.isEmpty) {
        store.decision = TraktUploadDecision.send;
      } else {
        plan = TraktUploadPlan(ops);
      }
    } else if (ops.isNotEmpty) {
      enqueue(ops);
    }
    await store.save();
    await store.saveCache();
    if (plan.isEmpty) await outbox.flush();
    return TraktSyncResult(localWrites: writes, plan: plan);
  }

  void enqueue(List<TraktOp> ops) {
    store.session++;
    ops.forEach(outbox.add);
  }

  // ── Bajada ────────────────────────────────────────────────────────────────

  Future<void> _pullMovies() async {
    final list = await client.watchedMovies();
    final r = store.remote;
    r.watched.removeWhere((k, _) => k.startsWith('m:'));
    for (final m in list) {
      r.watched[m.ref.key] = m.watchedAt;
      r.titles[m.ref.key] = (m.ref.title, m.ref.year, m.runtimeMinutes);
    }
  }

  Future<void> _pullShows() async {
    final list = await client.watchedShows();
    final r = store.remote;
    r.watched.removeWhere((k, _) => k.startsWith('e:'));
    for (final s in list) {
      r.titles['s:${s.tmdb}'] = (s.title, s.year, s.runtimeMinutes);
      for (final e in s.episodes.entries) {
        r.watched['e:${s.tmdb}:${e.key.$1}:${e.key.$2}'] = e.value;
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

  /// Aplica lo de Trakt aquí y apunta en [ops] lo que falta allí.
  Future<int> _merge(
    TraktSyncOptions options,
    String? preferred,
    List<TraktOp> ops,
  ) async {
    final rows = (await _history.getAllWatchHistory())
        .where((r) => r.contentType != ContentType.liveStream)
        .toList();
    final entries = await library.resolve(rows);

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
      if (e.state.watched) {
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
    for (final key in keys) {
      final entry = latest[key];
      final action = mergeTraktTitle(entry?.state, _remoteState(key));
      switch (action) {
        case TraktMergeAction.applyWatched || TraktMergeAction.applyPosition:
          final wanted = action == TraktMergeAction.applyWatched
              ? options.history
              : options.progress;
          if (!wanted || store.applied[key] == _remoteStamp(key)) break;
          if (entry != null) {
            if (await _write(key, action, entry: entry)) writes++;
          } else {
            final ref = store.remote.refFor(key);
            if (ref != null) toWrite.add(ref);
          }
        case TraktMergeAction.uploadPosition:
          if (options.progress) _uploadPosition(entry!, ops);
        case TraktMergeAction.uploadWatched || TraktMergeAction.none:
          break;
      }
      final whole = seen[key];
      if (options.history &&
          whole != null &&
          !store.remote.watched.containsKey(key)) {
        _uploadWatched(whole, ops);
      }
    }

    writes += await _writeNew(toWrite, preferred);
    if (ops.length > 1) ops.sort((a, b) => a.at.compareTo(b.at));
    return writes;
  }

  void _noteUnmatched(Map<String, TraktUnmatched> out, TraktLocalEntry e) {
    final id = e.id;
    if (id.link.isEmpty || store.ignored.contains(id.link)) return;
    if (!e.state.started && !e.state.watched) return;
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

  /// Lo anterior a «Solo descargar» no se envía nunca.
  bool _mayUpload(TraktLocalEntry e) {
    final ref = e.id.ref!;
    if (!e.id.confident || store.excluded.contains(ref.key)) return false;
    final since = store.connectedAt;
    return store.decision != TraktUploadDecision.downloadOnly ||
        since == null ||
        e.row.lastWatched.isAfter(since);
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

  void _uploadWatched(TraktLocalEntry e, List<TraktOp> ops) {
    final ref = e.id.ref!;
    if (!_mayUpload(e) ||
        store.alreadySent(ref.key, e.row.lastWatched) ||
        _cameFromTrakt(ref.key, e.row.lastWatched) ||
        _queued(ref.key, TraktOpType.history)) {
      return;
    }
    ops.add(TraktOp(
      type: TraktOpType.history,
      target: ref.key,
      title: ref.title,
      year: ref.year,
      at: e.row.lastWatched,
      bulk: true,
    ));
  }

  void _uploadPosition(TraktLocalEntry e, List<TraktOp> ops) {
    final ref = e.id.ref!;
    final f = e.state.fraction;
    // Trakt fecha la pausa al recibirla: subir algo de hace meses lo pondría
    // el primero de «Continuar viendo» en todos los aparatos.
    final fresh = _now().difference(e.row.lastWatched).inDays <= 30;
    if (!_mayUpload(e) ||
        f < 0.01 ||
        !fresh ||
        _queued(ref.key, TraktOpType.pause)) {
      return;
    }
    ops.add(TraktOp(
      type: TraktOpType.pause,
      target: ref.key,
      title: ref.title,
      year: ref.year,
      at: e.row.lastWatched,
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
      lastWatched: at,
      imagePath: row?.imagePath ?? target?.image,
      title: (row?.title ?? '').isNotEmpty ? row!.title : target?.title ?? '',
      containerExtension: row?.containerExtension,
      providerId: row?.providerId,
    ));
    store.applied[key] = _remoteStamp(key);
    return true;
  }

  /// Reaplica lo ya bajado, sin red: tras abrir por primera vez una serie, sus
  /// episodios acaban de aparecer en el catálogo.
  Future<int> applyKnown(TraktSyncOptions options, {String? preferred}) async {
    final n = await _merge(options, preferred, []);
    if (n > 0) {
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

  // ── Deseos ────────────────────────────────────────────────────────────────

  Future<void> _syncWatchlist(
    List<TraktOp> ops, {
    required bool changed,
  }) async {
    final items = await TmdbWishlistService.getItems();
    String keyOf(TmdbSearchResult i) => '${i.id}|${i.mediaType.name}';
    final byKey = {for (final i in items) keyOf(i): i};
    final local = byKey.keys.toSet();
    if (!changed && local.length == store.wishBase.length &&
        local.containsAll(store.wishBase)) {
      return;
    }
    final remoteItems = await client.watchlist();
    final remote = {for (final t in remoteItems) t.wishKey: t};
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

    for (final k in m.removeLocal) {
      await TmdbWishlistService.remove(byKey[k]!);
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
    for (final k in m.addRemote) {
      // Con la lista de Trakt llena, insistir en cada vuelta no la vacía.
      if (store.excluded.contains(k) || store.accountLimitHit) continue;
      ops.add(TraktOp(
        type: TraktOpType.wishAdd,
        target: k,
        title: byKey[k]!.title,
        at: now,
        bulk: true,
      ));
    }
    for (final k in m.removeRemote) {
      ops.add(TraktOp(type: TraktOpType.wishRemove, target: k, at: now));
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
