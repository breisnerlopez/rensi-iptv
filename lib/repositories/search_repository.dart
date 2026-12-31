import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/global_search_result.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/series.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/repositories/search_text.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/database_service.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/utils/genre_utils.dart';
import 'package:rensi_iptv/utils/type_convertions.dart';

/// Una página de resultados locales, ya ordenada por relevancia.
class LocalSearchPage {
  const LocalSearchPage(this.items, {required this.hasMore});

  static const empty = LocalSearchPage([], hasMore: false);

  final List<LocalContentMatch> items;
  final bool hasMore;
}

/// Búsqueda sobre el catálogo propio (todas las fuentes) sin cargarlo en RAM.
///
/// ## Cómo funciona
///
/// Una tabla auxiliar estrecha (`search_index_v2`) guarda, por cada título, su
/// forma normalizada: sin tildes, sin mayúsculas y sin las etiquetas del
/// proveedor. Cada pulsación recorre SOLO esa tabla y pide al catálogo las
/// filas completas de la página que se va a ver.
///
/// Se midieron tres caminos con 40.000 + 5.000 + 2.900 títulos: `LIKE` sobre
/// las tablas del catálogo (≈20 ms por variante de mayúsculas, sin tildes), FTS5
/// (≈1 ms, pero sin relevancia propia ni coincidencias en mitad de palabra) y
/// esta tabla (≈7 ms, con relevancia completa en SQL). Las cifras están en
/// `test/repositories/search_repository_test.dart`.
///
/// ## Por qué no es parte del esquema Drift
///
/// Es una caché que se puede borrar en cualquier momento: se crea con
/// `CREATE TABLE IF NOT EXISTS`, se rellena por diferencias y nunca es la fuente
/// de un dato (los resultados siempre se leen del catálogo, de modo que una fila
/// atrasada no puede enseñar un título que ya no existe). Al cambiar la
/// normalización basta con subir la versión del nombre.
class SearchRepository {
  SearchRepository._(this._db);

  final AppDatabase _db;

  static final Expando<SearchRepository> _byDatabase = Expando();

  /// La instancia de la base de datos en uso.
  static SearchRepository get instance {
    final db = DatabaseService.database;
    return _byDatabase[db] ??= SearchRepository._(db);
  }

  static const _table = 'search_index_v2';
  static const _oldTables = ['search_index_v1'];

  /// Cada tipo ocupa su propio rango de ids: recorrer un tipo es recorrer un
  /// tramo contiguo de la tabla, sin índice aparte.
  static const _span = 0x100000000;

  /// Filas leídas del catálogo por tanda al indexar.
  static const _chunk = 2000;

  /// Por debajo de esto, ponerse al día es instantáneo y se espera; por encima
  /// se busca con lo que hay y se avisa por [revision] al terminar.
  static const _smallCatalogue = 3000;

  static const _marker = '__complete__';

  /// Sube cuando el índice incorpora cambios: quien muestre resultados puede
  /// repetir la consulta.
  final ValueNotifier<int> revision = ValueNotifier(0);

  bool _complete = false;
  bool _tableReady = false;
  int _rows = 0;
  int? _seenChanges;
  DateTime? _lastSync;
  Future<void>? _syncing;

  // --- Índice ----------------------------------------------------------------

  /// Prepara el índice en segundo plano. Llamarlo al abrir Buscar (o al acabar
  /// de sincronizar una lista) hace que la primera pulsación ya sea rápida.
  Future<void> warmUp() async {
    _pinKnown = false;
    await _ensureTable();
    if (await _isStale()) await _sync();
  }

  static StreamSubscription<dynamic>? _catalogueSub;
  static Timer? _idleTimer;

  /// Prepara el índice con la app en reposo: poco después de arrancar y tras
  /// cada sincronización, no cuando la persona ya está escribiendo.
  static void warmUpWhenIdle({Duration startup = const Duration(seconds: 20)}) {
    void later(Duration delay) {
      _idleTimer?.cancel();
      _idleTimer = Timer(delay, () async {
        try {
          await instance.warmUp();
        } catch (_) {
          // Buscar lo reintenta al abrirse.
        }
      });
    }

    _catalogueSub ??= EventBus()
        .on<dynamic>('catalogue_changed')
        .listen((_) => later(const Duration(seconds: 8)));
    later(startup);
  }

  /// Borra del índice los títulos de una lista eliminada: son datos que la
  /// persona pidió borrar.
  Future<void> forgetPlaylist(String playlistId) async {
    await _ensureTable();
    await _db.customUpdate(
      'DELETE FROM $_table WHERE pl = ?',
      variables: [Variable<String>(playlistId)],
      updateKind: UpdateKind.delete,
    );
  }

  // --- Categorías ocultas y bloqueadas ----------------------------------------

