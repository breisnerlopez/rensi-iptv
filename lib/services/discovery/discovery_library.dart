import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/database/title_cleaner.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/services/trakt/trakt_models.dart';
import 'package:rensi_iptv/services/trakt/trakt_store.dart';

import 'discovery_models.dart';

/// Lo que se puede enseñar ahora mismo: listas del usuario y categorías que no
/// deben asomar (ocultas, protegidas con el PIN cerrado y de adultos).
class DiscoveryScope {
  const DiscoveryScope({
    required this.playlists,
    this.activeId,
    this.excluded = const {},
    this.locked = const {},
    this.adult = const {},
    this.matches = const {},
  });

  /// La activa, primero: en empate se usa su copia.
  final List<Playlist> playlists;
  final String? activeId;

  /// Ids de categoría ocultos o bloqueados. Las preferencias no distinguen de
  /// qué lista son, igual que en el catálogo.
  final Set<String> excluded;

  /// Las bloqueadas, esté abierto el PIN o no.
  final Set<String> locked;

  /// `lista|vod|categoría` (o `series`, `live`): contenido para adultos por el nombre de su categoría.
  final Set<String> adult;

  /// Coincidencias de TMDb corregidas a mano: `lista|tv|id` → id (0 = ninguna).
  final Map<String, int> matches;

  Playlist? playlist(String id) =>
      playlists.where((p) => p.id == id).firstOrNull;

  bool shows(String playlistId, String? categoryId, {required bool series}) =>
      categoryId == null ||
      !excluded.contains(categoryId) &&
          !adult.contains(
              '$playlistId|${series ? 'series' : 'vod'}|$categoryId');

  /// Puede salir de la pantalla: a TMDb o a una notificación, que se queda en la
  /// de bloqueo. Con el PIN abierto se puede ver aquí, pero nunca esto.
  bool isPublic(String playlistId, String? categoryId,
          {required bool series}) =>
      shows(playlistId, categoryId, series: series) &&
      (categoryId == null || !locked.contains(categoryId));

  static final _adult = RegExp(
    r'(^|[^\p{L}\p{N}])(xxx|adults?|adultos?|adulte?s?|erotic\p{L}*|er[oó]tic\p{L}*|'
    r'porn\p{L}*|hentai|playboy|onlyfans)($|[^\p{L}\p{N}])|\+\s?18(?!\d)|(?<!\d)18\s?\+',
    caseSensitive: false,
    unicode: true,
  );
  static final _adultSwim = RegExp(r'adult\s+swim', caseSensitive: false);

  /// Una propuesta aparece sola en el Inicio, delante de quien esté: lo que el
  /// proveedor agrupa como adulto nunca se propone, haya PIN o no.
  static bool isAdultCategory(String name) =>
      _adult.hasMatch(name.replaceAll(_adultSwim, ' '));
}

/// Lo que Trakt aporta. Sin cuenta, [none].
class TraktKnowledge {
  const TraktKnowledge({this.shows = const {}, this.links = const {}});
  static const none = TraktKnowledge();

  /// Id de TMDb de la serie → episodio → noticia.
  final Map<int, Map<EpisodeKey, EpisodeEvidence>> shows;

  /// Correspondencias `s|lista|serie` y `m|lista|película` ([traktLinkKey]).
  final Map<String, TraktLink> links;

  /// [history] y [progress]: lo que el usuario permite usar en Ajustes.
  /// [playlists]: las que quedan; lo volcado en otra se fue con ella.
  factory TraktKnowledge.of(
    TraktStore store, {
    required bool history,
    required bool progress,
    Set<String>? playlists,
  }) {
    final shows = <int, Map<EpisodeKey, EpisodeEvidence>>{};
    void add(String key, DateTime at, EpisodeEvidence Function(DateTime) make) {
      if (!key.startsWith('e:')) return;
      // Ya se volcó al historial de aquí: esa fila, o su ausencia, es lo que
      // vale.
      final dumped = store.applied[key];
      if (dumped != null &&
          dumped >= at.millisecondsSinceEpoch &&
          (playlists == null || !store.lostWithSource(key, playlists))) {
        return;
      }
      final ref = TraktRef.fromKey(key);
      if (ref == null) return;
      final states = shows[ref.tmdb] ??= {};
      final k = (ref.season, ref.number);
      final e = make(store.toLocal(at));
      final old = states[k];
      states[k] = old == null ? e : EpisodeEvidence.merge(old, e);
    }

    if (history) {
      for (final e in store.remote.watched.entries) {
        add(
          e.key,
          e.value,
          (at) => EpisodeEvidence(
            status: EpisodeStatus.watched,
            at: at,
            fraction: 1,
            origin: EvidenceOrigin.trakt,
          ),
        );
      }
    }
    if (progress) {
      for (final e in store.remote.playback.entries) {
        final f = e.value.progress / 100;
        // El umbral de lo local: menos es haberlo abierto sin querer.
        if (f <= 0.02) continue;
        add(
          e.key,
          e.value.pausedAt,
          (at) => EpisodeEvidence(
            status: f >= kTraktWatchedFraction
                ? EpisodeStatus.watched
                : EpisodeStatus.inProgress,
            at: at,
            fraction: f.clamp(0.0, 1.0),
            origin: EvidenceOrigin.trakt,
          ),
        );
      }
    }
    return TraktKnowledge(shows: shows, links: store.links);
  }
}

/// Una serie con actividad: el punto de partida para calcular qué toca.
class SeriesAnchor {
  const SeriesAnchor(this.playlistId, this.seriesId, this.at);
  final String playlistId, seriesId;
  final DateTime at;
  String get key => '$playlistId|$seriesId';
}

/// Título que se busca en el catálogo del usuario.
class WantedTitle {
  const WantedTitle({
    required this.tmdb,
    required this.title,
    this.original,
    this.year,
  });
  final int tmdb;
  final String title;
  final String? original;
  final int? year;
}

