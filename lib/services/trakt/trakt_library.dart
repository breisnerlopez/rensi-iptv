import 'dart:async';

import 'package:drift/drift.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/watch_history.dart';

import 'trakt_match.dart';
import 'trakt_merge.dart';
import 'trakt_models.dart';
import 'trakt_store.dart';

/// Identidad de una reproducción o fila de historial local.
class TraktIdentity {
  const TraktIdentity({
    required this.link,
    required this.isShow,
    required this.title,
    this.year,
    this.ref,
    this.confident = false,
  });

  /// Clave para emparejar a mano; vacía si no hay de dónde agarrarla.
  final String link;
  final bool isShow;

  /// Título de la película o de la serie tal como lo da el proveedor.
  final String title;
  final int? year;
  final TraktRef? ref;

  /// Sale de un id de TMDb o de una elección del usuario: se puede subir.
  final bool confident;
}

class TraktLocalEntry {
  const TraktLocalEntry(this.row, this.id);
  final WatchHistory row;
  final TraktIdentity id;

  /// [clockOffset] pasa la fecha local a la hora de Trakt.
  TraktLocalState state([Duration clockOffset = Duration.zero]) =>
      TraktLocalState(
        position: row.watchDuration ?? Duration.zero,
        total: row.totalDuration ?? Duration.zero,
        at: row.lastWatched.add(clockOffset),
      );
}

/// Sitio del catálogo local donde se puede guardar un visto.
class TraktLocalTarget {
  const TraktLocalTarget({
    required this.playlistId,
    required this.streamId,
    required this.title,
    required this.type,
    this.image,
    this.seriesId,
    this.duration,
  });
  final String playlistId;
  final String streamId;
  final String title;
  final ContentType type;
  final String? image;
  final String? seriesId;
  final Duration? duration;
}

/// Puente entre los ids de Trakt/TMDb y el catálogo y el historial locales.
/// Consulta por bloques: un catálogo tiene 40.000 películas y no debe cargarse.
class TraktLibrary {
  TraktLibrary(this._db, this._store);

  final AppDatabase _db;
  final TraktStore _store;

  static const _chunk = 400;

  static Iterable<List<T>> _chunks<T>(Iterable<T> all) sync* {
    final list = all.toList();
    for (var i = 0; i < list.length; i += _chunk) {
      yield list.sublist(
          i, i + _chunk > list.length ? list.length : i + _chunk);
    }
  }

  /// De [ids], las listas que siguen aquí: con su fila o con catálogo.
  Future<Set<String>> existingSources(Set<String> ids) async => {
        for (final id in ids)
          if ((await _db.customSelect(
            'SELECT EXISTS(SELECT 1 FROM playlists WHERE id = ?1) '
            'OR EXISTS(SELECT 1 FROM vod_streams WHERE playlist_id = ?1) '
            'OR EXISTS(SELECT 1 FROM series_streams WHERE playlist_id = ?1) '
            'OR EXISTS(SELECT 1 FROM m3u_items WHERE playlist_id = ?1) AS e',
            variables: [Variable.withString(id)],
          ).getSingle())
              .read<bool>('e'))
            id,
      };

  /// Cambios en la tabla de episodios: una serie cargada por primera vez puede
  /// recibir los vistos que ya se conocían.
  Stream<void> get episodesChanged => _db
      .tableUpdates(TableUpdateQuery.onTable(_db.episodes))
      .map((_) {});

  // ── De local a Trakt ──────────────────────────────────────────────────────

  TraktIdentity _identity({
    required String link,
    required bool isShow,
    required String title,
    required int? tmdb,
    int? year,
    int season = 0,
    int number = 0,
  }) {
    TraktRef make(int id, String name, int? y) => isShow
        ? TraktRef.episode(id, season, number, title: name, year: y)
        : TraktRef.movie(id, title: name, year: y);
    final y = year ?? TraktMatch.yearOf(title);
    final clean = TraktMatch.clean(title);
    final fixed = _store.links[link];
    // Lo que eligió el usuario manda sobre el id del proveedor.
    if (fixed != null && (!fixed.auto || tmdb == null)) {
      return TraktIdentity(
        link: link,
        isShow: isShow,
        title: clean,
        year: y,
        ref: make(fixed.tmdb, fixed.title, fixed.year),
        confident: !fixed.auto,
      );
    }
    return TraktIdentity(
      link: link,
      isShow: isShow,
      title: clean,
      year: y,
      ref: tmdb == null || tmdb <= 0 ? null : make(tmdb, clean, y),
      confident: tmdb != null && tmdb > 0,
    );
  }

