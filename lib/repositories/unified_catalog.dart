import 'package:drift/drift.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/services/service_locator.dart';

/// «Todas las fuentes»: las películas (o series) de varias listas en una sola
/// rejilla. Solo se funden los duplicados exactos ENTRE listas (misma obra, misma
/// calidad e idioma): «Dune 4K», «Dune LATINO» y «Dune VOSE» son tres tarjetas,
/// y lo que una lista repite dentro de sí misma se ve como en esa lista.
///
/// Buscar duplicados entre 45 000 filas no sale de ningún índice, así que al
/// abrir una consulta se deja resuelta en una tabla TEMPORAL ya ordenada
/// (posición → fuente e id) y desde ahí cada página, letra o posición es una
/// lectura por clave. Se tira al cambiar de consulta o al cerrar; no toca el esquema.
class UnifiedCatalog implements CatalogReader {
  /// [sources]: la primera manda cuando un título está en varias.
  UnifiedCatalog(this.sources, {AppDatabase? database})
      : assert(sources.isNotEmpty),
        _db = database ?? getIt<AppDatabase>();

  final List<CatalogRepository> sources;
  final AppDatabase _db;

  static int _instances = 0;
  final String _table = 'catalogo_unificado_${_instances++}';
  String? _built;
  bool _closed = false;

  /// La tabla es una sola: preparar y leer van de uno en uno.
  Future<void> _queue = Future.value();