/// Consultas del descubrimiento sobre la base local. Ninguna lee el catálogo
/// entero a memoria ni habla con el proveedor.
class DiscoveryLibrary {
  DiscoveryLibrary(this._db);

  final AppDatabase _db;

  /// Muy por debajo del tope de variables de SQLite.
  static const _chunk = 300;

  static Iterable<List<T>> _chunks<T>(Iterable<T> all) sync* {
    final l = all.toList();
    for (var i = 0; i < l.length; i += _chunk) {
      yield l.sublist(i, i + _chunk > l.length ? l.length : i + _chunk);
    }
  }

  static String _marks(int n) => List.filled(n, '?').join(', ');

  Future<List<QueryRow>> _run(String sql, [List<Object> args = const []]) =>
      _db.customSelect(sql, variables: [
        for (final a in args)
          a is int ? Variable.withInt(a) : Variable.withString(a as String),
      ]).get();

  /// Drift guarda las fechas en segundos.
  static DateTime _date(int? s) =>
      DateTime.fromMillisecondsSinceEpoch((s ?? 0) * 1000);

  static String? _text(String? s) => s == null || s.trim().isEmpty ? null : s;

  // ── Ámbito ────────────────────────────────────────────────────────────────

  /// Categorías cuyo nombre es de adultos, de todas las listas.
  Future<Set<String>> adultCategories() async => {
        for (final r in await _run(
            "SELECT playlist_id AS p, category_id AS c, category_name AS n, "
            "type AS t FROM categories WHERE type IN ('live', 'vod', 'series')"))
          if (DiscoveryScope.isAdultCategory(r.read<String>('n')))
            '${r.read<String>('p')}|${r.read<String>('t')}|${r.read<String>('c')}',
      };

  /// Clave de una fila de historial en [watchedCategories]: tipo e id. Una
  /// película y un episodio pueden compartir número en el proveedor; sin el
  /// tipo, la categoría de uno tapaba la del otro.
  static String watchKey(ContentType type, String streamId) =>
      '${type.index}|$streamId';

  /// La categoría de cada fila de «Seguir viendo» de [playlistId], por
  /// [watchKey]. No está la que ya no tiene título en el catálogo.
  Future<Map<String, String?>> watchedCategories(
      String playlistId, Iterable<WatchHistory> rows) async {
    final out = <String, String?>{};
    Future<void> read(ContentType type, String sql,
        {bool loose = false}) async {
      final ids = {
        for (final h in rows)
          if (h.contentType == type &&
              h.playlistId == playlistId &&
              (!loose || h.seriesId == null))
            h.streamId,
      };
      for (final c in _chunks(ids)) {
        for (final r in await _run(
            '$sql IN (${_marks(c.length)})', [playlistId, ...c])) {
          out[watchKey(type, r.read<String>('id'))] =
              r.readNullable<String>('c');
        }
      }
    }

    // Los M3U guardan el elemento, sea lo que sea; van antes y lo demás manda.
    for (final t in ContentType.values) {
      await read(
          t,
          'SELECT id, category_id AS c FROM m3u_items '
          'WHERE playlist_id = ? AND id');
    }
    await read(
        ContentType.liveStream,
        'SELECT stream_id AS id, category_id AS c FROM live_streams '
        'WHERE playlist_id = ? AND stream_id');
    await read(
        ContentType.vod,
        'SELECT stream_id AS id, category_id AS c FROM vod_streams '
        'WHERE playlist_id = ? AND stream_id');
    // El historial antiguo no trae su serie: se sabe por el episodio.
    await read(
        ContentType.series,
        'SELECT e.episode_id AS id, s.category_id AS c FROM episodes e '
        'JOIN series_streams s ON s.playlist_id = e.playlist_id '
        'AND s.series_id = e.series_id '
        'WHERE e.playlist_id = ? AND e.episode_id',
        loose: true);
    final bySeries = <String, List<String>>{
      for (final h in rows)
        if (h.contentType == ContentType.series &&
            h.playlistId == playlistId &&
            h.seriesId != null)
          h.seriesId!: [],
    };
    for (final h in rows) {
      if (h.contentType == ContentType.series) {
        bySeries[h.seriesId]?.add(h.streamId);
      }
    }
    for (final c in _chunks(bySeries.keys)) {
      for (final r in await _run(
          'SELECT series_id AS id, category_id AS c FROM series_streams '
          'WHERE playlist_id = ? AND series_id IN (${_marks(c.length)})',
          [playlistId, ...c])) {
        for (final id in bySeries[r.read<String>('id')]!) {
          out[watchKey(ContentType.series, id)] = r.readNullable<String>('c');
        }
      }
    }
    return out;
  }

  /// La de una serie M3U, que no va en su elemento.
  Future<String?> m3uSeriesCategory(String playlistId, String id) async =>
      (await _run(
              'SELECT category_id AS c FROM m3u_series '
              'WHERE playlist_id = ? AND series_id = ? LIMIT 1',
              [playlistId, id]))
          .firstOrNull
          ?.readNullable<String>('c');

  // ── Series empezadas ──────────────────────────────────────────────────────

