import 'dart:async';

import 'package:drift/drift.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/favorite.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/utils/adult_content.dart';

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
    this.private = false,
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

  /// De una categoría oculta, bloqueada o de adultos: no sale hacia Trakt.
  final bool private;
}

/// Lo que nunca se cuenta fuera, se haya dado o no el PIN: categorías ocultas,
/// bloqueadas y de adultos (por su nombre; las listas no traen otra marca).
class TraktPrivacy {
  const TraktPrivacy(this._categories, this._adult);

  /// Las preferencias no distinguen de qué lista ni tipo es cada categoría.
  final Set<String> _categories;

  /// `lista|tipo|categoría`.
  final Set<String> _adult;

  static Future<TraktPrivacy> load(AppDatabase db) async => TraktPrivacy(
        {
          ...await UserPreferences.getHiddenCategories(),
          ...await UserPreferences.getLockedCategories(),
        },
        {
          for (final r in await db
              .customSelect('SELECT playlist_id AS p, type AS t, '
                  'category_id AS c, category_name AS n FROM categories')
              .get())
            if (isAdultCategory(r.read<String>('n')))
              '${r.read<String>('p')}|${r.read<String>('t')}|'
                  '${r.read<String>('c')}',
        },
      );

  bool hides(
    String playlistId,
    String? categoryId, {
    required bool isShow,
    String? title,
    String? group,
  }) =>
      _categories.contains(categoryId) ||
      _adult.contains(
          '$playlistId|${isShow ? 'series' : 'vod'}|$categoryId') ||
      isAdultCategory(group) ||
      isAdultTitle(title);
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

/// Lo que «Mi lista» guarda como favoritos de película y serie.
class TraktFavorites {
  const TraktFavorites(this.byKey, this.rows, this.playlists);

  /// Clave de deseo → sus filas. Solo lo que se identifica con seguridad y no
  /// es de una categoría privada.
  final Map<String, List<Favorite>> byKey;

  /// Todas las filas, identificadas o no: ver [rowKey].
  final Set<String> rows;
  final Set<String> playlists;