  /// Identifica varias filas de historial de una vez. Las que no se pueden
  /// identificar de ninguna forma (sin catálogo) no aparecen.
  Future<List<TraktLocalEntry>> resolve(List<WatchHistory> rows) async {
    final byPlaylist = <String, List<WatchHistory>>{};
    for (final r in rows) {
      if (r.contentType == ContentType.liveStream) continue;
      // Lo recibido por casting se guarda aparte, con su lista de origen.
      final pid = r.playlistId.startsWith('__cast__')
          ? (r.providerId ?? '')
          : r.playlistId;
      if (pid.isEmpty) continue;
      (byPlaylist[pid] ??= []).add(r);
    }
    final out = <TraktLocalEntry>[];
    for (final e in byPlaylist.entries) {
      for (final part in _chunks(e.value)) {
        out.addAll(await _resolveChunk(e.key, part));
      }
    }
    return out;
  }

  Future<TraktIdentity?> identify({
    required String playlistId,
    required String streamId,
    required ContentType type,
  }) async {
    final hit = await resolve([
      WatchHistory(
        playlistId: playlistId,
        contentType: type,
        streamId: streamId,
        lastWatched: DateTime.now(),
        title: '',
      ),
    ]);
    return hit.isEmpty ? null : hit.first.id;
  }

  Future<List<TraktLocalEntry>> _resolveChunk(
    String pid,
    List<WatchHistory> rows,
  ) async {
    final ids = {for (final r in rows) r.streamId};
    final found = <String, TraktIdentity>{};

    final v = _db.vodStreams;
    final vod = _db.selectOnly(v)
      ..addColumns([v.streamId, v.name, v.tmdbId])
      ..where(v.playlistId.equals(pid) & v.streamId.isIn(ids));
    final movies = {
      for (final r in await vod.get())
        r.read(v.streamId)!: (r.read(v.name)!, r.read(v.tmdbId)),
    };

    final ep = _db.episodes;
    final epRows = await (_db.select(ep)
          ..where((t) => t.playlistId.equals(pid) & t.episodeId.isIn(ids)))
        .get();
    final episodes = {for (final r in epRows) r.episodeId: r};
    final series = await _seriesById(
      pid,
      {for (final r in epRows) r.seriesId},
    );

    // Los ids de película y de episodio son espacios distintos en Xtream y
    // pueden coincidir: manda el tipo de la fila.
    for (final r in rows) {
      if (r.contentType == ContentType.vod) {
        final m = movies[r.streamId];
        if (m == null) continue;
        found[_rowKey(r)] = _identity(
          link: traktLinkKey(isShow: false, playlistId: pid, id: r.streamId),
          isShow: false,
          title: m.$1,
          tmdb: m.$2,
        );
      } else {
        final e = episodes[r.streamId];
        final s = e == null ? null : series[e.seriesId];
        if (e == null || s == null) continue;
        found[_rowKey(r)] = _identity(
          link: traktLinkKey(isShow: true, playlistId: pid, id: e.seriesId),
          isShow: true,
          title: s.$1,
          tmdb: s.$2,
          year: s.$3,
          season: e.season,
          number: e.episodeNum,
        );
      }
    }
    await _resolveM3u(
      pid,
      [for (final r in rows) if (!found.containsKey(_rowKey(r))) r],
      found,
    );
    return [
      for (final r in rows)
        if (found[_rowKey(r)] case final TraktIdentity id)
          TraktLocalEntry(r, id),
    ];
  }

  static String _rowKey(WatchHistory r) =>
      '${r.contentType.index}|${r.streamId}';