  /// Series con historial en este aparato, la más reciente primero. Una fila por
  /// serie: aunque el historial tenga miles de episodios, aquí hay cientos.
  Future<List<SeriesAnchor>> startedSeries(DiscoveryScope scope) async {
    final out = <String, SeriesAnchor>{};
    void add(String pid, String sid, DateTime at) {
      if (scope.playlist(pid) == null) return;
      final a = SeriesAnchor(pid, sid, at);
      final old = out[a.key];
      if (old == null || at.isAfter(old.at)) out[a.key] = a;
    }

    // Lo recibido por casting se guarda aparte, con su lista de origen.
    const owner = "CASE WHEN playlist_id LIKE '\\_\\_cast\\_\\_%' ESCAPE '\\' "
        'THEN provider_id ELSE playlist_id END';
    final type = ContentType.series.index;
    for (final r in await _run(
      'SELECT $owner AS p, series_id AS s, MAX(last_watched) AS at '
      'FROM watch_histories WHERE content_type = ? AND series_id IS NOT NULL '
      'GROUP BY p, s ORDER BY at DESC',
      [type],
    )) {
      final p = r.readNullable<String>('p');
      if (p == null) continue;
      add(p, r.read<String>('s'), _date(r.read<int>('at')));
    }

    // Historial antiguo, sin el enlace a su serie.
    final loose = await _run(
      'SELECT $owner AS p, stream_id AS id, last_watched AS at '
      'FROM watch_histories WHERE content_type = ? AND series_id IS NULL '
      'ORDER BY last_watched DESC LIMIT 300',
      [type],
    );
    final byPlaylist = <String, Map<String, DateTime>>{};
    for (final r in loose) {
      final p = r.readNullable<String>('p');
      if (p == null || scope.playlist(p) == null) continue;
      (byPlaylist[p] ??= {})[r.read<String>('id')] = _date(r.read<int>('at'));
    }
    for (final e in byPlaylist.entries) {
      final m3u = scope.playlist(e.key)!.type == PlaylistType.m3u;
      final rows = await _run(
        m3u
            ? 'SELECT i.id AS id, e.series_id AS s FROM m3u_items i '
                'JOIN m3u_episodes e ON e.playlist_id = i.playlist_id '
                'AND e.url = i.url WHERE i.playlist_id = ? '
                'AND i.id IN (${_marks(e.value.length)})'
            : 'SELECT episode_id AS id, series_id AS s FROM episodes '
                'WHERE playlist_id = ? '
                'AND episode_id IN (${_marks(e.value.length)})',
        [e.key, ...e.value.keys],
      );
      for (final r in rows) {
        add(e.key, r.read<String>('s'), e.value[r.read<String>('id')]!);
      }
    }
    return out.values.toList()..sort((a, b) => b.at.compareTo(a.at));
  }

  /// Series de Mi lista, de todas las fuentes.
  Future<List<SeriesAnchor>> favoriteSeries(DiscoveryScope scope) async => [
        for (final r in await _run(
          'SELECT playlist_id AS p, stream_id AS s, created_at AS at '
          'FROM favorites WHERE content_type = ? AND episode_id IS NULL '
          'ORDER BY created_at DESC LIMIT 500',
          [ContentType.series.index],
        ))
          if (scope.playlist(r.read<String>('p')) != null)
            SeriesAnchor(r.read<String>('p'), r.read<String>('s'),
                _date(r.read<int>('at'))),
      ];

  /// Dónde están las series que Trakt dice que se siguen, con su última fecha.
  Future<List<SeriesAnchor>> traktSeries(
    DiscoveryScope scope,
    TraktKnowledge trakt,
  ) async {
    if (trakt.shows.isEmpty) return const [];
    final lastOf = <int, DateTime>{
      for (final e in trakt.shows.entries)
        e.key: e.value.values
            .map((v) => v.at)
            .reduce((a, b) => a.isAfter(b) ? a : b),
    };
    final out = <SeriesAnchor>[];
    for (final ids in _chunks(lastOf.keys)) {
      for (final r in await _run(
        'SELECT playlist_id AS p, series_id AS s, tmdb_id AS t '
        'FROM series_streams WHERE tmdb_id IN (${_marks(ids.length)})',
        ids,
      )) {
        out.add(SeriesAnchor(r.read<String>('p'), r.read<String>('s'),
            lastOf[r.read<int>('t')]!));
      }
    }
    for (final e in trakt.links.entries) {
      if (!e.key.startsWith('s|')) continue;
      final at = lastOf[e.value.tmdb];
      if (at == null) continue;
      final cut = e.key.lastIndexOf('|');
      out.add(SeriesAnchor(
          e.key.substring(2, cut), e.key.substring(cut + 1), at));
    }
    return out..sort((a, b) => b.at.compareTo(a.at));
  }

  // ── Obras ─────────────────────────────────────────────────────────────────

  static const _xtreamColumns =
      'playlist_id AS p, series_id AS id, name, clean_title AS title, '
      'sort_name AS sort, release_year AS year, quality_tag AS q, lang_tag AS l, '
      'cover, backdrop_path AS back, category_id AS cat, tmdb_id AS tmdb, '
      'added_at AS upd';
  static const _m3uColumns =
      'playlist_id AS p, series_id AS id, name, clean_title AS title, '
      'sort_name AS sort, release_year AS year, quality_tag AS q, lang_tag AS l, '
      'cover, NULL AS back, category_id AS cat, NULL AS tmdb, NULL AS upd';

  SeriesVersion? _version(
    QueryRow r,
    DiscoveryScope scope,
    TraktKnowledge trakt, {
    bool hidden = false,
  }) {
    final pid = r.read<String>('p');
    final playlist = scope.playlist(pid);
    final cat = r.readNullable<String>('cat');
    if (playlist == null || !hidden && !scope.shows(pid, cat, series: true)) {
      return null;
    }
    final id = r.read<String>('id');
    final name = r.read<String>('name');
    var sort = r.readNullable<String>('sort');
    var title = _text(r.readNullable<String>('title'));
    var year = r.readNullable<int>('year');
    if (sort == null) {
      // Fila anterior al esquema 19, aún sin rellenar.
      final k = deriveKeys(CatalogRaw(name: name));
      (sort, title, year) = (k.sortName, k.title, k.year);
    }
    return SeriesVersion(
      playlist: playlist,
      id: id,
      name: name,
      title: title ?? name,
      sortName: sort,
      year: year,
      quality: _text(r.readNullable<String>('q')),
      lang: _text(r.readNullable<String>('l')),
      cover: _text(r.readNullable<String>('cover')),
      backdrop: _firstImage(r.readNullable<String>('back')),
      categoryId: cat,
      tmdb: _tmdbOf(scope, trakt,
          pid: pid, id: id, own: r.readNullable<int>('tmdb'), series: true),
      updatedAt: r.readNullable<int>('upd'),
    );
  }