  bool _pinKnown = false;

  /// Lo que no puede salir en ningún resultado: categorías ocultas siempre, y
  /// protegidas mientras no se haya puesto el PIN. Mismo criterio que el
  /// catálogo.
  Future<Set<String>> _excluded() async {
    final hidden = await UserPreferences.getHiddenCategories();
    final locked = await UserPreferences.getLockedCategories();
    if (locked.isEmpty || ParentalService.instance.isUnlocked) {
      return hidden.toSet();
    }
    // Leer el almacén seguro en cada letra sería caro: se recuerda que hay PIN.
    if (!_pinKnown) {
      try {
        _pinKnown = await ParentalService.instance.hasPin();
      } catch (_) {
        _pinKnown = true; // Ante la duda, no enseñar.
      }
    }
    return {...hidden, if (_pinKnown) ...locked};
  }

  static String _allowed(String column, Set<String> excluded) => excluded.isEmpty
      ? '1'
      : "($column IS NULL OR $column NOT IN (${[
          for (final c in excluded) "'${c.replaceAll("'", "''")}'",
        ].join(',')}))";

  Future<void> _ensureTable() async {
    if (_tableReady) return;
    // id · tipo y posición; src · tabla de origen; pl/item · identidad;
    // cat · categoría, para ocultas y bloqueadas; t · título entre espacios; b · título sin artículo; x · etiquetas, género
    // y reparto; tm · id de TMDb; sig · huella para detectar cambios.
    for (final old in _oldTables) {
      await _db.customStatement('DROP TABLE IF EXISTS $old');
    }
    await _db.customStatement(
      'CREATE TABLE IF NOT EXISTS $_table ('
      'id INTEGER PRIMARY KEY, src INTEGER NOT NULL, pl TEXT NOT NULL, '
      'item TEXT NOT NULL, cat TEXT, t TEXT NOT NULL, b TEXT, x TEXT NOT NULL, '
      'tm INTEGER, sig TEXT, UNIQUE (src, pl, item))',
    );
    final row = await _db
        .customSelect(
          'SELECT (SELECT count(*) FROM $_table WHERE src >= 0) AS n, '
          "EXISTS(SELECT 1 FROM $_table WHERE src = -1 AND item = '$_marker') "
          'AS done',
        )
        .getSingle();
    _rows = row.read<int>('n');
    _complete = row.read<int>('done') == 1;
    _tableReady = true;
  }

  /// `total_changes()` cuenta toda fila escrita por esta conexión: si no se ha
  /// movido, el catálogo es el mismo y no hay nada que comparar.
  Future<int> _totalChanges() async => (await _db
          .customSelect('SELECT total_changes() AS c')
          .getSingle())
      .read<int>('c');

  Future<bool> _isStale() async {
    if (_seenChanges == null) return true;
    return await _totalChanges() != _seenChanges;
  }

  /// Deja el índice listo para consultar sin hacer esperar a quien teclea.
  Future<void> _prepare() async {
    await _ensureTable();
    if (!await _isStale()) return;
    final last = _lastSync;
    if (_complete && _rows > _smallCatalogue) {
      // Un catálogo grande no se compara entero en cada pulsación.
      if (last == null ||
          DateTime.now().difference(last) > const Duration(seconds: 5)) {
        unawaited(_sync());
      }
      return;
    }
    final sync = _sync();
    if (_complete) return sync;
    // Primera vez: un margen corto para los catálogos pequeños. Pasado, se
    // responde con la búsqueda directa mientras se termina de indexar.
    final done = Completer<void>();
    final timer = Timer(const Duration(milliseconds: 250), () {
      if (!done.isCompleted) done.complete();
    });
    unawaited(sync.whenComplete(() {
      timer.cancel();
      if (!done.isCompleted) done.complete();
    }));
    await done.future;
  }

  Future<void> _sync() => _syncing ??= _runSync().whenComplete(() {
        _syncing = null;
      });

  Future<void> _runSync() async {
    try {
      var changed = false;
      // Se repite hasta que una pasada no encuentra diferencias: así un cambio
      // llegado a mitad (otra lista que se sincroniza) no se pierde.
      for (var pass = 0; pass < 4; pass++) {
        final before = await _totalChanges();
        var wrote = false;
        for (final s in _sources) {
          if (await _syncSource(s)) wrote = true;
        }
        if (!_complete) {
          await _db.customStatement(
            'INSERT OR IGNORE INTO $_table (id, src, pl, item, t, x) '
            "VALUES (-1, -1, '', '$_marker', '', '')",
          );
          _complete = true;
          wrote = true;
        }
        changed = changed || wrote;
        if (!wrote) {
          _seenChanges = before;
          break;
        }
      }
      _lastSync = DateTime.now();
      if (changed) {
        _rows = (await _db
                .customSelect(
                    'SELECT count(*) AS n FROM $_table WHERE src >= 0')
                .getSingle())
            .read<int>('n');
        revision.value++;
      }
    } catch (e) {
      // La base se cerró o el disco está lleno: la búsqueda directa sigue
      // funcionando y se reintentará en la próxima consulta.
      debugPrint('search index sync failed: ${e.runtimeType}');
    }
  }

  static const _sources = <_Source>[
    _Source(
      src: 0,
      table: 'live_streams',
      item: 'stream_id',
      clean: 'NULL',
      name: 'v.name',
      kind: '0',
      extra: "''",
      stamp: "''",
      tmdb: 'NULL',
    ),
    _Source(
      src: 1,
      table: 'vod_streams',
      item: 'stream_id',
      clean: 'v.clean_title',
      name: 'v.name',
      kind: '1',
      extra: "COALESCE(v.genre, '')",
      stamp: "COALESCE(v.genre, '')",
      tmdb: 'v.tmdb_id',
    ),
    _Source(
      src: 2,
      table: 'series_streams',
      item: 'series_id',
      clean: 'v.clean_title',
      name: 'v.name',
      kind: '2',
      extra: "COALESCE(v.genre, '') || ' ' || COALESCE(v.\"cast\", '') || ' ' "
          "|| COALESCE(v.director, '')",
      stamp: "COALESCE(v.genre, '') || '|' || COALESCE(v.director, '') "
          "|| '|' || length(COALESCE(v.\"cast\", ''))",
      tmdb: 'v.tmdb_id',
    ),
    _Source(
      src: 3,
      table: 'm3u_items',
      item: 'id',
      clean: 'v.clean_title',
      name: "COALESCE(v.name, v.tvg_name, '')",
      kind: 'v.content_type',
      extra: "COALESCE(v.group_title, '')",
      stamp: "COALESCE(v.group_title, '')",
      tmdb: 'NULL',
    ),
  ];

  Future<bool> _syncSource(_Source s) async {
    var wrote = false;
    final removed = await _db.customUpdate(
      'DELETE FROM $_table WHERE id IN (SELECT i.id FROM $_table i '
      'LEFT JOIN ${s.table} v ON v.${s.item} = i.item AND v.playlist_id = i.pl '
      'WHERE i.src = ${s.src} AND v.${s.item} IS NULL)',
      updateKind: UpdateKind.delete,
    );
    if (removed > 0) wrote = true;

    final next = <int, int>{};
    var after = -1;
    while (true) {
      final rows = await _db.customSelect(
        'SELECT v.rowid AS rid, v.playlist_id AS pl, v.${s.item} AS item, '
        'v.category_id AS cat, ${s.clean} AS clean, '
        '${s.name} AS name, ${s.kind} AS kind, ${s.extra} AS extra, '
        '${s.tmdb} AS tm, ${s.signature} AS sig '
        'FROM ${s.table} v LEFT JOIN $_table i '
        'ON i.src = ${s.src} AND i.pl = v.playlist_id AND i.item = v.${s.item} '
        'WHERE v.rowid > ? AND (i.id IS NULL OR i.sig IS NOT ${s.signature}) '
        'ORDER BY v.rowid LIMIT $_chunk',
        variables: [Variable<int>(after)],
      ).get();
      if (rows.isEmpty) break;
      after = rows.last.read<int>('rid');
      wrote = true;

      final texts = await _normalize([
        for (final row in rows)
          (
            row.data['name'] as String? ?? '',
            row.data['clean'] as String?,
            row.data['extra'] as String? ?? '',
          ),
      ]);
      final args = <List<Object?>>[];
      for (final (i, row) in rows.indexed) {
        final data = row.data;
        final kind = (data['kind'] as int?) ?? 1;
        final (t, bare, x) = texts[i];
        final id = next[kind] ??= await _nextId(kind);
        next[kind] = id + 1;
        args.add([
          id, s.src, data['pl'], data['item'], data['cat'], //
          t, bare, x, data['tm'], data['sig'],
        ]);
      }
      await _db.batch((b) {
        for (final a in args) {
          b.customStatement(
            'INSERT OR REPLACE INTO $_table '
            '(id, src, pl, item, cat, t, b, x, tm, sig) '
            'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
            a,
          );
        }
      });
      if (rows.length < _chunk) break;
      await Future<void>.delayed(Duration.zero);
    }
    return wrote;
  }

  /// Un lote grande se normaliza en otro isolate; uno pequeño no compensa, pero
  /// cede el hilo antes de que se note en el foco.
  static Future<List<_IndexText>> _normalize(List<_IndexSource> rows) async {
    if (rows.length >= 1000) return compute(_normalizeAll, rows);
    final out = <_IndexText>[];
    final slice = Stopwatch()..start();
    for (final r in rows) {
      out.add(_normalizeOne(r));
      if (slice.elapsedMilliseconds >= 5) {
        await Future<void>.delayed(Duration.zero);
        slice.reset();
      }
    }
    return out;
  }

  Future<int> _nextId(int kind) async {
    final row = await _db
        .customSelect(
          'SELECT max(id) AS m FROM $_table '
          'WHERE id >= ${kind * _span} AND id < ${(kind + 1) * _span}',
        )
        .getSingle();
    final m = row.data['m'] as int?;
    return m == null ? kind * _span : m + 1;
  }

  // --- Consulta --------------------------------------------------------------

  /// Página de resultados de un tipo, mejor coincidencia primero.
  ///
  /// Orden: título exacto · empieza por lo escrito (con o sin artículo) · lo
  /// contiene como palabra · empieza una palabra · todas las palabras en
  /// cualquier orden · en mitad de palabra · solo en género, reparto o
  /// etiquetas. A igualdad, primero lo ya visto o favorito y luego lo más corto.
  Future<LocalSearchPage> search(
    String query, {
    required ContentType type,
    String? playlistId,
    int offset = 0,
    int limit = 30,
  }) async {
    final match = _Match.of(normalizeQuery(query));
    if (match == null || limit <= 0) return LocalSearchPage.empty;
    await _prepare();
    if (!_complete) {
      return _searchDirect(query, type, playlistId, offset, limit);
    }
    final allowed = _allowed('cat', await _excluded());
    final rows = await _db.customSelect(
      'SELECT src, pl, item, ${match.rank} AS r, '
      '($_seenKey IN ($_seenSet)) AS seen '
      'FROM $_table WHERE ${_scope(type, playlistId)} AND $allowed '
      'AND ${match.where} '
      'ORDER BY r, seen DESC, length(t), t, id LIMIT ? OFFSET ?',
      variables: [
        ...match.variables,
        if (playlistId != null) Variable<String>(playlistId),
        Variable<int>(limit + 1),
        Variable<int>(offset),
      ],
    ).get();
    return _page(rows, limit);
  }

  /// Cuántos títulos de cada tipo coinciden con [query].
  Future<Map<ContentType, int>> count(String query, {String? playlistId}) async {
    final match = _Match.of(normalizeQuery(query));
    if (match == null) return const {};
    await _prepare();
    if (!_complete) return const {};
    final allowed = _allowed('cat', await _excluded());
    final rows = await _db.customSelect(
      'SELECT id / $_span AS k, count(*) AS n FROM $_table '
      'WHERE id >= 0 ${playlistId == null ? '' : 'AND pl = ?${_Match.next}'} '
      'AND $allowed AND ${match.where} GROUP BY k',
      variables: [
        ...match.variables,
        if (playlistId != null) Variable<String>(playlistId),
      ],
    ).get();
    return {
      for (final r in rows)
        ContentType.values[r.read<int>('k')]: r.read<int>('n'),
    };
  }

  /// Películas y series propias cuyo id de TMDb está en [tmdbIds] o cuyo título
  /// normalizado coincide con alguno de [titles]. Es la sustituta de recorrer
  /// el catálogo entero en memoria para cruzarlo con TMDb.
  Future<List<LocalContentMatch>> findOwned({
    Iterable<int> tmdbIds = const [],
    Iterable<String> titles = const [],
    int limit = 400,
  }) async {
    final ids = tmdbIds.where((i) => i > 0).toSet();
    final names = {
      for (final t in titles) ' ${indexTitle(t).title} ',
    }..remove('  ');
    if (ids.isEmpty && names.isEmpty) return const [];
    await _prepare();
    if (!_complete) await _syncing;
    final allowed = _allowed('cat', await _excluded());
    final conditions = [
      if (ids.isNotEmpty) 'tm IN (${ids.join(',')})',
      if (names.isNotEmpty)
        't IN (${List.filled(names.length, '?').join(',')})',
    ];
    final rows = await _db.customSelect(
      'SELECT src, pl, item FROM $_table '
      'WHERE id >= $_span AND id < ${3 * _span} '
      'AND $allowed AND (${conditions.join(' OR ')}) ORDER BY id LIMIT ?',
      variables: [
        for (final n in names) Variable<String>(n),
        Variable<int>(limit),
      ],
    ).get();
    return _hydrate(rows);
  }

  /// Títulos parecidos a [query] cuando no hay ninguna coincidencia: tolera una
  /// o dos letras cambiadas por palabra («matriz reloded»).
  Future<List<LocalContentMatch>> similar(
    String query, {
    int limit = 12,
    bool Function()? isCancelled,
  }) async {
    final q = normalizeQuery(query);
    final words = q.split(' ').where((w) => w.length >= 3).toList();
    if (words.isEmpty) return const [];
    await _prepare();
    if (!_complete) return const [];
    final allowed = _allowed('cat', await _excluded());
    // Basta con que una palabra comparta el comienzo, o el centro si la primera
    // letra es la equivocada.
    final probe = words.reduce((a, b) => b.length > a.length ? b : a);
    final rows = await _db.customSelect(
      'SELECT src, pl, item, t FROM $_table '
      'WHERE id >= 0 AND $allowed '
      'AND (instr(t, ?1) > 0 OR instr(t, ?2) > 0) LIMIT 4000',
      variables: [
        Variable<String>(' ${probe.substring(0, 2)}'),
        Variable<String>(probe.substring(1, probe.length.clamp(3, 4))),
      ],
    ).get();
    final scored = <(int, QueryRow)>[];
    final slice = Stopwatch()..start();
    for (final row in rows) {
      final title = row.read<String>('t').trim().split(' ');
      var total = 0;
      for (final w in words) {
        final max = w.length <= 4 ? 1 : 2;
        var best = max + 1;
        for (final t in title) {
          // «reload» frente a «reloaded»: se compara también con el comienzo.
          final head = t.length > w.length ? t.substring(0, w.length) : t;
          for (final candidate in {t, head}) {
            final d = editDistance(w, candidate, max: max);
            if (d < best) best = d;
          }
        }
        if (best > max) {
          total = -1;
          break;
        }
        total += best;
      }
      if (total >= 0) scored.add((total * 100 + title.length, row));
      if (slice.elapsedMilliseconds >= 8) {
        await Future<void>.delayed(Duration.zero);
        if (isCancelled?.call() == true) return const [];
        slice.reset();
      }
    }
    scored.sort((a, b) => a.$1.compareTo(b.$1));
    return _hydrate([for (final s in scored.take(limit)) s.$2]);
  }

  /// Duración total de un título, si se conoce por haberlo reproducido. Las
  /// listas no la traen en el catálogo y pedirla costaría una llamada por póster.
  Future<Duration?> knownDuration(LocalContentMatch match) async {
    final row = await (_db.select(_db.watchHistories)
          ..where((t) =>
              t.playlistId.equals(match.playlist.id) &
              t.streamId.equals(match.content.id)))
        .getSingleOrNull();
    final ms = row?.totalDuration ?? 0;
    return ms > 0 ? Duration(milliseconds: ms) : null;
  }

  /// Hay un índice completo. Falso solo los primeros segundos tras instalar o
  /// actualizar; mientras, se busca directamente en el catálogo.
  bool get isReady => _complete;

  // --- Género ----------------------------------------------------------------

  /// Géneros presentes en una lista Xtream, sin leer el catálogo: solo sus
  /// cadenas de género distintas.
  Future<List<String>> genres(String playlistId) async {
    final byLower = <String, String>{};
    for (final raw in await _genreStrings(playlistId)) {
      for (final g in splitGenres(raw)) {
        byLower.putIfAbsent(g.toLowerCase(), () => g);
      }
    }
    return byLower.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  Future<List<String>> _genreStrings(String playlistId) async {
    final allowed = _allowed('category_id', await _excluded());
    final rows = await _db.customSelect(
      'SELECT genre AS g FROM vod_streams WHERE playlist_id = ?1 '
      "AND genre IS NOT NULL AND genre <> '' AND $allowed "
      'UNION SELECT genre FROM series_streams WHERE playlist_id = ?1 '
      "AND genre IS NOT NULL AND genre <> '' AND $allowed",
      variables: [Variable<String>(playlistId)],
    ).get();
    return [for (final r in rows) r.read<String>('g')];
  }

  /// Títulos de [playlist] con [genre] como género completo («Drama» no trae
  /// «Melodrama»), películas primero y por páginas.
  Future<LocalSearchPage> byGenre(
    Playlist playlist,
    String genre, {
    int offset = 0,
    int limit = 60,
  }) async {
    final target = genre.trim().toLowerCase();
    final strings = [
      for (final raw in await _genreStrings(playlist.id))
        if (splitGenres(raw).any((g) => g.toLowerCase() == target)) raw,
    ];
    if (target.isEmpty || strings.isEmpty) return LocalSearchPage.empty;
    final allowed = _allowed('category_id', await _excluded());
    final marks = [
      for (var i = 0; i < strings.length; i++) '?${i + 4}',
    ].join(',');
    final rows = await _db.customSelect(
      'SELECT 1 AS src, playlist_id AS pl, stream_id AS item, name '
      'FROM vod_streams WHERE playlist_id = ?1 AND genre IN ($marks) '
      'AND $allowed UNION ALL SELECT 2, playlist_id, series_id, name '
      'FROM series_streams WHERE playlist_id = ?1 AND genre IN ($marks) '
      'AND $allowed ORDER BY src, name, item LIMIT ?2 OFFSET ?3',
      variables: [
        Variable<String>(playlist.id),
        Variable<int>(limit + 1),
        Variable<int>(offset),
        for (final s in strings) Variable<String>(s),
      ],
    ).get();
    return _page(rows, limit);
  }

  // --- Detalle interno -------------------------------------------------------

  String _scope(ContentType type, String? playlistId) =>
      'id >= ${type.index * _span} AND id < ${(type.index + 1) * _span}'
      '${playlistId == null ? '' : ' AND pl = ?${_Match.next}'}';

  static const _seenKey = "(id / $_span) || '|' || pl || '|' || item";

  /// Lo que la persona ya empezó o marcó: pesa más que un homónimo cualquiera.
  static const _seenSet =
      "SELECT content_type || '|' || playlist_id || '|' || "
      'COALESCE(series_id, stream_id) FROM watch_histories UNION '
      "SELECT content_type || '|' || playlist_id || '|' || stream_id "
      'FROM favorites';

  Future<LocalSearchPage> _page(List<QueryRow> rows, int limit) async {
    final more = rows.length > limit;
    final items = await _hydrate(more ? rows.sublist(0, limit) : rows);
    return LocalSearchPage(items, hasMore: more);
  }

  /// Lee del catálogo las filas completas de una página, conservando el orden.
  Future<List<LocalContentMatch>> _hydrate(List<QueryRow> rows) async {
    if (rows.isEmpty) return const [];
    final playlists = {
      for (final p in await PlaylistService.getPlaylists()) p.id: p,
    };
    final wanted = <(int, String), List<String>>{};
    for (final r in rows) {
      final pl = r.read<String>('pl');
      if (!playlists.containsKey(pl)) continue;
      (wanted[(r.read<int>('src'), pl)] ??= []).add(r.read<String>('item'));
    }
    // Otra vez sobre la fila real: el índice puede ir un paso por detrás de un
    // cambio de categoría.
    final excluded = (await _excluded()).toList();
    final found = <String, LocalContentMatch>{};
    for (final e in wanted.entries) {
      final (src, pl) = e.key;
      for (final (item, match)
          in await _load(src, playlists[pl]!, e.value, excluded)) {
        found['$src|$pl|$item'] = match;
      }
    }
    final out = <LocalContentMatch>[];
    for (final r in rows) {
      final m = found.remove(
          '${r.read<int>('src')}|${r.read<String>('pl')}|${r.read<String>('item')}');
      if (m != null) out.add(m);
    }
    return out;
  }

  static Expression<bool> _isAllowed(
          Expression<String> category, List<String> excluded) =>
      category.isNull() | category.isNotIn(excluded);

  /// La fila actual de un título concreto, o null si ya no existe o está oculto.
  Future<LocalContentMatch?> find(
      Playlist playlist, ContentType type, String id) async {
    final src = playlist.type == PlaylistType.m3u ? 3 : type.index;
    final rows =
        await _load(src, playlist, [id], (await _excluded()).toList());
    return rows.isEmpty ? null : rows.first.$2;
  }

  Future<List<(String, LocalContentMatch)>> _load(
    int src,
    Playlist playlist,
    List<String> ids,
    List<String> excluded,
  ) async {
    switch (src) {
      case 0:
        final rows = await (_db.select(_db.liveStreams)
              ..where((t) =>
                  t.playlistId.equals(playlist.id) & t.streamId.isIn(ids) &
                  _isAllowed(t.categoryId, excluded)))
            .get();
        return [
          for (final r in rows)
            (r.streamId, matchLive(playlist, LiveStream.fromDriftLiveStream(r))),
        ];
      case 1:
        final rows = await (_db.select(_db.vodStreams)
              ..where((t) =>
                  t.playlistId.equals(playlist.id) & t.streamId.isIn(ids) &
                  _isAllowed(t.categoryId, excluded)))
            .get();
        return [
          for (final r in rows)
            (r.streamId, matchVod(playlist, VodStream.fromDriftVodStream(r))),
        ];
      case 2:
        final rows = await (_db.select(_db.seriesStreams)
              ..where((t) =>
                  t.playlistId.equals(playlist.id) & t.seriesId.isIn(ids) &
                  _isAllowed(t.categoryId, excluded)))
            .get();
        return [
          for (final r in rows)
            (
              r.seriesId,
              matchSeries(playlist, SeriesStream.fromDriftSeriesStream(r)),
            ),
        ];
      case 3:
        final rows = await (_db.select(_db.m3uItems)
              ..where(
                  (t) => t.playlistId.equals(playlist.id) & t.id.isIn(ids) &
                  _isAllowed(t.categoryId, excluded)))
            .get();
        return [
          for (final r in rows)
            (r.id, matchM3u(playlist, M3uItem.fromData(r))),
        ];
    }
    return const [];
  }

  /// Búsqueda directa sobre las tablas del catálogo, para los segundos en que
  /// el índice se construye por primera vez. Las letras que pueden llevar tilde
  /// se piden como comodín y la coincidencia se comprueba después en Dart.
  Future<LocalSearchPage> _searchDirect(
    String raw,
    ContentType type,
    String? playlistId,
    int offset,
    int limit,
  ) async {
    final q = normalizeQuery(raw);
    final words = q.split(' ');
    final probe = words.reduce((a, b) => b.length > a.length ? b : a);
    final ascii = probe.codeUnits.every((c) => c < 0x80);
    final patterns = ascii
        ? {'%${probe.replaceAll(RegExp('[aceinousyz]'), '_')}%'}
        : {
            '%$probe%',
            '%${probe.toUpperCase()}%',
            '%${probe[0].toUpperCase()}${probe.substring(1)}%',
          };
    final allowed = _allowed('v.category_id', await _excluded());
    final found = <(int, int, QueryRow)>[];
    for (final s in _sources) {
      if (s.src != 3 && s.src != type.index) continue;
      final rows = await _db.customSelect(
        'SELECT ${s.src} AS src, v.playlist_id AS pl, v.${s.item} AS item, '
        '${s.name} AS name FROM ${s.table} v WHERE '
        '(${List.filled(patterns.length, '${s.name} LIKE ?').join(' OR ')}) '
        '${s.src == 3 ? 'AND v.content_type = ${type.index} ' : ''}'
        '${playlistId == null ? '' : 'AND v.playlist_id = ? '}'
        'AND $allowed LIMIT 400',
        variables: [
          for (final p in patterns) Variable<String>(p),
          if (playlistId != null) Variable<String>(playlistId),
        ],
      ).get();
      for (final r in rows) {
        final t = ' ${indexTitle(r.read<String>('name')).title} ';
        final rank = t == ' $q '
            ? 0
            : t.startsWith(' $q')
                ? 1
                : t.contains(' $q')
                    ? 2
                    : words.every((w) => t.contains(' $w'))
                        ? 3
                        : t.contains(q)
                            ? 4
                            : 9;
        if (rank < 9) found.add((rank, t.length, r));
      }
    }
    found.sort((a, b) =>
        a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
    return _page(
      [for (final f in found.skip(offset).take(limit + 1)) f.$3],
      limit,
    );
  }

  // --- Fila del catálogo → ítem reproducible ----------------------------------

  static LocalContentMatch matchVod(Playlist playlist, VodStream movie) => _wrap(
        playlist,
        () => ContentItem(
          movie.streamId,
          movie.name,
          movie.streamIcon,
          ContentType.vod,
          containerExtension: movie.containerExtension,
          vodStream: movie,
        ),
      );

  static LocalContentMatch matchSeries(Playlist playlist, SeriesStream serie) =>
      _wrap(
        playlist,
        () => ContentItem(
          serie.seriesId,
          serie.name,
          serie.cover ?? '',
          ContentType.series,
          seriesStream: serie,
        ),
      );

  /// `liveStream` es obligatorio: LiveStreamScreen lee su categoría al abrir.
  static LocalContentMatch matchLive(Playlist playlist, LiveStream channel) =>
      _wrap(
        playlist,
        () => ContentItem(
          channel.streamId,
          channel.name,
          channel.streamIcon,
          ContentType.liveStream,
          liveStream: channel,
        ),
      );

  static LocalContentMatch matchM3u(Playlist playlist, M3uItem item) => _wrap(
        playlist,
        () => ContentItem(
          item.id,
          item.name ?? safeString(item.tvgName),
          item.tvgLogo ?? '',
          item.contentType,
          m3uItem: item,
        ),
      );

  /// [ContentItem] calcula su URL al construirse con la lista activa: se apunta
  /// a la de origen solo durante la construcción (síncrona).
  static LocalContentMatch _wrap(
    Playlist playlist,
    ContentItem Function() build,
  ) {
    final previous = AppState.currentPlaylist;
    AppState.currentPlaylist = playlist;
    try {
      return LocalContentMatch(playlist: playlist, content: build());
    } finally {
      AppState.currentPlaylist = previous;
    }
  }
}

/// Nombre de la lista, título limpio si se conoce, y género y reparto.
typedef _IndexSource = (String, String?, String);

/// Columnas `t`, `b` y `x` del índice.
typedef _IndexText = (String, String?, String);

List<_IndexText> _normalizeAll(List<_IndexSource> rows) =>
    [for (final r in rows) _normalizeOne(r)];

_IndexText _normalizeOne(_IndexSource row) {
  final (name, clean, extra) = row;
  final text = indexTitle(name, clean: clean);
  return (
    ' ${text.title} ',
    text.bareTitle == null ? null : ' ${text.bareTitle} ',
    ' ${text.tags} ${foldSearchText(extra)} ',
  );
}

/// Una tabla del catálogo y cómo se lee para indexarla.
class _Source {
  const _Source({
    required this.src,
    required this.table,
    required this.item,
    required this.clean,
    required this.name,
    required this.kind,
    required this.extra,
    required this.stamp,
    required this.tmdb,
  });

  final int src;
  final String table;
  final String item;

  /// Título limpio ya calculado por el catálogo, si la tabla lo tiene.
  final String clean;
  final String name;
  final String kind;
  final String extra;
  final String stamp;
  final String tmdb;

  /// Huella de lo indexado. Del reparto, que es largo, solo el tamaño.
  String get signature =>
      "($name || '|' || $stamp || '|' || COALESCE($tmdb, 0) "
      "|| '|' || $kind || '|' || COALESCE(v.category_id, ''))";
}

/// La condición y la relevancia de una consulta, en SQL.
///
/// Parámetros: ?1 = « consulta» (con espacio delante), ?2 = consulta,
/// ?3 = consulta sin espacios, ?4…?9 = « palabra» (hasta seis).
class _Match {
  const _Match(this.where, this.rank, this.variables);

  final String where;
  final String rank;
  final List<Variable> variables;

  static const _maxWords = 6;

  /// Primer parámetro libre tras los de la coincidencia.
  static const next = 4 + _maxWords;

  static final RegExp _unspaced = RegExp(
      r'[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Thai}]',
      unicode: true);

  static _Match? of(String q) {
    if (q.isEmpty) return null;
    final words = q.split(' ').take(_maxWords).toList();
    final variables = <Variable>[
      Variable<String>(' $q'),
      Variable<String>(q),
      Variable<String>(q.replaceAll(' ', '')),
      for (var i = 0; i < _maxWords; i++)
        Variable<String>(i < words.length ? ' ${words[i]}' : ''),
    ];
    const starts = 'substr(t, 1, length(?1)) = ?1';
    const bareStarts = 'substr(b, 1, length(?1)) = ?1';
    // En chino, japonés o tailandés no hay espacios: cualquier posición vale.
    final glued = _unspaced.hasMatch(q);

    const rank = "CASE WHEN t = ?1 || ' ' OR b = ?1 || ' ' THEN 0 "
        "WHEN substr(t, 1, length(?1) + 1) = ?1 || ' ' "
        "OR substr(b, 1, length(?1) + 1) = ?1 || ' ' THEN 1 "
        'WHEN $starts OR $bareStarts THEN 2 '
        "WHEN instr(t, ?1 || ' ') > 0 THEN 3 "
        'WHEN instr(t, ?1) > 0 THEN 4 ';

    // Todos los parámetros deben aparecer en la sentencia aunque la forma corta
    // no los use (SQLite rechaza argumentos de más).
    final unused = "?2 || ?3 || ${[
      for (var i = 0; i < _maxWords; i++) '?${4 + i}'
    ].join(' || ')} IS NOT NULL";

    // Con una letra solo cuenta el comienzo del título: «a» en mitad de
    // cualquier palabra es el catálogo entero.
    if (q.length == 1 && !glued) {
      return _Match('($starts OR $bareStarts) AND $unused', '$rank ELSE 5 END',
          variables);
    }

    final inTitle = [
      for (var i = 0; i < words.length; i++) 'instr(t, ?${4 + i}) > 0',
    ].join(' AND ');
    final anywhere = [
      for (var i = 0; i < words.length; i++)
        '(instr(t, ?${4 + i}) > 0 OR instr(x, ?${4 + i}) > 0)',
    ].join(' AND ');
    final compact = q.replaceAll(' ', '').length >= 4
        // «spiderman» = «Spider-Man», «wall e» = «WALL·E».
        ? " OR instr(replace(t, ' ', ''), ?3) > 0"
        : '';
    final inside = q.length >= 3 || glued ? 'instr(t, ?2) > 0 OR ' : '';
    return _Match(
      '($inside($anywhere)$compact) AND $unused',
      '$rank WHEN $inTitle THEN 5 '
          "WHEN instr(replace(t, ' ', ''), ?3) = 1 THEN 6 "
          "WHEN instr(replace(t, ' ', ''), ?3) > 0 THEN 7 ELSE 8 END",
      variables,
    );
  }
}