  Future<Map<String, (String, int?, int?)>> _seriesById(
    String pid,
    Set<String> ids,
  ) async {
    if (ids.isEmpty) return const {};
    final s = _db.seriesStreams;
    final q = _db.selectOnly(s)
      ..addColumns([s.seriesId, s.name, s.tmdbId, s.releaseDate])
      ..where(s.playlistId.equals(pid) & s.seriesId.isIn(ids));
    return {
      for (final r in await q.get())
        r.read(s.seriesId)!: (
          r.read(s.name)!,
          r.read(s.tmdbId),
          _yearFrom(r.read(s.releaseDate)),
        ),
    };
  }

  static int? _yearFrom(String? date) {
    final m = RegExp(r'^(?:19|20)\d{2}').firstMatch(date?.trim() ?? '');
    return m == null ? null : int.parse(m.group(0)!);
  }

  Future<void> _resolveM3u(
    String pid,
    List<WatchHistory> rows,
    Map<String, TraktIdentity> found,
  ) async {
    if (rows.isEmpty) return;
    final i = _db.m3uItems;
    final q = _db.selectOnly(i)
      ..addColumns([i.id, i.name, i.url])
      ..where(
        i.playlistId.equals(pid) & i.id.isIn({for (final r in rows) r.streamId}),
      );
    final items = {
      for (final r in await q.get())
        r.read(i.id)!: (r.read(i.name) ?? '', r.read(i.url)!),
    };
    if (items.isEmpty) return;
    final eps = await (_db.select(_db.m3uEpisodes)
          ..where((t) =>
              t.playlistId.equals(pid) &
              t.url.isIn({for (final e in items.values) e.$2})))
        .get();
    final byUrl = {for (final e in eps) e.url: e};
    final names = eps.isEmpty
        ? const <String, String>{}
        : {
            for (final s in await (_db.select(_db.m3uSeries)
                  ..where((t) =>
                      t.playlistId.equals(pid) &
                      t.seriesId.isIn({for (final e in eps) e.seriesId})))
                .get())
              s.seriesId: s.name,
          };
    for (final r in rows) {
      final item = items[r.streamId];
      if (item == null) continue;
      if (r.contentType == ContentType.vod) {
        found[_rowKey(r)] = _identity(
          link: traktLinkKey(isShow: false, playlistId: pid, id: r.streamId),
          isShow: false,
          title: item.$1,
          tmdb: null,
        );
        continue;
      }
      final e = byUrl[item.$2];
      if (e == null) continue;
      found[_rowKey(r)] = _identity(
        link: traktLinkKey(isShow: true, playlistId: pid, id: e.seriesId),
        isShow: true,
        title: names[e.seriesId] ?? item.$1,
        tmdb: null,
        season: e.seasonNumber,
        number: e.episodeNumber,
      );
    }
  }

  // ── De Trakt a local ──────────────────────────────────────────────────────

