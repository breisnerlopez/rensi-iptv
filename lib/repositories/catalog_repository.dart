import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:rensi_iptv/utils/provider_title.dart';
import 'package:rensi_iptv/database/title_cleaner.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/sync/sync_journal.dart';
import 'package:rensi_iptv/utils/resume_position.dart';
import 'package:rensi_iptv/services/trakt/watched_mark.dart';

/// Qué parte del catálogo se está viendo: las entradas fijas del panel o una
/// categoría del proveedor.
enum CatalogScopeType { recent, all, myList, continueWatching, history, category }

class CatalogScope {
  const CatalogScope(this.type, [this.categoryId]);
  const CatalogScope.category(String id) : this(CatalogScopeType.category, id);

  final CatalogScopeType type;
  final String? categoryId;

  /// Colecciones del usuario: tienen su propio orden (el suyo, o por fecha) y
  /// caben en memoria.
  bool get isPersonal =>
      type == CatalogScopeType.myList ||
      type == CatalogScopeType.continueWatching ||
      type == CatalogScopeType.history;

  /// Solo aquí mandan el orden elegido y el salto por letra.
  bool get isSortable =>
      type == CatalogScopeType.all || type == CatalogScopeType.category;

  String get key =>
      type == CatalogScopeType.category ? 'c:$categoryId' : type.name;

  static CatalogScope? parse(String? key) {
    if (key == null) return null;
    if (key.startsWith('c:')) return CatalogScope.category(key.substring(2));
    for (final t in CatalogScopeType.values) {
      if (t.name == key && t != CatalogScopeType.category) return CatalogScope(t);
    }
    return null;
  }

  @override
  bool operator ==(Object other) => other is CatalogScope && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

enum CatalogSort { name, added, year, rating, provider }

enum CatalogWatchState { any, unwatched, started, watched }

class CatalogFilter {
  const CatalogFilter({
    this.genre,
    this.decade,
    this.minRating,
    this.state = CatalogWatchState.any,
  });

  /// Clave plegada ([foldGenre]), no la etiqueta.
  final String? genre;

  /// 1990 = 1990–1999.
  final int? decade;
  final int? minRating;
  final CatalogWatchState state;

  static const none = CatalogFilter();

  int get activeCount =>
      (genre != null ? 1 : 0) +
      (decade != null ? 1 : 0) +
      (minRating != null ? 1 : 0) +
      (state != CatalogWatchState.any ? 1 : 0);

  bool get isActive => activeCount > 0;

  CatalogFilter copyWith({
    String? Function()? genre,
    int? Function()? decade,
    int? Function()? minRating,
    CatalogWatchState? state,
  }) =>
      CatalogFilter(
        genre: genre != null ? genre() : this.genre,
        decade: decade != null ? decade() : this.decade,
        minRating: minRating != null ? minRating() : this.minRating,
        state: state ?? this.state,
      );

  Map<String, Object?> toJson() => {
        if (genre != null) 'genre': genre,
        if (decade != null) 'decade': decade,
        if (minRating != null) 'minRating': minRating,
        if (state != CatalogWatchState.any) 'state': state.name,
      };