  /// La columna guarda una lista en JSON; algunos paneles, una sola dirección.
  static String? _firstImage(String? raw) {
    final s = _text(raw)?.trim();
    if (s == null) return null;
    if (!s.startsWith('[')) return s.startsWith('http') ? s : null;
    try {
      final v = jsonDecode(s);
      final first = v is List ? v.whereType<String>().firstOrNull : null;
      return _text(first);
    } catch (_) {
      return null;
    }
  }

  static int? _tmdbOf(
    DiscoveryScope scope,
    TraktKnowledge trakt, {
    required String pid,
    required String id,
    required int? own,
    required bool series,
  }) {
    // Lo que el usuario corrigió manda sobre el proveedor.
    final fixed = scope.matches['$pid|${series ? 'tv' : 'movie'}|$id'];
    if (fixed != null) return fixed > 0 ? fixed : null;
    final o = own != null && own > 0 ? own : null;
    final link =
        trakt.links[traktLinkKey(isShow: series, playlistId: pid, id: id)];
    return link != null && (!link.auto || o == null) ? link.tmdb : o;
  }

  Future<List<SeriesVersion>> _versionsWhere(
    DiscoveryScope scope,
    TraktKnowledge trakt,
    String where,
    List<Object> args, {
    required bool m3u,
    bool hidden = false,
  }) async =>
      [
        for (final r in await _run(
          'SELECT ${m3u ? _m3uColumns : _xtreamColumns} '
          'FROM ${m3u ? 'm3u_series' : 'series_streams'} WHERE $where',
          args,
        ))
          if (_version(r, scope, trakt, hidden: hidden)
              case final SeriesVersion v)
            v,
      ];

  /// Las obras de [anchors], en su orden, con todas sus copias visibles. Una
  /// obra que ya salió por otra copia no se repite: [claimed] recuerda las copias
  /// ya usadas entre llamadas sucesivas (paginación).
  Future<List<SeriesWork>> works(
    List<SeriesAnchor> anchors,
    DiscoveryScope scope,
    TraktKnowledge trakt, {
    required Set<String> claimed,
  }) async {
    final pending = [for (final a in anchors) if (!claimed.contains(a.key)) a];
    if (pending.isEmpty) return const [];

    // 1. La copia de la que se parte, aunque esté en una categoría oculta: se
    // descarta al final si no hay otra visible.
    final own = <String, SeriesVersion>{};
    final byPlaylist = <String, Set<String>>{};
    for (final a in pending) {
      (byPlaylist[a.playlistId] ??= {}).add(a.seriesId);
    }
    for (final e in byPlaylist.entries) {
      final p = scope.playlist(e.key);
      if (p == null) continue;
      for (final ids in _chunks(e.value)) {
        for (final v in await _versionsWhere(
          scope,
          trakt,
          'playlist_id = ? AND series_id IN (${_marks(ids.length)})',
          [e.key, ...ids],
          m3u: p.type == PlaylistType.m3u,
          hidden: true,
        )) {
          own[v.key] = v;
        }
      }
    }

    // 2. Las demás copias: mismo título de orden (índice) o mismo id de TMDb.
    final others = <String, SeriesVersion>{};
    final names = {
      for (final v in own.values) if (v.sortName.isNotEmpty) v.sortName,
    };
    final tmdbs = {for (final v in own.values) if (v.tmdb != null) v.tmdb!};
    for (final m3u in const [false, true]) {
      final pids = [
        for (final p in scope.playlists)
          if ((p.type == PlaylistType.m3u) == m3u) p.id,
      ];
      if (pids.isEmpty) continue;
      for (final n in _chunks(names)) {
        for (final v in await _versionsWhere(
          scope,
          trakt,
          'playlist_id IN (${_marks(pids.length)}) '
          'AND sort_name IN (${_marks(n.length)})',
          [...pids, ...n],
          m3u: m3u,
          hidden: true,
        )) {
          others[v.key] = v;
        }
      }
      if (m3u) continue;
      for (final t in _chunks(tmdbs)) {
        for (final v in await _versionsWhere(
          scope,
          trakt,
          'tmdb_id IN (${_marks(t.length)})',
          t,
          m3u: false,
          hidden: true,
        )) {
          others[v.key] = v;
        }
      }
    }

    // 3. Se agrupan por obra, en el orden de llegada.
    final groups = <List<SeriesVersion>>[];
    for (final a in pending) {
      final v = own[a.key];
      if (v == null || claimed.contains(a.key)) continue;
      final group = [
        v,
        for (final o in _copiesOf(v, others.values))
          if (!claimed.contains(o.key)) o,
      ];
      claimed.addAll(group.map((g) => g.key));
      groups.add(group);
    }
    if (groups.isEmpty) return const [];

    // 4. Episodios e historial, por bloques.
    final all = [for (final g in groups) ...g];
    final episodes = await episodesOf(all);
    final unnumbered = <String, DateTime>{};
    final history = await _historyOf(all, episodes, unnumbered);

    final out = <SeriesWork>[];
    for (final g in groups) {
      final visible = [
        for (final v in g)
          if (scope.shows(v.playlist.id, v.categoryId, series: true)) v,
      ];
      if (visible.isEmpty) continue;
      final states = <EpisodeKey, EpisodeEvidence>{};
      void add(EpisodeKey k, EpisodeEvidence e) {
        final old = states[k];
        states[k] = old == null ? e : EpisodeEvidence.merge(old, e);
      }

      for (final v in g) {
        for (final (k, e)
            in history[v.key] ?? const <(EpisodeKey, EpisodeEvidence)>[]) {
          add(k, e);
        }
      }
      for (final t in {for (final v in g) if (v.tmdb != null) v.tmdb!}) {
        trakt.shows[t]?.forEach(add);
      }
      // Tras la copia de partida, la lista activa y luego las demás.
      final rank = {
        for (final (i, p) in scope.playlists.indexed) p.id: i,
      };
      final rest = [for (final v in visible) if (v.key != g.first.key) v]
        ..sort((a, b) =>
            rank[a.playlist.id]!.compareTo(rank[b.playlist.id]!));
      final ordered = [
        if (visible.contains(g.first)) g.first,
        ...rest,
      ];
      out.add(SeriesWork(
        versions: ordered,
        episodes: {
          for (final v in ordered)
            if (episodes[v.key] case final List<SourceEpisode> l) v.key: l,
        },
        states: states,
        unnumberedAt: [for (final v in g) if (unnumbered[v.key] case final DateTime at) at]
            .fold<DateTime?>(
                null, (a, b) => a == null || b.isAfter(a) ? b : a),
      ));
    }
    return out;
  }