  /// Dónde está en las listas cada título pedido. Si hay varias copias (4K,
  /// otra lista) se elige UNA, la de [preferred] si la tiene: guardar el mismo
  /// visto en todas llenaría el historial y «Continuar viendo» de repetidos.
  Future<Map<String, TraktLocalTarget>> locate(
    Iterable<TraktRef> refs, {
    String? preferred,
  }) async {
    final out = <String, TraktLocalTarget>{};
    final movieIds = <int>{};
    final wanted = <int, Set<(int, int)>>{};
    for (final r in refs) {
      if (r.kind == TraktKind.movie) {
        movieIds.add(r.tmdb);
      } else {
        (wanted[r.tmdb] ??= {}).add((r.season, r.number));
      }
    }

    void offer(String key, TraktLocalTarget t) {
      final old = out[key];
      if (old == null ||
          (t.playlistId == preferred && old.playlistId != preferred)) {
        out[key] = t;
      }
    }

    final v = _db.vodStreams;
    Future<void> movies(Expression<bool> where, int? Function(TypedResult) id)
        async {
      final q = _db.selectOnly(v)
        ..addColumns([v.streamId, v.playlistId, v.name, v.streamIcon, v.tmdbId])
        ..where(where);
      for (final r in await q.get()) {
        final tmdb = id(r);
        if (tmdb == null || !movieIds.contains(tmdb)) continue;
        offer(
          'm:$tmdb',
          TraktLocalTarget(
            playlistId: r.read(v.playlistId)!,
            streamId: r.read(v.streamId)!,
            title: r.read(v.name)!,
            type: ContentType.vod,
            image: r.read(v.streamIcon),
          ),
        );
      }
    }

    // Correspondencias guardadas: enlace → id.
    String linkOf(TypedResult r) => traktLinkKey(
          isShow: false,
          playlistId: r.read(v.playlistId)!,
          id: r.read(v.streamId)!,
        );
    int? effective(TypedResult r) {
      final l = _store.links[linkOf(r)];
      final own = r.read(v.tmdbId);
      return l != null && (!l.auto || own == null) ? l.tmdb : own;
    }

    for (final ids in _chunks(movieIds)) {
      await movies(v.tmdbId.isIn(ids), effective);
    }
    final linkedMovies = {
      for (final e in _store.links.entries)
        if (e.key.startsWith('m|') && movieIds.contains(e.value.tmdb))
          e.key.substring(e.key.lastIndexOf('|') + 1),
    };
    for (final ids in _chunks(linkedMovies)) {
      await movies(v.streamId.isIn(ids), (r) => _store.links[linkOf(r)]?.tmdb);
    }

    if (wanted.isNotEmpty) await _locateEpisodes(wanted, offer);
    return out;
  }

  Future<void> _locateEpisodes(
    Map<int, Set<(int, int)>> wanted,
    void Function(String, TraktLocalTarget) offer,
  ) async {
    final s = _db.seriesStreams;
    // (lista, serie) → id de TMDb y carátula.
    final series = <(String, String), (int, String?)>{};
    for (final ids in _chunks(wanted.keys)) {
      final q = _db.selectOnly(s)
        ..addColumns([s.seriesId, s.playlistId, s.tmdbId, s.cover])
        ..where(s.tmdbId.isIn(ids));
      for (final r in await q.get()) {
        final pid = r.read(s.playlistId)!, sid = r.read(s.seriesId)!;
        final fixed = _store
            .links[traktLinkKey(isShow: true, playlistId: pid, id: sid)];
        final id = fixed != null && !fixed.auto
            ? fixed.tmdb
            : r.read(s.tmdbId)!;
        series[(pid, sid)] = (id, r.read(s.cover));
      }
    }
    for (final e in _store.links.entries) {
      if (!e.key.startsWith('s|') || !wanted.containsKey(e.value.tmdb)) {
        continue;
      }
      final cut = e.key.lastIndexOf('|');
      final k = (e.key.substring(2, cut), e.key.substring(cut + 1));
      series[k] ??= (e.value.tmdb, null);
    }
    final byPlaylist = <String, Set<String>>{};
    for (final (pid, sid) in series.keys) {
      (byPlaylist[pid] ??= {}).add(sid);
    }
    for (final p in byPlaylist.entries) {
      for (final sids in _chunks(p.value)) {
        final eps = await (_db.select(_db.episodes)
              ..where((t) =>
                  t.playlistId.equals(p.key) & t.seriesId.isIn(sids)))
            .get();
        for (final e in eps) {
          final (id, cover) = series[(p.key, e.seriesId)]!;
          if (!(wanted[id]?.contains((e.season, e.episodeNum)) ?? false)) {
            continue;
          }
          offer(
            'e:$id:${e.season}:${e.episodeNum}',
            TraktLocalTarget(
              playlistId: p.key,
              streamId: e.episodeId,
              title: e.title,
              type: ContentType.series,
              image: (e.movieImage?.isNotEmpty ?? false) ? e.movieImage : cover,
              seriesId: e.seriesId,
              duration: (e.durationSecs ?? 0) > 0
                  ? Duration(seconds: e.durationSecs!)
                  : null,
            ),
          );
        }
      }
    }
  }

  Future<void> transaction(Future<void> Function() body) =>
      _db.transaction(body);