  Future<T> _alone<T>(Future<T> Function() action) {
    final result = _queue.then((_) => action());
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  @override
  bool get canSortByAdded => sources.any((s) => s.canSortByAdded);
  @override
  bool get canSortByRating => sources.any((s) => s.canSortByRating);

  /// Lo que se ve: de cada título repetido entre listas, las filas de una sola
  /// (la primera o, en las colecciones del usuario, la más reciente). Si dos
  /// ids de TMDb distintos comparten nombre no son la misma obra: se ven todas.
  (String, List<Variable>) _works(CatalogQuery q) {
    final parts = <String>[];
    final args = <Variable>[];
    for (final (i, s) in sources.indexed) {
      final (sql, a) = s.unifiedRows(q, i);
      parts.add(sql);
      args.addAll([
        for (final v in a)
          v is int ? Variable.withInt(v) : Variable.withString(v as String),
      ]);
    }
    final all = parts.join(' UNION ALL ');
    const columns = 'r.src, r.id, r.rid, r.name, r.year, r.added, r.rating, '
        'r.so, r.at';
    if (q.scope.isPersonal) {
      return (
        'SELECT $columns FROM (SELECT *, '
            'FIRST_VALUE(src) OVER (PARTITION BY k ORDER BY at DESC, src) AS owner, '
            'MIN(tmdb) OVER (PARTITION BY k) AS t0, '
            'MAX(tmdb) OVER (PARTITION BY k) AS t1 FROM ($all)) r '
            'WHERE r.src = r.owner OR r.t0 <> r.t1',
        args,
      );
    }
    // Lo mismo sin ventanas, que con el catálogo entero cuestan diez veces más:
    // `d` son solo los repetidos, normalmente pocos.
    return (
      'WITH r AS MATERIALIZED ($all), d AS MATERIALIZED ('
          'SELECT k, MIN(src) AS owner FROM r GROUP BY k '
          'HAVING MIN(src) <> MAX(src) '
          'AND COALESCE(MIN(tmdb) <> MAX(tmdb), 0) = 0) '
          'SELECT $columns FROM r LEFT JOIN d ON d.k = r.k '
          'WHERE d.k IS NULL OR r.src = d.owner',
      args,
    );
  }

  static String _orderBy(CatalogQuery q) {
    if (q.scope.type == CatalogScopeType.myList) {
      return 'so IS NULL, so, at DESC, src, rid';
    }
    if (q.scope.isPersonal) return 'at DESC, src, rid';
    if (q.provisional) return 'src, rid';
    return switch (q.effectiveSort) {
      CatalogSort.name => 'name, src, rid',
      CatalogSort.added => 'added DESC, name, src, rid',
      CatalogSort.year => 'year DESC, name, src, rid',
      CatalogSort.rating => 'rating DESC, name, src, rid',
      CatalogSort.provider => 'src, rid',
    };
  }

  Future<void> _ensure(CatalogQuery q) async {
    if (_closed || _built == q.key) return;
    _built = null;
    final (works, args) = _works(q);
    await _db.transaction(() async {
      await _db.customStatement('DROP TABLE IF EXISTS temp.$_table');
      await _db.customStatement('CREATE TEMP TABLE $_table '
          '(pos INTEGER PRIMARY KEY, src INTEGER, id TEXT, name TEXT)');
      await _db.customUpdate(
        'INSERT INTO temp.$_table (src, id, name) '
        'SELECT src, id, name FROM ($works) ORDER BY ${_orderBy(q)}',
        variables: args,
      );
    });
    _built = q.key;
  }

  @override
  Future<void> prepare(CatalogQuery q) => _alone(() => _ensure(q));

  @override
  void invalidate() => _built = null;

  @override
  Future<void> dispose() => _alone(() async {
        _built = null;
        // Una página pedida antes de cerrar no debe volver a crear la tabla.
        _closed = true;
        await _db.customStatement('DROP TABLE IF EXISTS temp.$_table');
      });

  @override
  Future<int> count(CatalogQuery q) => _alone(() async {
        final (sql, args) = _built == q.key
            ? ('SELECT COUNT(*) AS n FROM temp.$_table', <Variable>[])
            : ('SELECT COUNT(*) AS n FROM (${_works(q).$1})', _works(q).$2);
        final row = await _db.customSelect(sql, variables: args).getSingle();
        return row.read<int>('n');
      });

  @override
  Future<List<CatalogEntry>> page(CatalogQuery q,
      {required int offset, required int limit}) async {
    final rows = await _alone(() async {
      await _ensure(q);
      if (_closed) return const <QueryRow>[];
      return _db.customSelect(
        'SELECT src, id, name FROM temp.$_table '
        'WHERE pos > ? AND pos <= ? ORDER BY pos',
        variables: [Variable.withInt(offset), Variable.withInt(offset + limit)],
      ).get();
    });
    final ids = [for (final _ in sources) <String>[]];
    for (final r in rows) {
      ids[r.read<int>('src')].add(r.read<String>('id'));
    }
    final found = [
      for (final (i, s) in sources.indexed) await s.entriesById(ids[i]),
    ];
    return [
      for (final r in rows)
        found[r.read<int>('src')][r.read<String>('id')] ??
            // Desapareció desde que se preparó la tabla; al abrirlo se avisa.
            CatalogEntry(
              playlist: sources[r.read<int>('src')].playlist,
              id: r.read<String>('id'),
              rawName: r.readNullable<String>('name') ?? '',
              title: r.readNullable<String>('name') ?? '',
              image: '',
            ),
    ];
  }

  @override
  Future<List<CatalogLetter>> letters(CatalogQuery q) => _alone(() async {
        final (from, args) = _built == q.key
            ? ('temp.$_table', <Variable>[])
            : ('(${_works(q).$1})', _works(q).$2);
        return CatalogRepository.lettersOf(await _db
            .customSelect(
              "SELECT substr(COALESCE(name, ''), 1, 1) AS c, COUNT(*) AS n "
              'FROM $from GROUP BY c ORDER BY c',
              variables: args,
            )
            .get());
      });

  @override
  Future<int?> indexOf(CatalogQuery q, String key) => _alone(() async {
        await _ensure(q);
        if (_closed) return null;
        for (final (i, s) in sources.indexed) {
          final prefix = '${s.playlist.id}|';
          if (!key.startsWith(prefix)) continue;
          final row = await _db.customSelect(
            'SELECT pos FROM temp.$_table WHERE src = ? AND id = ? LIMIT 1',
            variables: [
              Variable.withInt(i),
              Variable.withString(key.substring(prefix.length)),
            ],
          ).getSingleOrNull();
          if (row != null) return row.read<int>('pos') - 1;
        }
        return null;
      });

  /// Las categorías son de cada proveedor: mezcladas no significan nada. Para
  /// verlas se elige su fuente.
  @override
  Future<List<CatalogCategory>> categories(Set<String> excluded) async =>
      const [];

  @override
  Future<CatalogFacets> facets(Set<String> excluded) async {
    final genres = <String, String>{};
    final decades = <int>{};
    for (final s in sources) {
      final f = await s.facets(excluded);
      f.genres.forEach((k, v) => genres.putIfAbsent(k, () => v));
      decades.addAll(f.decades);
    }
    return CatalogFacets(
      genres: genres,
      decades: decades.toList()..sort((a, b) => b.compareTo(a)),
    );
  }
}