  factory CatalogFilter.fromJson(Object? json) {
    if (json is! Map) return none;
    final genre = json['genre'], decade = json['decade'];
    final rating = json['minRating'], state = json['state'];
    return CatalogFilter(
      genre: genre is String ? genre : null,
      decade: decade is int ? decade : null,
      minRating: rating is int ? rating : null,
      state: CatalogWatchState.values.firstWhere((s) => s.name == state,
          orElse: () => CatalogWatchState.any),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CatalogFilter &&
      other.genre == genre &&
      other.decade == decade &&
      other.minRating == minRating &&
      other.state == state;

  @override
  int get hashCode => Object.hash(genre, decade, minRating, state);
}

/// Lo que se le pide a la base: ámbito + orden + filtros + exclusiones.
class CatalogQuery {
  const CatalogQuery({
    required this.scope,
    this.sort = CatalogSort.name,
    this.filter = CatalogFilter.none,
    this.excludedCategoryIds = const {},
    this.provisional = false,
  });

  /// Hay filas antiguas sin claves: se ordena por lo que sí está completo (la
  /// lista del proveedor) y no se filtra. Con el orden por nombre, cada lote
  /// relleno cambiaría de sitio lo que se está viendo.
  final bool provisional;

  final CatalogScope scope;
  final CatalogSort sort;
  final CatalogFilter filter;

  /// Categorías ocultas y, con el control parental cerrado, bloqueadas.
  final Set<String> excludedCategoryIds;

  CatalogQuery withCategory(String id) => CatalogQuery(
        scope: CatalogScope.category(id),
        sort: sort,
        filter: filter,
        excludedCategoryIds: excludedCategoryIds,
        provisional: provisional,
      );

  CatalogSort get effectiveSort =>
      scope.type == CatalogScopeType.recent ? CatalogSort.added : sort;

  bool get isAlphabetical =>
      !provisional && scope.isSortable && effectiveSort == CatalogSort.name;

  /// Identidad de la consulta, para reutilizar un resultado ya preparado.
  String get key => jsonEncode([
        scope.key,
        effectiveSort.name,
        filter.toJson(),
        excludedCategoryIds.toList()..sort(),
        provisional,
      ]);
}

/// Lo justo para pintar un póster y su línea de datos. La fila completa
/// (sinopsis, reparto…) solo se lee al abrir la ficha.
class CatalogEntry {
  CatalogEntry({
    required this.playlist,
    required this.id,
    required this.rawName,
    required String title,
    required this.image,
    this.categoryId,
    this.year,
    this.rating,
    this.genre,
    this.quality,
    this.lang,
  }) : title = catalogTitle(rawName, title);

  final Playlist playlist;
  final String id;

  /// Único también al mezclar fuentes.
  String get key => '${playlist.id}|$id';
  final String rawName;

  /// Para mostrar: sin las marcas que a la columna limpia se le escapan.
  final String title;
  final String image;
  final String? categoryId;
  final int? year;
  final double? rating;
  final String? genre;
  final String? quality;
  final String? lang;

  static final RegExp _extras = RegExp(
      r'\b(?:(HDR)(?:10)?|(60FPS)|(3D)|(DUAL)|(LAT)(?:INO)?|(CAST)(?:ELLANO)?|'
      r'(SUB)(?:TITULAD[OA]|S)?|(VOS)E?)\b');
  static const _extraLabels = [
    'HDR', '60FPS', '3D', 'DUAL', 'LAT', 'ES', 'VOSE', 'VOSE', //
  ];

  /// «4K HDR LAT»: lo que distingue esta copia de otras de la misma obra.
  late final String? version = () {
    final marks = <String>{?qualityLabel(rawName, quality)};
    for (final m in _extras.allMatches(rawName)) {
      for (final (i, label) in _extraLabels.indexed) {
        if (m[i + 1] != null) marks.add(label);
      }
    }
    if (lang != null) marks.add(lang!);
    return marks.isEmpty ? null : marks.join(' ');
  }();

  bool favorite = false;
  bool watched = false;

  /// 0–1 cuando está empezada; null si no.
  double? progress;

  /// Episodios que faltan en una serie empezada; null si no se sabe.
  int? pending;
}

class CatalogCategory {
  const CatalogCategory(this.id, this.rawName, this.name, this.count);

  /// Todas las de una vista: el rótulo depende de las demás.
  static List<CatalogCategory> labelled(
      Iterable<(String id, String rawName, int? count)> all) {
    final names = groupLabels([for (final (_, raw, _) in all) raw]);
    return [
      for (final (i, (id, raw, count)) in all.indexed)
        CatalogCategory(id, raw, names[i], count),
    ];
  }

  final String id;

  /// Como lo escribe el proveedor: es lo que identifica a la categoría.
  final String rawName;

  /// Para mostrar.
  final String name;

  /// Null si no se sabe (la misma categoría en varias listas).
  final int? count;
}

/// Una inicial del catálogo: dónde empieza y cuántos títulos tiene.
class CatalogLetter {
  const CatalogLetter(this.label, this.offset, this.count);
  final String label;
  final int offset;
  final int count;
}

class CatalogFacets {
  const CatalogFacets({this.genres = const {}, this.decades = const []});

  /// Clave plegada → etiqueta tal como la escribe el proveedor.
  final Map<String, String> genres;
  final List<int> decades;
}

/// Las cuatro tablas de origen, vistas igual.
class _Source {
  const _Source({
    required this.table,
    required this.id,
    required this.image,
    this.added,
    this.rating,
    this.genre,
    this.contentType,
    required this.historyKey,
    this.favoriteKey = 'stream_id',
    this.favoriteId,
    this.historyId,
    this.episodes,
  });

  final String table;

  /// Columna que da el `ContentItem.id`.
  final String id;
  final String image;
  final String? added;
  final String? rating;
  final String? genre;
  final int? contentType;

  /// Columna de `watch_histories` que señala al título.
  final String historyKey;
  final String favoriteKey;

  /// Columna que casa con [favoriteKey] / [historyKey] si no es [id].
  final String? favoriteId;
  final String? historyId;
  final String? episodes;

  String get favId => favoriteId ?? id;
  String get histId => historyId ?? id;
}

const _xtreamMovies = _Source(
  table: 'vod_streams',
  id: 'stream_id',
  image: 'stream_icon',
  added: 'created_at',
  rating: 'rating_value',
  genre: 'genre',
  historyKey: 'stream_id',
);
const _xtreamSeries = _Source(
  table: 'series_streams',
  id: 'series_id',
  image: 'cover',
  added: 'added_at',
  rating: 'rating_value',
  genre: 'genre',
  historyKey: 'series_id',
  episodes: 'episodes',
);
// En M3U la ficha se abre por URL pero el historial se guarda por id de fila.
const _m3uMovies = _Source(
  table: 'm3u_items',
  id: 'url',
  image: 'tvg_logo',
  added: 'created_at',
  contentType: 1, // ContentType.vod
  historyKey: 'stream_id',
  historyId: 'id',
  favoriteKey: 'm3u_item_id',
  favoriteId: 'id',
);
const _m3uSeries = _Source(
  table: 'm3u_series',
  id: 'series_id',
  image: 'cover',
  historyKey: 'series_id',
  episodes: 'm3u_episodes',
);

/// Lo que la pantalla necesita de un catálogo, venga de una fuente
/// ([CatalogRepository]) o de todas (`UnifiedCatalog`).
abstract interface class CatalogReader {
  bool get canSortByAdded;
  bool get canSortByRating;

  Future<int> count(CatalogQuery q);

  /// Se va a recorrer [q]: el momento de preparar lo que haga falta.
  Future<void> prepare(CatalogQuery q);

  /// Lo preparado ya no vale (se sincronizó la lista, cambió el historial).
  void invalidate();
  Future<List<CatalogEntry>> page(CatalogQuery q,
      {required int offset, required int limit});
  Future<List<CatalogLetter>> letters(CatalogQuery q);

  /// Posición del título con esa [CatalogEntry.key], o null si ya no está.
  Future<int?> indexOf(CatalogQuery q, String key);
  Future<List<CatalogCategory>> categories(Set<String> excluded);
  Future<CatalogFacets> facets(Set<String> excluded);
  Future<void> dispose();
}

/// Consultas del catálogo de Películas y Series: paginadas, con recuentos y
/// salto por letra resueltos en SQL. Nunca devuelve más de una página de filas.
///
/// Paginación: `LIMIT/OFFSET` sobre un índice que cubre filtro y orden, y solo
/// después se leen las filas de la página. La rejilla necesita acceso aleatorio
/// (letra, posición recordada, tecla mantenida) y un cursor no lo da; recorrer
/// 40 000 entradas de índice cuesta milisegundos
/// (`test/repositories/catalog_repository_test.dart` lo mide).
class CatalogRepository implements CatalogReader {
  CatalogRepository({
    required this.playlist,
    required this.series,
    AppDatabase? database,
  })  : _db = database ?? getIt<AppDatabase>(),
        _src = playlist.type == PlaylistType.m3u
            ? (series ? _m3uSeries : _m3uMovies)
            : (series ? _xtreamSeries : _xtreamMovies);

  final Playlist playlist;
  final bool series;
  final AppDatabase _db;
  final _Source _src;

  String get _pid => playlist.id;
  ContentType get _type => series ? ContentType.series : ContentType.vod;

  @override
  bool get canSortByAdded => _src.added != null;
  @override
  bool get canSortByRating => _src.rating != null;

  @override
  Future<void> prepare(CatalogQuery q) async {}
  @override
  void invalidate() {}
  @override
  Future<void> dispose() async {}

  // Condiciones de historial; los umbrales son los de [resumableFrom].
  static const _finished = '(watch_duration * 100 >= total_duration * 95 '
      'OR (watch_duration * 2 >= total_duration '
      'AND total_duration - watch_duration < $kFinishedRemainingMs))';
  static const _seen = '(watched_at IS NOT NULL '
      'OR (total_duration > 0 AND $_finished))';
  static const _resumable = "TRIM(title) <> '' AND total_duration > 0 "
      'AND NOT $_finished '
      'AND CASE WHEN watched_at IS NULL '
      'THEN watch_duration >= 30000 OR watch_duration * 50 > total_duration '
      'ELSE watch_duration >= 60000 AND watch_duration * 50 > total_duration END';

  _Sql _from(CatalogQuery q) {
    final sql = _Sql();
    switch (q.scope.type) {
      case CatalogScopeType.recent:
      case CatalogScopeType.all:
      case CatalogScopeType.category:
        sql.add('${_src.table} t WHERE t.playlist_id = ?', [_pid]);
      case CatalogScopeType.myList:
        sql.add(
          '(SELECT ${_src.favoriteKey} AS k, MIN(sort_order) AS so, '
          'MAX(created_at) AS at FROM favorites '
          'WHERE playlist_id = ? AND content_type = ? AND episode_id IS NULL '
          'GROUP BY k) p '
          'JOIN ${_src.table} t ON t.playlist_id = ? AND t.${_src.favId} = p.k '
          'WHERE 1 = 1',
          [_pid, _type.index, _pid],
        );
      case CatalogScopeType.continueWatching:
      case CatalogScopeType.history:
        final only = q.scope.type == CatalogScopeType.continueWatching
            ? ' AND $_resumable'
            : '';
        sql.add(
          '(SELECT ${_src.historyKey} AS k, MAX(last_watched) AS at '
          'FROM watch_histories WHERE playlist_id = ? AND content_type = ? '
          'AND ${_src.historyKey} IS NOT NULL$only GROUP BY k) p '
          'JOIN ${_src.table} t ON t.playlist_id = ? AND t.${_src.histId} = p.k '
          'WHERE 1 = 1',
          [_pid, _type.index, _pid],
        );
    }
    if (_src.contentType != null) {
      sql.add(' AND t.content_type = ${_src.contentType}');
    }
    // Filas basura del proveedor sin nombre: solo se ven si uno entra adrede
    // en su categoría.
    if (q.scope.type == CatalogScopeType.category) {
      sql.add(' AND t.category_id = ?', [q.scope.categoryId!]);
    } else {
      sql.add(" AND (t.sort_name IS NULL OR t.sort_name <> '')");
      if (q.excludedCategoryIds.isNotEmpty) {
        sql.add(
          ' AND (t.category_id IS NULL OR t.category_id NOT IN '
          '(${_marks(q.excludedCategoryIds.length)}))',
          q.excludedCategoryIds.toList(),
        );
      }
    }
    if (!q.provisional) _addFilter(sql, q.filter);
    return sql;
  }

  void _addFilter(_Sql sql, CatalogFilter f) {
    if (f.genre != null && _src.genre != null) {
      sql.add(' AND instr(t.genre_key, ?) > 0', ['|${f.genre}|']);
    }
    if (f.decade != null) {
      sql.add(' AND t.release_year BETWEEN ? AND ?', [f.decade!, f.decade! + 9]);
    }
    if (f.minRating != null && _src.rating != null) {
      sql.add(' AND t.${_src.rating} >= ?', [f.minRating!]);
    }
    if (f.state == CatalogWatchState.any) return;

    final row = 'EXISTS (SELECT 1 FROM watch_histories h '
        'WHERE h.playlist_id = t.playlist_id '
        'AND h.${_src.historyKey} = t.${_src.histId}';
    final String watched;
    if (series) {
      // Vista = todos los episodios conocidos vistos.
      final total = '(SELECT COUNT(*) FROM ${_src.episodes} e '
          'WHERE e.playlist_id = t.playlist_id AND e.series_id = t.series_id)';
      final done = '(SELECT COUNT(*) FROM watch_histories h '
          'WHERE h.playlist_id = t.playlist_id AND h.series_id = t.series_id '
          'AND $_seen)';
      watched = '($row) AND $total > 0 AND $done >= $total)';
    } else {
      watched = '$row AND $_seen)';
    }
    switch (f.state) {
      case CatalogWatchState.any:
        break;
      case CatalogWatchState.unwatched:
        sql.add(' AND NOT $row)');
      case CatalogWatchState.started:
        sql.add(' AND $row) AND NOT $watched');
      case CatalogWatchState.watched:
        sql.add(' AND $watched');
    }
  }

  String _orderBy(CatalogQuery q) {
    switch (q.scope.type) {
      case CatalogScopeType.myList:
        // El orden manual primero; lo no ordenado, lo más nuevo delante.
        return 'p.so IS NULL, p.so, p.at DESC, t.rowid';
      case CatalogScopeType.continueWatching:
      case CatalogScopeType.history:
        return 'p.at DESC, t.rowid';
      case CatalogScopeType.recent:
      case CatalogScopeType.all:
      case CatalogScopeType.category:
        break;
    }
    if (q.provisional) {
      // La fecha de las películas ya venía; la de las series es una clave.
      return q.scope.type == CatalogScopeType.recent && !series && canSortByAdded
          ? 't.${_src.added} DESC, t.rowid'
          : 't.rowid';
    }
    const tail = 't.sort_name, t.category_id, t.rowid';
    return switch (q.effectiveSort) {
      CatalogSort.name => tail,
      CatalogSort.year => 't.release_year DESC, $tail',
      CatalogSort.added =>
        _src.added == null ? 't.rowid DESC' : 't.${_src.added} DESC, $tail',
      CatalogSort.rating =>
        _src.rating == null ? tail : 't.${_src.rating} DESC, $tail',
      CatalogSort.provider => 't.rowid',
    };
  }

  String get _columns => 't.${_src.id} AS id, t.name, t.clean_title, '
      't.${_src.image} AS image, t.category_id, t.release_year, '
      '${_src.rating == null ? 'NULL' : 't.${_src.rating}'} AS rating, '
      '${_src.genre == null ? 'NULL' : 't.${_src.genre}'} AS genre, '
      't.quality_tag, t.lang_tag, t.${_src.histId} AS hist, '
      't.${_src.favId} AS fav';

  Future<List<QueryRow>> _run(String sql, List<Object> args) =>
      _db.customSelect(sql, variables: [
        for (final a in args)
          a is int ? Variable.withInt(a) : Variable.withString(a as String),
      ]).get();

  /// Las filas de [q] con lo justo para mezclarlas con las de otras fuentes.
  /// `k` identifica una versión de una obra: título limpio, año, calidad, idioma
  /// y las marcas que el título limpio se come sin dejar etiqueta.
  (String, List<Object>) unifiedRows(CatalogQuery q, int source) {
    final from = _from(q);
    const extras = ['HDR', '60FPS', '3D', 'DUAL', 'LAT', 'CAST', 'SUB', 'VOS'];
    final key = [
      'COALESCE(t.sort_name, t.name)',
      "COALESCE(t.release_year, '')",
      "COALESCE(t.quality_tag, '')",
      "COALESCE(t.lang_tag, '')",
      for (final x in extras) "(instr(t.name, '$x') > 0)",
    ].join(" || ':' || ");
    final tmdb = playlist.type == PlaylistType.m3u
        ? 'NULL'
        : 'NULLIF(MAX(COALESCE(t.tmdb_id, 0), 0), 0)';
    final personal = q.scope.isPersonal;
    return (
      'SELECT $source AS src, t.${_src.id} AS id, t.rowid AS rid, '
          't.sort_name AS name, t.release_year AS year, '
          '${_src.added == null ? 'NULL' : 't.${_src.added}'} AS added, '
          '${_src.rating == null ? 'NULL' : 't.${_src.rating}'} AS rating, '
          '${q.scope.type == CatalogScopeType.myList ? 'p.so' : 'NULL'} AS so, '
          '${personal ? 'p.at' : 'NULL'} AS at, $tmdb AS tmdb, $key AS k '
          'FROM ${from.text}',
      from.args,
    );
  }

  @override
  Future<int> count(CatalogQuery q) async {
    final from = _from(q);
    final rows = await _run('SELECT COUNT(*) AS n FROM ${from.text}', from.args);
    return rows.first.read<int>('n');
  }

  /// Texto y argumentos de la consulta de una página; público para que el test
  /// pueda pasarle EXPLAIN QUERY PLAN.
  (String, List<Object>) pageSql(CatalogQuery q,
      {required int offset, required int limit}) {
    final from = _from(q);
    final order = _orderBy(q);
    if (q.scope.isPersonal) {
      return (
        'SELECT $_columns FROM ${from.text} ORDER BY $order LIMIT ? OFFSET ?',
        [...from.args, limit, offset],
      );
    }
    // Primero los rowid de la página (solo índice), luego sus filas.
    return (
      'SELECT $_columns FROM (SELECT t.rowid AS rid FROM ${from.text} '
          'ORDER BY $order LIMIT ? OFFSET ?) x '
          'CROSS JOIN ${_src.table} t ON t.rowid = x.rid ORDER BY $order',
      [...from.args, limit, offset],
    );
  }

  @override
  Future<List<CatalogEntry>> page(CatalogQuery q,
      {required int offset, required int limit}) async {
    final (sql, args) = pageSql(q, offset: offset, limit: limit);
    return _entries(await _run(sql, args));
  }

  /// Los títulos [ids], por id; los que ya no estén, faltan.
  Future<Map<String, CatalogEntry>> entriesById(List<String> ids) async {
    if (ids.isEmpty) return const {};
    final type =
        _src.contentType == null ? '' : 'AND t.content_type = ${_src.contentType} ';
    final rows = await _run(
      'SELECT $_columns FROM ${_src.table} t WHERE t.playlist_id = ? $type'
      'AND t.${_src.id} IN (${_marks(ids.length)})',
      [_pid, ...ids],
    );
    return {for (final e in await _entries(rows)) e.id: e};
  }

  Future<List<CatalogEntry>> _entries(List<QueryRow> rows) async {
    final entries = <CatalogEntry>[];
    final hist = <String, List<CatalogEntry>>{};
    final fav = <String, List<CatalogEntry>>{};
    for (final r in rows) {
      final name = r.readNullable<String>('name') ?? '';
      final e = CatalogEntry(
        playlist: playlist,
        id: r.read<String>('id'),
        rawName: name,
        title: r.readNullable<String>('clean_title') ?? name,
        image: r.readNullable<String>('image') ?? '',
        categoryId: r.readNullable<String>('category_id'),
        year: r.readNullable<int>('release_year'),
        rating: r.readNullable<double>('rating'),
        genre: r.readNullable<String>('genre'),
        quality: _tag(r.readNullable<String>('quality_tag')),
        lang: _tag(r.readNullable<String>('lang_tag')),
      );
      entries.add(e);
      (hist[r.read<String>('hist')] ??= []).add(e);
      (fav[r.read<String>('fav')] ??= []).add(e);
    }
    await _addUserState(hist, fav);
    return entries;
  }

  static String? _tag(String? s) => s == null || s.isEmpty ? null : s;

  /// Marcas del usuario (Mi lista, visto, progreso) para una página.
  Future<void> _addUserState(Map<String, List<CatalogEntry>> hist,
      Map<String, List<CatalogEntry>> fav) async {
    if (hist.isEmpty) return;
    final favorites = await _run(
      'SELECT DISTINCT ${_src.favoriteKey} AS k FROM favorites '
      'WHERE playlist_id = ? AND content_type = ? '
      'AND ${_src.favoriteKey} IN (${_marks(fav.length)})',
      [_pid, _type.index, ...fav.keys],
    );
    for (final r in favorites) {
      for (final e in fav[r.read<String>('k')]!) {
        e.favorite = true;
      }
    }
    if (!series) {
      final rows = await _run(
        'SELECT stream_id AS k, watch_duration AS w, total_duration AS d, '
        '$_seen AS seen FROM watch_histories WHERE playlist_id = ? '
        'AND stream_id IN (${_marks(hist.length)})',
        [_pid, ...hist.keys],
      );
      for (final r in rows) {
        final d = r.readNullable<int>('d') ?? 0;
        if (d <= 0) continue;
        final p = (r.readNullable<int>('w') ?? 0) / d;
        for (final e in hist[r.read<String>('k')]!) {
          e.watched = r.read<bool>('seen');
          e.progress = e.watched || p <= 0 ? null : p;
        }
      }
      return;
    }
    final rows = await _run(
      'SELECT h.series_id AS k, '
      'SUM(CASE WHEN $_seen THEN 1 ELSE 0 END) AS done, '
      '(SELECT COUNT(*) FROM ${_src.episodes} e '
      'WHERE e.playlist_id = h.playlist_id AND e.series_id = h.series_id) AS n '
      'FROM watch_histories h WHERE h.playlist_id = ? '
      'AND h.series_id IN (${_marks(hist.length)}) GROUP BY h.series_id',
      [_pid, ...hist.keys],
    );
    for (final r in rows) {
      final n = r.read<int>('n');
      final done = r.read<int>('done');
      for (final e in hist[r.read<String>('k')]!) {
        e.watched = n > 0 && done >= n;
        // Empezada aunque no se haya terminado ningún episodio.
        if (!e.watched) e.progress = n > 0 ? (done / n).clamp(0.05, 1) : 0.05;
        if (n > done) e.pending = n - done;
      }
    }
  }

  /// Iniciales presentes, con el índice de su primer título. Un recorrido del
  /// índice de nombre; el salto en sí es una página en ese desplazamiento.
  ///
  /// `#` reúne cifras y signos (van delante de la A); los alfabetos no latinos
  /// aparecen tras la Z con su propia inicial.
  @override
  Future<List<CatalogLetter>> letters(CatalogQuery q) async {
    final from = _from(q);
    final rows = await _run(
      "SELECT ${CatalogRepository.initialOf('t.sort_name')} AS c, COUNT(*) AS n "
      'FROM ${from.text} GROUP BY c ORDER BY c',
      from.args,
    );
    return lettersOf(rows);
  }

  /// Inicial de una clave de orden; `n~` es la Ñ ([sortNameOf]).
  static String initialOf(String column) =>
      "CASE WHEN substr($column, 1, 2) = 'n~' THEN 'n~' "
      "ELSE substr(COALESCE($column, ''), 1, 1) END";

  /// [rows]: inicial `c` de la clave de orden y cuántos `n`, por orden.
  static List<CatalogLetter> lettersOf(List<QueryRow> rows) {
    final counts = <String, int>{'#': 0};
    for (var c = 0x41; c <= 0x5A; c++) {
      counts[String.fromCharCode(c)] = 0;
      if (c == 0x4E) counts['Ñ'] = 0;
    }
    for (final r in rows) {
      final c = r.read<String>('c');
      final label = c.isEmpty || c.compareTo('a') < 0
          ? '#'
          : (c == 'n~' ? 'Ñ' : c.toUpperCase());
      counts[label] = (counts[label] ?? 0) + r.read<int>('n');
    }
    final out = <CatalogLetter>[];
    var offset = 0;
    counts.forEach((label, n) {
      out.add(CatalogLetter(label, offset, n));
      offset += n;
    });
    return out;
  }

  /// Ordena todo el ámbito: se usa solo al restaurar una posición que se movió.
  @override
  Future<int?> indexOf(CatalogQuery q, String key) async {
    if (!key.startsWith('$_pid|')) return null;
    final id = key.substring(_pid.length + 1);
    final from = _from(q);
    final rows = await _run(
      'SELECT i FROM (SELECT t.${_src.id} AS id, '
      'ROW_NUMBER() OVER (ORDER BY ${_orderBy(q)}) - 1 AS i '
      'FROM ${from.text}) WHERE id = ? LIMIT 1',
      [...from.args, id],
    );
    return rows.isEmpty ? null : rows.first.read<int>('i');
  }

  /// Categorías con contenido, en el orden del proveedor.
  @override
  Future<List<CatalogCategory>> categories(Set<String> excluded) async {
    final not = excluded.isEmpty
        ? ''
        : ' AND c.category_id NOT IN (${_marks(excluded.length)})';
    final type = _src.contentType == null
        ? ''
        : ' AND content_type = ${_src.contentType}';
    final rows = await _run(
      'SELECT c.category_id AS id, c.category_name AS name, x.n '
      'FROM categories c JOIN (SELECT category_id, COUNT(*) AS n '
      'FROM ${_src.table} WHERE playlist_id = ?$type GROUP BY category_id) x '
      'ON x.category_id = c.category_id '
      'WHERE c.playlist_id = ? AND c.type = ?$not ORDER BY c.rowid',
      [_pid, _pid, series ? 'series' : 'vod', ...excluded],
    );
    return CatalogCategory.labelled([
      for (final r in rows)
        (r.read<String>('id'), r.read<String>('name'), r.read<int>('n')),
    ]);
  }

  /// Géneros y décadas presentes, para el panel de filtros. Los de categorías
  /// ocultas o protegidas no se enseñan.
  @override
  Future<CatalogFacets> facets(Set<String> excluded) async {
    final visible = excluded.isEmpty
        ? ''
        : ' AND (category_id IS NULL OR category_id NOT IN '
            '(${_marks(excluded.length)}))';
    final type = '${_src.contentType == null ? '' : ' AND content_type = '
        '${_src.contentType}'}$visible';
    final genres = <String, (String, int)>{};
    if (_src.genre != null) {
      final rows = await _run(
        'SELECT ${_src.genre} AS g, COUNT(*) AS n FROM ${_src.table} '
        'WHERE playlist_id = ? AND genre_key IS NOT NULL$type GROUP BY g',
        [_pid, ...excluded],
      );
      for (final r in rows) {
        final n = r.read<int>('n');
        for (final label in splitGenreLabels(r.read<String>('g'))) {
          final key = foldGenre(label);
          if (key.isEmpty) continue;
          final seen = genres[key];
          genres[key] = (seen?.$1 ?? label, (seen?.$2 ?? 0) + n);
        }
      }
    }
    final decades = await _run(
      'SELECT DISTINCT (release_year / 10) * 10 AS d FROM ${_src.table} '
      'WHERE playlist_id = ?$type AND release_year IS NOT NULL ORDER BY d DESC',
      [_pid, ...excluded],
    );
    final sorted = genres.entries.toList()
      ..sort((a, b) => b.value.$2.compareTo(a.value.$2));
    return CatalogFacets(
      // Los más poblados: hay proveedores con cientos de «géneros» de un título.
      genres: {for (final e in sorted.take(40)) e.key: e.value.$1},
      decades: [for (final r in decades) r.read<int>('d')],
    );
  }

  /// Fila completa como [ContentItem], para abrir la ficha.
  Future<ContentItem?> resolve(CatalogEntry e) async {
    if (playlist.type == PlaylistType.m3u) {
      if (series) {
        return _build(() =>
            ContentItem(e.id, e.rawName, e.image, ContentType.series));
      }
      final M3uItem? item = await _db.getM3uItemsByUrlAndPlaylist(_pid, e.id);
      if (item == null) return null;
      return _build(() => ContentItem(item.url, item.name ?? '',
          item.tvgLogo ?? '', ContentType.vod, m3uItem: item));
    }
    if (series) {
      final s = await _db.findSeriesById(e.id, _pid);
      if (s == null) return null;
      return _build(() => ContentItem(
          s.seriesId, s.name, s.cover ?? '', ContentType.series,
          seriesStream: s));
    }
    final m = await _db.findMovieById(e.id, _pid);
    if (m == null) return null;
    return _build(() => ContentItem(
        m.streamId, m.name, m.streamIcon, ContentType.vod,
        containerExtension: m.containerExtension, vodStream: m));
  }

  /// [ContentItem] calcula su URL con la lista activa: se construye con la suya.
  /// Todo ocurre en el mismo tick, así que nadie más ve el cambio.
  ContentItem _build(ContentItem Function() make) {
    final active = AppState.currentPlaylist;
    AppState.currentPlaylist = playlist;
    try {
      return make();
    } finally {
      AppState.currentPlaylist = active;
    }
  }

  /// Sinopsis y fondo que ya están guardados (las listas solo los traen para
  /// las series).
  Future<(String?, String?)> plotOf(CatalogEntry e) async {
    if (!series || playlist.type != PlaylistType.xtream) return (null, null);
    final s = await _db.findSeriesById(e.id, _pid);
    return (s?.plot, s?.backdropPath?.firstOrNull);
  }

  /// Borra el historial de esta sección (películas o series) en esta fuente.
  Future<void> clearHistory() =>
      _deleteHistory('content_type', Variable.withInt(_type.index));

  /// Borra historial y lo anota, para que también se quite en los demás
  /// aparatos si se sincronizan por Drive.
  Future<void> _deleteHistory(String column, Variable<Object> value) async {
    final where = 'FROM watch_histories WHERE playlist_id = ? AND $column = ?';
    final variables = [Variable.withString(_pid), value];
    final rows = await _db
        .customSelect('SELECT stream_id $where', variables: variables)
        .get();
    await SyncJournal.historyRemovedAll(
        _pid, [for (final r in rows) r.read<String>('stream_id')]);
    await _db.customUpdate('DELETE $where',
        variables: variables, updates: {_db.watchHistories});
  }

  // ------------------------------------------------------------------ Visto

  /// Marca o desmarca una película. «Vista» es una fila de historial al 100 %,
  /// que es lo que ya entienden Continuar viendo, la copia y el casting.
  /// Desmarcar solo toca Trakt con [inTrakt]: allí se borran todas las
  /// reproducciones, y eso lo decide el usuario.
  Future<void> setMovieWatched(ContentItem item, bool watched,
      {bool inTrakt = false}) async {
    final id = item.m3uItem?.id ?? item.id;
    if (!watched) return _forget('stream_id', id, inTrakt: inTrakt);
    await _markWatched([
      (id: id, title: item.name, image: item.imagePath, seriesId: null, secs: 0),
    ]);
  }

  /// Marca todos los episodios guardados de una serie. Devuelve false si aún no
  /// se conocen sus episodios (el panel los da al abrir la ficha).
  Future<bool> setSeriesWatched(String seriesId, bool watched,
      {bool inTrakt = false}) async {
    if (!watched) {
      await _forget('series_id', seriesId, inTrakt: inTrakt);
      return true;
    }
    final m3u = playlist.type == PlaylistType.m3u;
    final rows = m3u
        ? await _run(
            'SELECT i.id AS id, e.name AS title, e.cover AS image, 0 AS secs '
            'FROM m3u_episodes e JOIN m3u_items i '
            'ON i.playlist_id = e.playlist_id AND i.url = e.url '
            'WHERE e.playlist_id = ? AND e.series_id = ?',
            [_pid, seriesId])
        : await _run(
            'SELECT episode_id AS id, title, movie_image AS image, '
            'COALESCE(duration_secs, 0) AS secs FROM episodes '
            'WHERE playlist_id = ? AND series_id = ?',
            [_pid, seriesId]);
    if (rows.isEmpty) return false;
    await _markWatched([
      for (final r in rows)
        (
          id: r.read<String>('id'),
          title: r.read<String>('title'),
          image: r.readNullable<String>('image'),
          seriesId: seriesId,
          secs: r.read<int>('secs'),
        ),
    ]);
    return true;
  }

  /// Las filas que quitaría desmarcar esta película o esta serie.
  Future<List<WatchHistory>> movieRows(ContentItem item) =>
      _rowsOf('stream_id', item.m3uItem?.id ?? item.id);
  Future<List<WatchHistory>> seriesRows(String seriesId) =>
      _rowsOf('series_id', seriesId);

  Future<List<WatchHistory>> _rowsOf(String column, String id) async {
    final rows = await _db.customSelect(
      'SELECT stream_id FROM watch_histories WHERE playlist_id = ? '
      'AND $column = ?',
      variables: [Variable.withString(_pid), Variable.withString(id)],
    ).get();
    return [
      for (final r in rows) _row(r.read<String>('stream_id'), DateTime.now()),
    ];
  }

  Future<void> _forget(String column, String id,
      {required bool inTrakt}) async {
    final rows = await _rowsOf(column, id);
    await _deleteHistory(column, Variable.withString(id));
    WatchedMark(unwatched: rows, inTrakt: inTrakt).emit();
  }

  WatchHistory _row(String id, DateTime at) => WatchHistory(
        playlistId: _pid,
        contentType: _type,
        streamId: id,
        lastWatched: at,
        title: '',
      );

  Future<void> _markWatched(
      List<
              ({
                String id,
                String title,
                String? image,
                String? seriesId,
                int secs
              })>
          items) async {
    final now = DateTime.now();
    final known = <String, int>{};
    for (var i = 0; i < items.length; i += 500) {
      final ids = [for (final e in items.skip(i).take(500)) e.id];
      final rows = await _run(
        'SELECT stream_id AS k, total_duration AS d FROM watch_histories '
        'WHERE playlist_id = ? AND total_duration > 0 '
        'AND stream_id IN (${_marks(ids.length)})',
        [_pid, ...ids],
      );
      for (final r in rows) {
        known[r.read<String>('k')] = r.read<int>('d');
      }
    }
    await _db.batch((b) {
      b.insertAllOnConflictUpdate(_db.watchHistories, [
        for (final e in items)
          () {
            final total = Duration(
                milliseconds: known[e.id] ??
                    (e.secs > 0 ? e.secs * 1000 : _unknownDurationMs));
            return WatchHistory(
              playlistId: _pid,
              contentType: _type,
              streamId: e.id,
              seriesId: e.seriesId,
              watchDuration: total,
              totalDuration: total,
              lastWatched: now,
              imagePath: e.image,
              title: e.title,
              watchedAt: now,
            ).toDriftCompanion();
          }(),
      ]);
    });
    WatchedMark(watched: [for (final e in items) _row(e.id, now)]).emit();
  }

  /// Duración simbólica cuando no se conoce la real: el reproductor la corrige
  /// en cuanto se vea de verdad.
  static const _unknownDurationMs = kUnknownDurationCatalogMs;

  // --------------------------------------------------------- Filas antiguas

  /// Títulos sin claves (anteriores al esquema 19).
  Future<int> pendingKeys() async {
    final rows = await _run(
      'SELECT COUNT(*) AS n FROM ${_src.table} '
      'WHERE playlist_id = ? AND sort_name IS NULL',
      [_pid],
    );
    return rows.first.read<int>('n');
  }

  /// Calcula las claves de las filas antiguas por lotes. Reanudable: lo hecho
  /// queda hecho aunque se cierre la app a mitad.
  ///
  /// Mientras se calcula un lote, una sincronización puede borrar la tabla y
  /// volver a llenarla, y SQLite reutiliza los `rowid`. Por eso cada escritura
  /// exige que la fila siga sin clave (las sincronizadas ya la traen) y con el
  /// mismo nombre del que se calculó.
  Future<void> backfill({
    required int total,
    void Function(double progress)? onProgress,
    bool Function()? isCancelled,
    int batchSize = 2000,
  }) async {
    final xtream = playlist.type == PlaylistType.xtream;
    final extra = !xtream
        ? ''
        : series
            ? ', genre, rating, rating5based, release_date, last_modified'
            : ', genre, rating, rating5based';
    final sets = 'sort_name = ?, clean_title = ?, release_year = ?, '
        'quality_tag = ?, lang_tag = ?'
        '${xtream ? ', rating_value = ?, genre_key = ?' : ''}'
        '${xtream && series ? ', added_at = ?' : ''}';
    var done = 0;
    var after = 0;
    while (isCancelled?.call() != true) {
      final rows = await _run(
        'SELECT rowid AS rid, name$extra FROM ${_src.table} '
        'WHERE playlist_id = ? AND sort_name IS NULL AND rowid > ? '
        'ORDER BY rowid LIMIT ?',
        [_pid, after, batchSize],
      );
      if (rows.isEmpty) {
        // Una sincronización pudo dejar filas por debajo del cursor.
        if (after == 0) return;
        after = 0;
        continue;
      }
      after = rows.last.read<int>('rid');
      final keys = await deriveCatalogKeys([
        for (final r in rows)
          CatalogRaw(
            name: r.readNullable<String>('name') ?? '',
            genre: xtream ? r.readNullable<String>('genre') : null,
            rating: xtream ? r.readNullable<String>('rating') : null,
            rating5: xtream ? r.readNullable<double>('rating5based') : null,
            releaseDate: xtream && series
                ? r.readNullable<String>('release_date')
                : null,
            added: xtream && series
                ? r.readNullable<String>('last_modified')
                : null,
          ),
      ]);
      // Escrituras cortas: entre una y otra pasan las consultas de la rejilla.
      for (var i = 0; i < rows.length; i += _writeChunk) {
        if (isCancelled?.call() == true) return;
        await _db.batch((b) {
          for (var j = i; j < rows.length && j < i + _writeChunk; j++) {
            final k = keys[j];
            b.customStatement(
              'UPDATE ${_src.table} SET $sets '
              'WHERE rowid = ? AND sort_name IS NULL AND name IS ?',
              [
                k.sortName, k.title, k.year, k.quality, k.lang, //
                if (xtream) ...[k.rating, k.genreKey],
                if (xtream && series) k.addedAt,
                rows[j].read<int>('rid'),
                rows[j].readNullable<String>('name'),
              ],
            );
          }
        });
      }
      done += rows.length;
      onProgress?.call(total <= 0 ? 1 : (done / total).clamp(0, 1));
    }
  }

  static const _writeChunk = 500;
}

class _Sql {
  final StringBuffer _b = StringBuffer();
  final List<Object> args = [];

  void add(String s, [List<Object> a = const []]) {
    _b.write(s);
    args.addAll(a);
  }

  String get text => _b.toString();
}

String _marks(int n) => List.filled(n, '?').join(', ');