  /// Empareja por título y año lo que las listas no identifican, y lo apunta
  /// como correspondencia automática. Solo busca los títulos que no se buscaron
  /// antes en este catálogo, en una pasada paginada y cediendo el hilo.
  Future<int> linkByTitle() async {
    // Año → inicial → títulos: comparar cada fila con todos los del año sería
    // demasiado para la TV.
    final movies = <int, Map<String, List<(int, String, String)>>>{};
    final shows = <int, Map<String, List<(int, String, String)>>>{};
    for (final e in _store.remote.titles.entries) {
      if (!_store.scannedTitles.add(e.key)) continue;
      final (title, year, _) = e.value;
      final norm = TraktMatch.normalize(title);
      if (year == null || norm.isEmpty) continue;
      final id = int.parse(e.key.substring(2));
      ((((e.key.startsWith('m') ? movies : shows)[year] ??= {})[norm[0]] ??=
              []))
          .add((id, title, norm));
    }
    var added = 0;
    Future<void> pass(
      String table,
      String idColumn,
      String yearColumn,
      bool isShow,
      Map<int, Map<String, List<(int, String, String)>>> index,
    ) async {
      if (index.isEmpty) return;
      var after = 0;
      while (true) {
        final rows = await _db.customSelect(
          'SELECT rowid AS r, $idColumn AS id, playlist_id AS p, name AS n, '
          '$yearColumn AS d FROM $table '
          'WHERE rowid > ? AND tmdb_id IS NULL ORDER BY rowid LIMIT 200',
          variables: [Variable.withInt(after)],
        ).get();
        if (rows.isEmpty) return;
        for (final row in rows) {
          after = row.read<int>('r');
          final name = row.read<String>('n');
          final year = TraktMatch.yearOf(name) ??
              _yearFrom(row.readNullable<String>('d'));
          final sameYear = index[year];
          if (sameYear == null) continue;
          final norm = TraktMatch.normalize(name);
          final candidates = norm.isEmpty ? null : sameYear[norm[0]];
          if (candidates == null) continue;
          final key = traktLinkKey(
            isShow: isShow,
            playlistId: row.read<String>('p'),
            id: row.read<String>('id'),
          );
          if (_store.links.containsKey(key) || _store.ignored.contains(key)) {
            continue;
          }
          var best = TraktMatch.threshold;
          (int, String, String)? hit;
          for (final c in candidates) {
            final sim = TraktMatch.similarity(norm, c.$3);
            if (sim >= best) {
              best = sim;
              hit = c;
              if (sim == 1) break;
            }
          }
          if (hit != null) {
            _store.links[key] = TraktLink(hit.$1, hit.$2, year, auto: true);
            added++;
          }
        }
        await Future<void>.delayed(Duration.zero);
      }
    }

    await pass('vod_streams', 'stream_id', 'NULL', false, movies);
    await pass('series_streams', 'series_id', 'release_date', true, shows);
    return added;
  }

  /// Cuáles de estos deseos (`603|movie`) están en alguna lista.
  Future<Set<String>> availableWishes(Iterable<String> keys) async {
    final titles = [
      for (final k in keys)
        if (TraktTitle.fromWishKey(k) case final TraktTitle t) t,
    ];
    final out = <String>{};
    final v = _db.vodStreams, s = _db.seriesStreams;
    for (final ids in _chunks([for (final t in titles) if (!t.isShow) t.tmdb])) {
      final q = _db.selectOnly(v, distinct: true)
        ..addColumns([v.tmdbId])
        ..where(v.tmdbId.isIn(ids));
      out.addAll([for (final r in await q.get()) '${r.read(v.tmdbId)}|movie']);
    }
    for (final ids in _chunks([for (final t in titles) if (t.isShow) t.tmdb])) {
      final q = _db.selectOnly(s, distinct: true)
        ..addColumns([s.tmdbId])
        ..where(s.tmdbId.isIn(ids));
      out.addAll([for (final r in await q.get()) '${r.read(s.tmdbId)}|tv']);
    }
    return out;
  }
}