  /// Las otras copias de la misma obra. Si a [v] le falta el año y hay dos series
  /// distintas con ese título, no se sabe cuál es: no se junta con ninguna.
  static List<SeriesVersion> _copiesOf(
    SeriesVersion v,
    Iterable<SeriesVersion> candidates,
  ) {
    final same = [
      for (final o in candidates) if (o.key != v.key && o.sameWork(v)) o,
    ];
    if (v.tmdb != null) return same;
    final ids = {for (final o in same) if (o.tmdb != null) o.tmdb};
    final years = [for (final o in same) if (o.year != null) o.year!]..sort();
    final remakes = v.year == null &&
        years.isNotEmpty &&
        years.last - years.first > 1;
    if (ids.length <= 1 && !remakes) return same;
    return [
      for (final o in same) if (o.tmdb == null && o.year == v.year) o,
    ];
  }

  /// Los episodios guardados de cada copia, en orden de visionado (los
  /// especiales, al final).
  Future<Map<String, List<SourceEpisode>>> episodesOf(
    Iterable<SeriesVersion> versions,
  ) async {
    final out = <String, List<SourceEpisode>>{};
    final byPlaylist = <String, Map<String, SeriesVersion>>{};
    for (final v in versions) {
      (byPlaylist[v.playlist.id] ??= {})[v.id] = v;
    }
    for (final p in byPlaylist.entries) {
      final m3u = p.value.values.first.isM3u;
      for (final ids in _chunks(p.value.keys)) {
        final marks = _marks(ids.length);
        final rows = await _run(
          m3u
              // El historial de M3U se guarda por id de fila, y solo existe lo
              // que siga en la lista.
              ? 'SELECT e.series_id AS s, i.id AS id, e.season_number AS sn, '
                  'e.episode_number AS en, e.name AS t, e.cover AS img, '
                  'NULL AS secs, NULL AS added FROM m3u_episodes e '
                  'JOIN m3u_items i ON i.playlist_id = e.playlist_id '
                  'AND i.url = e.url '
                  'WHERE e.playlist_id = ? AND e.series_id IN ($marks)'
              : 'SELECT series_id AS s, episode_id AS id, season AS sn, '
                  'episode_num AS en, title AS t, movie_image AS img, '
                  'duration_secs AS secs, added FROM episodes '
                  'WHERE playlist_id = ? AND series_id IN ($marks) ORDER BY id',
          [p.key, ...ids],
        );
        for (final r in rows) {
          final v = p.value[r.read<String>('s')]!;
          final list = out[v.key] ??= [];
          final secs = r.readNullable<int>('secs') ?? 0;
          list.add(SourceEpisode(
            version: v,
            streamId: r.read<String>('id'),
            season: r.read<int>('sn'),
            number: r.read<int>('en'),
            title: r.read<String>('t').trim(),
            image: _text(r.readNullable<String>('img')),
            duration: secs > 0 ? Duration(seconds: secs) : null,
            addedAt: parseEpochSeconds(r.readNullable<String>('added')),
          ));
        }
      }
    }
    return {for (final e in out.entries) e.key: _tidy(e.value)};
  }

  /// Ordena y quita repetidos. Un panel que no numera los episodios los manda
  /// todos con el 0: se numeran por orden de llegada, que es el suyo.
  static List<SourceEpisode> _tidy(List<SourceEpisode> raw) {
    final zeros = <int, int>{};
    for (final e in raw) {
      if (e.number <= 0) zeros[e.season] = (zeros[e.season] ?? 0) + 1;
    }
    final count = <int, int>{};
    final seen = <EpisodeKey>{};
    final list = <SourceEpisode>[];
    for (var e in raw) {
      // Un solo «episodio 0» es un prólogo de verdad.
      if ((zeros[e.season] ?? 0) > 1) {
        final n = count[e.season] = (count[e.season] ?? 0) + 1;
        e = SourceEpisode(
          version: e.version,
          streamId: e.streamId,
          season: e.season,
          number: n,
          title: e.title,
          image: e.image,
          duration: e.duration,
          addedAt: e.addedAt,
        );
      }
      if (seen.add(e.key)) list.add(e);
    }
    int season(SourceEpisode e) => e.season == 0 ? 1 << 30 : e.season;
    return list
      ..sort((a, b) => season(a) != season(b)
          ? season(a).compareTo(season(b))
          : a.number.compareTo(b.number));
  }

  static final _fromTitle = RegExp(
    r'(?:\b[ST](\d{1,2})\s*[·\-.x]?\s*E(?:P)?\s*(\d{1,4})\b)|'
    r'(?:\b(\d{1,2})x(\d{1,3})\b)|'
    r'(?:\bSeason\s+(\d{1,2})\s+Episode\s+(\d{1,4})\b)',
    caseSensitive: false,
  );

  /// Temporada y episodio escritos en el título del historial. Única pista
  /// cuando la serie se restauró de una copia y nunca se abrió aquí.
  static EpisodeKey? keyFromTitle(String title) {
    final m = _fromTitle.firstMatch(title);
    if (m == null) return null;
    for (var i = 1; i < 6; i += 2) {
      if (m[i] != null) return (int.parse(m[i]!), int.parse(m[i + 1]!));
    }
    return null;
  }