  static String rowKey(Favorite f) =>
      '${f.playlistId}|${f.contentType.name}|${f.streamId}';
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
    required bool private,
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
        private: private,
      );
    }
    return TraktIdentity(
      link: link,
      isShow: isShow,
      title: clean,
      year: y,
      ref: tmdb == null || tmdb <= 0 ? null : make(tmdb, clean, y),
      confident: tmdb != null && tmdb > 0,
      private: private,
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
    if (byPlaylist.isEmpty) return out;
    final privacy = await TraktPrivacy.load(_db);
    for (final e in byPlaylist.entries) {
      for (final part in _chunks(e.value)) {
        out.addAll(await _resolveChunk(e.key, part, privacy));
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
    TraktPrivacy privacy,
  ) async {
    final ids = {for (final r in rows) r.streamId};
    final found = <String, TraktIdentity>{};

    final v = _db.vodStreams;
    final vod = _db.selectOnly(v)
      ..addColumns([v.streamId, v.name, v.tmdbId, v.categoryId])
      ..where(v.playlistId.equals(pid) & v.streamId.isIn(ids));
    final movies = {
      for (final r in await vod.get())
        r.read(v.streamId)!: (r.read(v.name)!, r.read(v.tmdbId), r.read(v.categoryId)),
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
          private: privacy.hides(pid, m.$3, isShow: false, title: m.$1),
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
          private: privacy.hides(pid, s.$4, isShow: true, title: s.$1),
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
      privacy,
    );
    return [
      for (final r in rows)
        if (found[_rowKey(r)] case final TraktIdentity id)
          TraktLocalEntry(r, id),
    ];
  }

  static String _rowKey(WatchHistory r) =>
      '${r.contentType.index}|${r.streamId}';

  Future<Map<String, (String, int?, int?, String?)>> _seriesById(
    String pid,
    Set<String> ids,
  ) async {
    if (ids.isEmpty) return const {};
    final s = _db.seriesStreams;
    final q = _db.selectOnly(s)
      ..addColumns(
          [s.seriesId, s.name, s.tmdbId, s.releaseDate, s.categoryId])
      ..where(s.playlistId.equals(pid) & s.seriesId.isIn(ids));
    return {
      for (final r in await q.get())
        r.read(s.seriesId)!: (
          r.read(s.name)!,
          r.read(s.tmdbId),
          _yearFrom(r.read(s.releaseDate)),
          r.read(s.categoryId),
        ),
    };
  }

  /// Los favoritos de todas las listas, con el título de TMDb que son.
  Future<TraktFavorites> favorites() async {
    final all = [
      for (final f in await _db.getAllFavoritesAcrossPlaylists())
        if (f.contentType != ContentType.liveStream) f,
    ];
    final byKey = <String, List<Favorite>>{};
    void offer(Favorite f, TraktIdentity? id) {
      final ref = id?.ref;
      if (ref == null || !id!.confident || id.private) return;
      (byKey['${ref.tmdb}|${id.isShow ? 'tv' : 'movie'}'] ??= []).add(f);
    }

    final privacy = all.isEmpty ? null : await TraktPrivacy.load(_db);
    final series = <String, Set<String>>{};
    for (final f in all) {
      if (f.contentType == ContentType.series) {
        (series[f.playlistId] ??= {}).add(f.streamId);
      }
    }
    final shows = {
      for (final e in series.entries) e.key: await _seriesById(e.key, e.value),
    };
    // Una película se resuelve como una fila de historial. En M3U el favorito
    // lleva aparte el id de su entrada.
    final movies = {
      for (final f in all)
        if (f.contentType == ContentType.vod)
          (f.playlistId, f.m3uItemId ?? f.streamId): f,
    };
    for (final e in await resolve([
      for (final (pid, id) in movies.keys)
        WatchHistory(
          playlistId: pid,
          contentType: ContentType.vod,
          streamId: id,
          lastWatched: DateTime(2000),
          title: '',
        ),
    ])) {
      offer(movies[(e.row.playlistId, e.row.streamId)]!, e.id);
    }
    for (final f in all) {
      if (f.contentType != ContentType.series) continue;
      final s = shows[f.playlistId]?[f.streamId];
      if (s == null) continue;
      offer(
        f,
        _identity(
          link: traktLinkKey(
              isShow: true, playlistId: f.playlistId, id: f.streamId),
          isShow: true,
          title: s.$1,
          tmdb: s.$2,
          year: s.$3,
          private:
              privacy!.hides(f.playlistId, s.$4, isShow: true, title: s.$1),
        ),
      );
    }
    return TraktFavorites(
      byKey,
      {for (final f in all) TraktFavorites.rowKey(f)},
      {for (final p in await _db.select(_db.playlists).get()) p.id},
    );
  }

  static int? _yearFrom(String? date) {
    final m = RegExp(r'^(?:19|20)\d{2}').firstMatch(date?.trim() ?? '');
    return m == null ? null : int.parse(m.group(0)!);
  }

  Future<void> _resolveM3u(
    String pid,
    List<WatchHistory> rows,
    Map<String, TraktIdentity> found,
    TraktPrivacy privacy,
  ) async {
    if (rows.isEmpty) return;
    final i = _db.m3uItems;
    final q = _db.selectOnly(i)
      ..addColumns(
          [i.id, i.name, i.url, i.categoryId, i.groupTitle, i.groupName])
      ..where(
        i.playlistId.equals(pid) & i.id.isIn({for (final r in rows) r.streamId}),
      );
    final items = {
      for (final r in await q.get())
        r.read(i.id)!: (
          r.read(i.name) ?? '',
          r.read(i.url)!,
          // El grupo se mira también suelto: puede no tener categoría propia.
          [false, true].any((isShow) => privacy.hides(
                pid,
                r.read(i.categoryId),
                isShow: isShow,
                title: r.read(i.name),
                group: '${r.read(i.groupTitle) ?? ''} '
                    '${r.read(i.groupName) ?? ''}',
              )),
        ),
    };
    if (items.isEmpty) return;
    final eps = await (_db.select(_db.m3uEpisodes)
          ..where((t) =>
              t.playlistId.equals(pid) &
              t.url.isIn({for (final e in items.values) e.$2})))
        .get();
    final byUrl = {for (final e in eps) e.url: e};
    final names = eps.isEmpty
        ? const <String, (String, String?)>{}
        : {
            for (final s in await (_db.select(_db.m3uSeries)
                  ..where((t) =>
                      t.playlistId.equals(pid) &
                      t.seriesId.isIn({for (final e in eps) e.seriesId})))
                .get())
              s.seriesId: (s.name, s.categoryId),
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
          private: item.$3,
        );
        continue;
      }
      final e = byUrl[item.$2];
      if (e == null) continue;
      final series = names[e.seriesId];
      found[_rowKey(r)] = _identity(
        link: traktLinkKey(isShow: true, playlistId: pid, id: e.seriesId),
        isShow: true,
        title: series?.$1 ?? item.$1,
        tmdb: null,
        private: item.$3 ||
            [e.categoryId, series?.$2].any((c) =>
                privacy.hides(pid, c, isShow: true, title: series?.$1)),
        season: e.seasonNumber,
        number: e.episodeNumber,
      );
    }
  }

  /// ¿No debe contarse fuera? Para lo recibido por casting: aquí un episodio
  /// puede no estar cargado aún, pero su serie sí.
  Future<bool> isPrivate({
    required String playlistId,
    required String streamId,
    required ContentType type,
    String seriesId = '',
    String title = '',
  }) async {
    if (isAdultTitle(title)) return true;
    if (playlistId.isEmpty) return false;
    if (seriesId.isNotEmpty) {
      final s = (await _seriesById(playlistId, {seriesId}))[seriesId];
      if (s != null) {
        final privacy = await TraktPrivacy.load(_db);
        if (privacy.hides(playlistId, s.$4, isShow: true, title: s.$1)) {
          return true;
        }
      }
    }
    final id = await identify(
        playlistId: playlistId, streamId: streamId, type: type);
    return id?.private ?? false;
  }

  /// Cuáles de estos títulos (`603|movie`, `1399|tv`) solo están aquí en sitios
  /// privados. Con otra copia a la vista, el título no delata nada.
  Future<Set<String>> privateTitles(Set<String> wishKeys) async {
    if (wishKeys.isEmpty) return const {};
    final privacy = await TraktPrivacy.load(_db);
    final hidden = <String>{}, shown = <String>{};
    Future<void> look(String sql, List<Object> args,
        String Function(QueryRow) keyOf, bool isShow) async {
      final rows = await _db.customSelect(sql, variables: [
        for (final a in args)
          a is int ? Variable.withInt(a) : Variable.withString('$a'),
      ]).get();
      for (final r in rows) {
        final p = r.read<String>('p'), c = r.readNullable<String>('c');
        (privacy.hides(p, c,
                    isShow: isShow,
                    title: r.readNullable<String>('n'),
                    group: r.readNullable<String>('g'))
                ? hidden
                : shown)
            .add(keyOf(r));
      }
    }

    for (final isShow in const [false, true]) {
      final suffix = isShow ? '|tv' : '|movie';
      final ids = {
        for (final k in wishKeys)
          if (k.endsWith(suffix))
            if (int.tryParse(k.substring(0, k.indexOf('|'))) case final int id)
              id,
      };
      final (table, idColumn) = isShow
          ? ('series_streams', 'series_id')
          : ('vod_streams', 'stream_id');
      for (final part in _chunks(ids)) {
        await look(
          'SELECT playlist_id AS p, category_id AS c, name AS n, NULL AS g, '
          'tmdb_id AS t FROM $table '
          'WHERE tmdb_id IN (${List.filled(part.length, '?').join(',')})',
          part,
          (r) => '${r.read<int>('t')}$suffix',
          isShow,
        );
      }
      // Lo emparejado (a mano o por título), que no trae id propio.
      for (final e in _store.links.entries) {
        final cut = e.key.lastIndexOf('|');
        if (!ids.contains(e.value.tmdb) ||
            cut < 2 ||
            !e.key.startsWith(isShow ? 's|' : 'm|')) {
          continue;
        }
        final args = [e.key.substring(2, cut), e.key.substring(cut + 1)];
        String key(QueryRow _) => '${e.value.tmdb}$suffix';
        await look(
          'SELECT playlist_id AS p, category_id AS c, name AS n, NULL AS g '
          'FROM $table WHERE playlist_id = ? AND $idColumn = ?',
          args,
          key,
          isShow,
        );
        await look(
          isShow
              ? 'SELECT playlist_id AS p, category_id AS c, name AS n, '
                  'NULL AS g FROM m3u_series '
                  'WHERE playlist_id = ? AND series_id = ?'
              : 'SELECT playlist_id AS p, category_id AS c, name AS n, '
                  'group_title AS g FROM m3u_items '
                  'WHERE playlist_id = ? AND id = ?',
          args,
          key,
          isShow,
        );
      }
    }
    return hidden.difference(shown);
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
      final i = _db.m3uItems;
      final q = _db.selectOnly(i)
        ..addColumns([i.id, i.playlistId, i.name, i.tvgLogo])
        ..where(i.id.isIn(ids) & i.contentType.equals(ContentType.vod.index));
      for (final r in await q.get()) {
        final pid = r.read(i.playlistId)!, id = r.read(i.id)!;
        final tmdb = _store
            .links[traktLinkKey(isShow: false, playlistId: pid, id: id)]?.tmdb;
        if (tmdb == null || !movieIds.contains(tmdb)) continue;
        offer(
          'm:$tmdb',
          TraktLocalTarget(
            playlistId: pid,
            streamId: id,
            title: r.read(i.name) ?? '',
            type: ContentType.vod,
            image: r.read(i.tvgLogo),
          ),
        );
      }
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
        await _locateM3uEpisodes(p.key, sids, series, wanted, offer);
      }
    }
  }

  /// Un episodio M3U se guarda en el historial con el id de su entrada, que se
  /// encuentra por la dirección.
  Future<void> _locateM3uEpisodes(
    String pid,
    List<String> sids,
    Map<(String, String), (int, String?)> series,
    Map<int, Set<(int, int)>> wanted,
    void Function(String, TraktLocalTarget) offer,
  ) async {
    final eps = {
      for (final e in await (_db.select(_db.m3uEpisodes)
            ..where((t) => t.playlistId.equals(pid) & t.seriesId.isIn(sids)))
          .get())
        if (wanted[series[(pid, e.seriesId)]!.$1]
                ?.contains((e.seasonNumber, e.episodeNumber)) ??
            false)
          e.url: e,
    };
    final i = _db.m3uItems;
    for (final urls in _chunks(eps.keys)) {
      final q = _db.selectOnly(i)
        ..addColumns([i.id, i.url])
        ..where(i.playlistId.equals(pid) & i.url.isIn(urls));
      for (final r in await q.get()) {
        final e = eps[r.read(i.url)!]!;
        final id = series[(pid, e.seriesId)]!.$1;
        offer(
          'e:$id:${e.seasonNumber}:${e.episodeNumber}',
          TraktLocalTarget(
            playlistId: pid,
            streamId: r.read(i.id)!,
            title: e.name,
            type: ContentType.series,
            image: e.cover,
            seriesId: e.seriesId,
          ),
        );
      }
    }
  }

  Future<void> transaction(Future<void> Function() body) =>
      _db.transaction(body);

  /// Empareja por título y año lo que las listas no identifican, y lo apunta
  /// como correspondencia automática. Solo busca los títulos que no se buscaron
  /// antes en este catálogo, en una pasada paginada y cediendo el hilo.
  Future<int> linkByTitle() async {
    if (_store.remote.titles.keys.every(_store.scannedTitles.contains)) {
      return 0;
    }
    // Con el catálogo aún sin cargar no hay donde buscar: no darlos por hechos.
    if (!(await _db.customSelect(
      'SELECT EXISTS(SELECT 1 FROM vod_streams) '
      'OR EXISTS(SELECT 1 FROM series_streams) '
      'OR EXISTS(SELECT 1 FROM m3u_items) AS e',
    ).getSingle())
        .read<bool>('e')) {
      return 0;
    }
    // Año → inicial → títulos: comparar cada fila con todos los del año sería
    // demasiado para la TV.
    final movies = <int, Map<String, List<(int, String, String)>>>{};
    final shows = <int, Map<String, List<(int, String, String)>>>{};
    for (final e in _store.remote.titles.entries) {
      if (!_store.scannedTitles.add(e.key)) continue;
      final (title, year, _) = e.value;
      final norm = TraktMatch.normalize(title);
      if (year == null || norm.isEmpty) continue;
      final id = e.key.length > 2 ? int.tryParse(e.key.substring(2)) : null;
      if (id == null) continue; // copia guardada dañada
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
      Map<int, Map<String, List<(int, String, String)>>> index, {
      String where = 'tmdb_id IS NULL',
    }) async {
      if (index.isEmpty) return;
      var after = 0;
      while (true) {
        final rows = await _db.customSelect(
          'SELECT rowid AS r, $idColumn AS id, playlist_id AS p, name AS n, '
          '$yearColumn AS d FROM $table '
          'WHERE rowid > ? AND $where ORDER BY rowid LIMIT 200',
          variables: [Variable.withInt(after)],
        ).get();
        if (rows.isEmpty) return;
        for (final row in rows) {
          after = row.read<int>('r');
          final name = row.readNullable<String>('n') ?? '';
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

    // `release_year` sale del propio título al guardar el catálogo.
    const year = 'CAST(release_year AS TEXT)';
    await pass('vod_streams', 'stream_id', year, false, movies);
    await pass('series_streams', 'series_id', 'COALESCE(release_date, $year)',
        true, shows);
    // Una lista M3U nunca trae ids de TMDb: solo se puede por título y año.
    await pass('m3u_items', 'id', year, false, movies,
        where: 'content_type = ${ContentType.vod.index}');
    await pass('m3u_series', 'series_id', year, true, shows, where: '1');
    return added;
  }

  /// Cuáles de estos deseos (`603|movie`) están en alguna lista, por su id o
  /// por una correspondencia (a mano o por título y año).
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
    // Una correspondencia puede haber sobrevivido a su lista.
    final linked = <String, String>{
      for (final e in _store.links.entries)
        e.key: '${e.value.tmdb}|${e.key.startsWith('s|') ? 'tv' : 'movie'}',
    }..removeWhere((_, wish) => out.contains(wish) || !keys.contains(wish));
    if (linked.isNotEmpty) {
      final sources = await existingSources(
          {for (final k in linked.keys) k.substring(2, k.lastIndexOf('|'))});
      for (final e in linked.entries) {
        if (sources.contains(e.key.substring(2, e.key.lastIndexOf('|')))) {
          out.add(e.value);
        }
      }
    }
    return out;
  }
}