  Future<Map<String, List<(EpisodeKey, EpisodeEvidence)>>> _historyOf(
    List<SeriesVersion> versions,
    Map<String, List<SourceEpisode>> episodes,
    Map<String, DateTime> unnumbered,
  ) async {
    final keyOf = <String, EpisodeKey>{
      for (final l in episodes.values)
        for (final e in l) '${e.version.playlist.id}|${e.streamId}': e.key,
    };
    final out = <String, List<(EpisodeKey, EpisodeEvidence)>>{};
    void add(QueryRow r, SeriesVersion v) {
      final k = keyOf['${v.playlist.id}|${r.read<String>('id')}'] ??
          keyFromTitle(r.read<String>('t'));
      if (k == null) {
        final at = _date(r.read<int>('at'));
        final old = unnumbered[v.key];
        if (old == null || at.isAfter(old)) unnumbered[v.key] = at;
        return;
      }
      (out[v.key] ??= []).add((
        k,
        EpisodeEvidence.local(
          position: Duration(milliseconds: r.readNullable<int>('w') ?? 0),
          total: Duration(milliseconds: r.readNullable<int>('d') ?? 0),
          at: _date(r.read<int>('at')),
          versionKey: v.key,
        ),
      ));
    }

    const columns = 'series_id AS s, stream_id AS id, title AS t, '
        'watch_duration AS w, total_duration AS d, last_watched AS at';
    final byPlaylist = <String, Map<String, SeriesVersion>>{};
    for (final v in versions) {
      (byPlaylist[v.playlist.id] ??= {})[v.id] = v;
    }
    for (final p in byPlaylist.entries) {
      for (final ids in _chunks(p.value.keys)) {
        for (final r in await _run(
          'SELECT $columns FROM watch_histories '
          'WHERE playlist_id = ? AND series_id IN (${_marks(ids.length)})',
          [p.key, ...ids],
        )) {
          add(r, p.value[r.read<String>('s')]!);
        }
      }
    }
    // Lo recibido por casting (pocas filas) y lo antiguo sin enlace a su serie.
    for (final r in await _run(
      'SELECT $columns, playlist_id AS p, provider_id AS o '
      'FROM watch_histories WHERE content_type = ? AND (series_id IS NULL '
      "OR playlist_id LIKE '\\_\\_cast\\_\\_%' ESCAPE '\\') "
      'ORDER BY last_watched DESC LIMIT 600',
      [ContentType.series.index],
    )) {
      final raw = r.read<String>('p');
      final pid = raw.startsWith('__cast__') ? r.readNullable<String>('o') : raw;
      final mine = byPlaylist[pid];
      if (mine == null) continue;
      final sid = r.readNullable<String>('s');
      var v = sid == null ? null : mine[sid];
      if (sid == null) {
        final id = r.read<String>('id');
        v = mine.values
            .where((v) => episodes[v.key]?.any((e) => e.streamId == id) ?? false)
            .firstOrNull;
      }
      if (v != null) add(r, v);
    }
    return out;
  }

  // ── Huella de episodios, para saber si ha llegado algo ────────────────────

  /// Copia → huella barata de sus episodios guardados. Si no cambia, no hace
  /// falta leerlos.
  Future<Map<String, String>> episodeMarks(
      Iterable<SeriesVersion> versions) async {
    final out = <String, String>{};
    final byPlaylist = <String, Map<String, SeriesVersion>>{};
    for (final v in versions) {
      (byPlaylist[v.playlist.id] ??= {})[v.id] = v;
    }
    for (final p in byPlaylist.entries) {
      final m3u = p.value.values.first.isM3u;
      // De M3U solo cuenta lo que sigue en la lista, como en [episodesOf].
      final (table, s, e) = m3u
          ? (
              'm3u_episodes e JOIN m3u_items i '
                  'ON i.playlist_id = e.playlist_id AND i.url = e.url',
              'e.season_number',
              'e.episode_number'
            )
          : ('episodes e', 'e.season', 'e.episode_num');
      for (final ids in _chunks(p.value.keys)) {
        for (final r in await _run(
          'SELECT e.series_id AS id, COUNT(*) AS n, SUM($s * 1000 + $e) AS t, '
          'MAX($s * 10000 + $e) AS m FROM $table '
          'WHERE e.playlist_id = ? AND e.series_id IN (${_marks(ids.length)}) '
          'GROUP BY e.series_id',
          [p.key, ...ids],
        )) {
          out[p.value[r.read<String>('id')]!.key] =
              '${r.read<int>('n')}:${r.read<int>('t')}:${r.read<int>('m')}';
        }
      }
    }
    return out;
  }

  /// Copias (de Xtream) de [anchors] y sus hermanas, sin episodios ni historial.
  Future<List<List<SeriesVersion>>> followed(
    List<SeriesAnchor> anchors,
    DiscoveryScope scope,
    TraktKnowledge trakt,
  ) async {
    final own = <String, SeriesVersion>{};
    final byPlaylist = <String, Set<String>>{};
    for (final a in anchors) {
      (byPlaylist[a.playlistId] ??= {}).add(a.seriesId);
    }
    for (final e in byPlaylist.entries) {
      final p = scope.playlist(e.key);
      if (p == null) continue;
      for (final ids in _chunks(e.value)) {
        for (final v in await _versionsWhere(
          scope,
          trakt,
          'playlist_id = ? AND series_id IN (${_marks(ids.length)})',
          [e.key, ...ids],
          m3u: p.type == PlaylistType.m3u,
        )) {
          own[v.key] = v;
        }
      }
    }
    final names = {
      for (final v in own.values) if (v.sortName.isNotEmpty) v.sortName,
    };
    final byName = <String, List<SeriesVersion>>{};
    for (final m3u in const [false, true]) {
      final pids = [
        for (final p in scope.playlists)
          if ((p.type == PlaylistType.m3u) == m3u) p.id,
      ];
      if (pids.isEmpty) continue;
      for (final n in _chunks(names)) {
        for (final v in await _versionsWhere(
          scope,
          trakt,
          'playlist_id IN (${_marks(pids.length)}) '
          'AND sort_name IN (${_marks(n.length)})',
          [...pids, ...n],
          m3u: m3u,
        )) {
          (byName[v.sortName] ??= []).add(v);
        }
      }
    }
    final claimed = <String>{};
    final out = <List<SeriesVersion>>[];
    for (final a in anchors) {
      final v = own[a.key];
      if (v == null || !claimed.add(a.key)) continue;
      final group = [
        v,
        for (final o in _copiesOf(v, byName[v.sortName] ?? const []))
          if (claimed.add(o.key)) o,
      ];
      out.add(group);
    }
    return out;
  }

  /// `last_modified` con el que se guardó la ficha de cada serie, en segundos.
  Future<Map<String, int>> detailDates(Iterable<SeriesVersion> versions) async {
    final out = <String, int>{};
    final byPlaylist = <String, Set<String>>{};
    for (final v in versions) {
      if (!v.isM3u) (byPlaylist[v.playlist.id] ??= {}).add(v.id);
    }
    for (final p in byPlaylist.entries) {
      for (final ids in _chunks(p.value)) {
        for (final r in await _run(
          'SELECT series_id AS s, last_modified AS m FROM series_infos '
          'WHERE playlist_id = ? AND series_id IN (${_marks(ids.length)})',
          [p.key, ...ids],
        )) {
          final at = parseEpochSeconds(r.readNullable<String>('m'));
          if (at != null) out['${p.key}|${r.read<String>('s')}'] = at;
        }
      }
    }
    return out;
  }

  // ── Existencia: de TMDb a la biblioteca ───────────────────────────────────

  /// Cuáles de [wanted] tiene el usuario, en el mismo orden y una vez cada uno.
  /// Entre varias copias gana la de la lista activa.
  Future<Map<int, CatalogEntry>> find(
    List<WantedTitle> wanted,
    DiscoveryScope scope,
    TraktKnowledge trakt, {
    required bool series,
  }) async {
    if (wanted.isEmpty) return const {};
    final rank = {for (final (i, p) in scope.playlists.indexed) p.id: i};
    // (rango de lista, id de fila de la lista, id de TMDb casado por id)
    final hits = <int, (int, String, String, bool)>{};
    final byName = <String, List<WantedTitle>>{};
    final byId = {for (final w in wanted) w.tmdb: w};
    for (final w in wanted) {
      for (final t in {w.title, w.original ?? ''}) {
        final k = sortNameOf(t);
        if (k.isNotEmpty) (byName[k] ??= []).add(w);
      }
    }

    void offer(int tmdb, String pid, String id, {required bool exact}) {
      final r = rank[pid]!;
      final old = hits[tmdb];
      if (old == null || (exact && !old.$4) || (exact == old.$4 && r < old.$1)) {
        hits[tmdb] = (r, pid, id, exact);
      }
    }

    void row(QueryRow r) {
      final pid = r.read<String>('p');
      if (!rank.containsKey(pid) ||
          !scope.shows(pid, r.readNullable<String>('cat'), series: series)) {
        return;
      }
      final id = r.read<String>('id');
      final tmdb = _tmdbOf(scope, trakt,
          pid: pid, id: id, own: r.readNullable<int>('tmdb'), series: series);
      if (tmdb != null) {
        // Con id no hay nada que adivinar: o es ese título o es otro.
        if (byId.containsKey(tmdb)) offer(tmdb, pid, id, exact: true);
        return;
      }
      final year = r.readNullable<int>('year');
      final sort = r.readNullable<String>('sort') ?? '';
      for (final w in byName[sort] ?? const <WantedTitle>[]) {
        final ok = year != null && w.year != null
            ? (year - w.year!).abs() <= 1
            // Sin año, un título corto («It», «Up») podría ser cualquiera.
            : sort.length >= 8;
        if (ok) offer(w.tmdb, pid, id, exact: false);
      }
    }

    for (final m3u in const [false, true]) {
      final pids = [
        for (final p in scope.playlists)
          if ((p.type == PlaylistType.m3u) == m3u) p.id,
      ];
      if (pids.isEmpty) continue;
      final (table, id, tmdb, extra) = switch ((m3u, series)) {
        (false, false) => ('vod_streams', 'stream_id', 'tmdb_id', ''),
        (false, true) => ('series_streams', 'series_id', 'tmdb_id', ''),
        (true, false) => (
            'm3u_items',
            'url',
            'NULL',
            ' AND content_type = ${ContentType.vod.index}'
          ),
        (true, true) => ('m3u_series', 'series_id', 'NULL', ''),
      };
      final columns = 'playlist_id AS p, $id AS id, sort_name AS sort, '
          'release_year AS year, category_id AS cat, $tmdb AS tmdb';
      for (final n in _chunks(byName.keys)) {
        (await _run(
          'SELECT $columns FROM $table WHERE playlist_id IN '
          '(${_marks(pids.length)})$extra AND sort_name IN (${_marks(n.length)})',
          [...pids, ...n],
        ))
            .forEach(row);
      }
      if (m3u) continue;
      // Títulos traducidos por el proveedor: solo los casa el id. La columna no
      // tiene índice, así que es una pasada por la tabla y se hace UNA vez.
      for (final t in _chunks(byId.keys)) {
        (await _run(
          'SELECT $columns FROM $table WHERE tmdb_id IN (${_marks(t.length)})',
          t,
        ))
            .forEach(row);
      }
    }

    // Lo justo para pintar cada tarjeta, con sus marcas de visto y Mi lista.
    final ids = <String, List<String>>{};
    for (final h in hits.values) {
      (ids[h.$2] ??= []).add(h.$3);
    }
    final entries = <String, CatalogEntry>{};
    for (final e in ids.entries) {
      final repo = repository(scope.playlist(e.key)!, series: series);
      for (final part in _chunks(e.value)) {
        (await repo.entriesById(part)).forEach((id, entry) {
          entries['${e.key}|$id'] = entry;
        });
      }
    }
    return {
      for (final w in wanted)
        if (hits[w.tmdb] case final h?)
          if (entries['${h.$2}|${h.$3}'] case final CatalogEntry e) w.tmdb: e,
    };
  }

  CatalogRepository repository(Playlist p, {required bool series}) =>
      CatalogRepository(playlist: p, series: series, database: _db);

  /// Cuántas series tiene cada lista y cuántas cambió el proveedor desde
  /// [since] (segundos).
  Future<Map<String, PanelChanges>> panelChanges(
      DiscoveryScope scope, Map<String, int> since) async {
    final out = <String, PanelChanges>{};
    for (final p in scope.playlists) {
      if (p.type == PlaylistType.m3u) continue;
      final r = (await _run(
        'SELECT COUNT(*) AS n, COALESCE(SUM(added_at > ?), 0) AS c, '
        'COALESCE(MAX(added_at), 0) AS m '
        'FROM series_streams WHERE playlist_id = ?',
        [since[p.id] ?? 0, p.id],
      ))
          .first;
      out[p.id] = PanelChanges(
          total: r.read<int>('n'),
          changed: r.read<int>('c'),
          newest: r.read<int>('m'));
    }
    return out;
  }

  // ── Semillas de «Porque viste…» ───────────────────────────────────────────

  /// Películas vistas (al menos la mitad), la más reciente primero.
  Future<List<WatchedMovie>> watchedMovies(
    DiscoveryScope scope,
    TraktKnowledge trakt, {
    int limit = 12,
  }) async {
    final rows = await _run(
      'SELECT playlist_id AS p, stream_id AS id, last_watched AS at '
      'FROM watch_histories WHERE content_type = ? AND total_duration > 0 '
      'AND watch_duration * 2 >= total_duration '
      'ORDER BY last_watched DESC LIMIT ?',
      [ContentType.vod.index, limit * 2],
    );
    final out = <WatchedMovie>[];
    for (final r in rows) {
      if (out.length >= limit) break;
      final pid = r.read<String>('p'), id = r.read<String>('id');
      final p = scope.playlist(pid);
      if (p == null) continue;
      final m3u = p.type == PlaylistType.m3u;
      final found = await _run(
        'SELECT name, clean_title AS t, release_year AS y, category_id AS c, '
        '${m3u ? 'NULL' : 'tmdb_id'} AS tmdb '
        'FROM ${m3u ? 'm3u_items' : 'vod_streams'} '
        'WHERE playlist_id = ? AND ${m3u ? 'id' : 'stream_id'} = ? LIMIT 1',
        [pid, id],
      );
      final m = found.firstOrNull;
      if (m == null ||
          !scope.isPublic(pid, m.readNullable<String>('c'), series: false)) {
        continue;
      }
      out.add(WatchedMovie(
        title: _cleanTitle(m),
        year: m.readNullable<int>('y'),
        tmdb: _tmdbOf(scope, trakt,
            pid: pid, id: id, own: m.readNullable<int>('tmdb'), series: false),
        at: _date(r.read<int>('at')),
        key: '$pid|$id',
        category: m.readNullable<String>('c'),
      ));
    }
    return out;
  }

  /// El título limpio del catálogo; nunca el nombre del proveedor en bruto.
  static String _cleanTitle(QueryRow r) =>
      _text(r.readNullable<String>('t')) ??
      deriveKeys(CatalogRaw(name: r.readNullable<String>('name') ?? '')).title;

  /// Título, año e id de una entrada del catálogo ([id] es el de su ficha). Null
  /// si no debe salir de aquí ([DiscoveryScope.isPublic]).
  Future<WatchedMovie?> titleOf(
    DiscoveryScope scope,
    TraktKnowledge trakt, {
    required String playlistId,
    required String id,
    required bool series,
  }) async {
    final p = scope.playlist(playlistId);
    if (p == null) return null;
    final (table, column, tmdb) = switch ((p.type == PlaylistType.m3u, series)) {
      (false, false) => ('vod_streams', 'stream_id', 'tmdb_id'),
      (false, true) => ('series_streams', 'series_id', 'tmdb_id'),
      (true, false) => ('m3u_items', 'url', 'NULL'),
      (true, true) => ('m3u_series', 'series_id', 'NULL'),
    };
    final r = (await _run(
      'SELECT name, clean_title AS t, release_year AS y, category_id AS c, '
      '$tmdb AS tmdb FROM $table WHERE playlist_id = ? AND $column = ? LIMIT 1',
      [playlistId, id],
    ))
        .firstOrNull;
    if (r == null ||
        !scope.isPublic(playlistId, r.readNullable<String>('c'),
            series: series)) {
      return null;
    }
    return WatchedMovie(
      title: _cleanTitle(r),
      year: r.readNullable<int>('y'),
      tmdb: _tmdbOf(scope, trakt,
          pid: playlistId,
          id: id,
          own: r.readNullable<int>('tmdb'),
          series: series),
      at: DateTime.fromMillisecondsSinceEpoch(0),
      key: '$playlistId|$id',
    );
  }
}

/// Lo que el proveedor ha tocado de su catálogo de series.
class PanelChanges {
  const PanelChanges(
      {required this.total, required this.changed, required this.newest});
  final int total, changed, newest;
}

/// Un título del que partir para recomendar otros.
class WatchedMovie {
  const WatchedMovie({
    required this.title,
    required this.at,
    required this.key,
    this.year,
    this.tmdb,
    this.category,
  });
  final String title, key;
  final String? category;
  final int? year, tmdb;
  final DateTime at;
}
