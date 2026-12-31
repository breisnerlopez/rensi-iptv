import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:rensi_iptv/utils/provider_title.dart';
import 'package:rensi_iptv/a11y/active_localizations.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/repositories/prefs/vivo_prefs.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:rensi_iptv/services/live/live_favorites.dart';
import 'package:rensi_iptv/services/live/live_recents.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/live/live_rules.dart';
import 'package:rensi_iptv/services/live/m3u_catchup.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';

enum LiveGroupKind { favorites, recents, all, category, search }

/// Un grupo de canales: automático (Favoritos, Recientes, Todos), una categoría
/// del proveedor o el resultado de un filtro.
class LiveGroup {
  const LiveGroup({
    required this.kind,
    required this.id,
    required this.count,
    this.name = '',
    this.locked = false,
    this.ids,
    this.playlist,
    this.categoryId,
    this.pinned = false,
  });

  final LiveGroupKind kind;

  /// Estable entre recargas: sirve de clave y de memoria.
  final String id;

  /// Nombre del proveedor; vacío en los automáticos (los rotula la pantalla).
  final String name;
  final int count;

  /// Categoría con control parental y sesión sin desbloquear.
  final bool locked;

  /// Lista explícita (favoritos, recientes, filtro). Null = consulta paginada.
  final List<String>? ids;

  /// Lista a la que pertenece, cuando se enseñan todas; null en los grupos que
  /// mezclan varias y cuando solo hay una.
  final Playlist? playlist;

  /// Solo en las categorías del proveedor.
  final String? categoryId;

  /// Fijado arriba por el usuario.
  final bool pinned;
}

/// Lee los canales de una lista de la base de datos POR PÁGINAS.
///
/// Sustituye al catálogo recortado que cargaba el controlador del Inicio (13
/// canales por categoría en Xtream, 10 en M3U): aquí no hay tope, y tampoco se
/// carga la lista entera — una pantalla de 8 filas pide páginas de [pageSize].
class LiveChannelSource {
  LiveChannelSource(this.playlist, {AppDatabase? database})
      : _db = database ?? getIt<AppDatabase>();

  final Playlist playlist;
  final AppDatabase _db;

  static const int pageSize = 100;

  bool get _xtream => playlist.type == PlaylistType.xtream;

  Set<String> _hidden = const {};
  Set<String> _locked = const {};
  LiveRules _rules = const LiveRules();

  /// Orden elegido por el usuario: los `rowid` de cada grupo, ya ordenados. Son
  /// 8 bytes por canal; las filas se siguen leyendo por páginas.
  final Map<String, Future<List<int>>> _sorted = {};

  /// Índice del filtro y con qué se hizo: solo se rehace si cambia el catálogo o
  /// lo oculto, no con cada favorito o canal visto.
  Future<List<_IndexEntry>>? _index;
  Object? _indexOf;

  static int _catalogue = 0;
  static StreamSubscription<dynamic>? _catalogueSub;

  /// Categorías que no deben asomar en los grupos mezclados.
  Set<String> get _excluded =>
      ParentalService.instance.isUnlocked ? _hidden : {..._hidden, ..._locked};

  /// Los grupos, con su recuento real. Vuelve a leer ajustes y base de datos.
  Future<List<LiveGroup>> groups() async {
    _sorted.clear();
    _rules = await LiveRules.load(playlist.id);
    _hidden = (await UserPreferences.getHiddenCategories()).toSet();
    _locked = (await UserPreferences.getLockedCategories()).toSet();
    final unlocked = ParentalService.instance.isUnlocked;

    final counts = await _countByCategory();
    _keepIndexIfSame(counts);
    final categories = await (_db.select(_db.categories)
          ..where((c) =>
              c.playlistId.equals(playlist.id) & c.type.equals('live'))
          ..orderBy([(_) => _rowOrder]))
        .get();

    final excluded = _excluded;
    var total = 0;
    counts.forEach((category, n) {
      if (!excluded.contains(category)) total += n;
    });

    final favorites =
        await _existing(await LiveFavorites(_db, playlist).ids());
    final recents = await _existing(await _recentIds());

    final shown = [
      for (final c in _arranged(categories))
        if (!_hidden.contains(c.categoryId) && (counts[c.categoryId] ?? 0) > 0)
          c,
    ];
    final labels = groupLabels([for (final c in shown) c.categoryName]);

    return [
      LiveGroup(
        kind: LiveGroupKind.favorites,
        id: 'favorites',
        count: favorites.length,
        ids: favorites,
      ),
      if (recents.isNotEmpty)
        LiveGroup(
          kind: LiveGroupKind.recents,
          id: 'recents',
          count: recents.length,
          ids: recents,
        ),
      LiveGroup(kind: LiveGroupKind.all, id: 'all', count: total),
      for (final (i, c) in shown.indexed)
        LiveGroup(
          kind: LiveGroupKind.category,
          id: 'c:${c.categoryId}',
          categoryId: c.categoryId,
          name: labels[i],
          count: counts[c.categoryId]!,
          locked: !unlocked && _locked.contains(c.categoryId),
          pinned: _rules.pinned.contains(c.categoryId),
        ),
    ];
  }

  /// Fijadas primero; las demás, en el orden elegido.
  List<CategoriesData> _arranged(List<CategoriesData> all) {
    final rest = [
      for (final c in all)
        if (!_rules.pinned.contains(c.categoryId)) c,
    ];
    if (_rules.groupOrder == LiveGroupOrder.name) {
      final names = {
        for (final c in rest) c: foldForSearch(cleanGroupName(c.categoryName)),
      };
      rest.sort((a, b) => names[a]!.compareTo(names[b]!));
    }
    return [
      for (final id in _rules.pinned) ...all.where((c) => c.categoryId == id),
      ...rest,
    ];
  }

  void _keepIndexIfSame(Map<String?, int> counts) {
    _catalogueSub ??=
        EventBus().on<dynamic>('catalogue_changed').listen((_) => _catalogue++);
    final now = jsonEncode([
      _catalogue,
      for (final e in counts.entries) [e.key, e.value],
      ..._rules.hidden,
    ]);
    if (now == _indexOf) return;
    _indexOf = now;
    _index = null;
    _allRows = null;
    _positions.clear();
  }

  LiveRules rulesOf(ContentItem item) => _rules;

  /// Lista de la que sale [item].
  Playlist playlistOf(ContentItem item) => playlist;

  /// Identidad de [item] dentro de los grupos ([LiveGroup.ids]).
  String idOf(ContentItem item) => LiveFavorites.idOf(item);

  /// Pone o quita un favorito. Devuelve cómo queda.
  Future<bool> toggleFavorite(ContentItem item) =>
      LiveFavorites(_db, playlistOf(item)).toggle(item);

  /// EL número de un canal en toda la app (lista, guía, zapeo, rótulo): el del
  /// proveedor y, si no trae, su puesto en la lista completa tal como llegó. No
  /// depende del grupo, del orden elegido ni de lo oculto. Igual en
  /// `EpgChannels`. Null si aún no se ha leído con [page].
  int? numberOf(ContentItem item) =>
      _provided(item) ?? _positions[idOf(item)];

  final Map<String, int> _positions = {};

  /// `rowid` de TODOS los canales de la lista: con él, el puesto de cualquiera
  /// sale por bisección. Solo se carga si hay canales sin número.
  Future<List<int>>? _allRows;

  Future<List<int>> _loadAllRows() async {
    final out = <int>[];
    const step = 5000;
    while (true) {
      final rows = await (_db.selectOnly(_table)
            ..addColumns([_rowId])
            ..where(_whole & _rowId.isBiggerThanValue(out.lastOrNull ?? -1))
            ..orderBy([_rowOrder])
            ..limit(step))
          .get();
      for (final r in rows) {
        out.add(r.read(_rowId)!);
      }
      if (rows.length < step) return out;
      await Future<void>.delayed(Duration.zero);
    }
  }

  Expression<bool> get _whole => _xtream
      ? _db.liveStreams.playlistId.equals(playlist.id)
      : _isLiveM3u(_db.m3uItems);

  Expression<String> get _idColumn =>
      _xtream ? _db.liveStreams.streamId : _db.m3uItems.id;

  /// Primer puesto de [rows] con un `rowid` de al menos [row].
  static int _lowerBound(List<int> rows, int row) {
    var lo = 0, hi = rows.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      rows[mid] < row ? lo = mid + 1 : hi = mid;
    }
    return lo;
  }

  /// Número de cada uno de [ids].
  Future<Map<String, int>> numbersOf(List<String> ids) async {
    final out = <String, int>{};
    final unnumbered = <String, int>{};
    for (final chunk in _chunks(ids)) {
      final rows = await (_db.selectOnly(_table)
            ..addColumns([_idColumn, _number, _rowId])
            ..where(_whole & _idColumn.isIn(chunk)))
          .get();
      for (final r in rows) {
        final id = r.read(_idColumn)!, n = r.read(_number);
        n == null ? unnumbered[id] = r.read(_rowId)! : out[id] = n;
      }
    }
    if (unnumbered.isNotEmpty) {
      final all = await (_allRows ??= _loadAllRows());
      unnumbered.forEach((id, row) => out[id] = _lowerBound(all, row) + 1);
    }
    return out;
  }

  Future<List<ContentItem>> _numbered(List<ContentItem> items) async {
    final missing = [
      for (final i in items)
        if (_provided(i) == null && !_positions.containsKey(idOf(i))) idOf(i),
    ];
    if (missing.isNotEmpty) _positions.addAll(await numbersOf(missing));
    return items;
  }

  /// Número del proveedor: el de Xtream o el `tvg-chno` de M3U. Null si no hay.
  static int? _provided(ContentItem item) =>
      item.liveStream?.number ?? M3uCatchup.numberOf(item.m3uItem?.tvgRec);

  Expression<int> get _number => _xtream
      // Algunos paneles mandan 0: es no tener número.
      ? const CustomExpression<int>('nullif(num, 0)')
      : const CustomExpression<int>(M3uCatchup.numberSql);

  /// ¿La lista numera sus canales?
  Future<bool> hasNumbers() async {
    final table = _table;
    final row = await (_db.selectOnly(table)
          ..addColumns([_rowId])
          ..where(_in(const LiveGroup(
                  kind: LiveGroupKind.all, id: 'all', count: 0)) &
              _number.isNotNull())
          ..limit(1))
        .getSingleOrNull();
    return row != null;
  }

  ResultSetImplementation<HasResultSet, dynamic> get _table =>
      _xtream ? _db.liveStreams : _db.m3uItems;

  bool get _byProvider => _rules.channelOrder == LiveChannelOrder.provider;

  Expression<bool> _in(LiveGroup group) => _xtream
      ? _inXtream(_db.liveStreams, group.categoryId)
      : _inM3u(_db.m3uItems, group.categoryId);

  Future<List<int>> _sortedRows(LiveGroup group) =>
      _sorted[group.id] ??= _sortRows(group);

  /// Lo ordena SQLite en su isolate: con 30.000 canales no se nota en el foco.
  Future<List<int>> _sortRows(LiveGroup group) async {
    final ResultSetImplementation<HasResultSet, dynamic> table =
        _xtream ? _db.liveStreams : _db.m3uItems;
    final rows = await (_db.selectOnly(table)
          ..addColumns([_rowId])
          ..where(_in(group))
          ..orderBy([
            if (_rules.channelOrder == LiveChannelOrder.name)
              OrderingTerm(expression: _nameKey)
            else
              OrderingTerm(expression: _number, nulls: NullsOrder.last),
            _rowOrder,
          ]))
        .get();
    return [for (final r in rows) r.read(_rowId)!];
  }

  /// Nombre en minúsculas y sin tildes: el orden de SQLite pondría la «Á»
  /// detrás de la «z».
  static final Expression<String> _nameKey = CustomExpression<String>(() {
    var sql = "coalesce(name, '')";
    const folds = {
      'a': 'áàäâãÁÀÄÂÃ', 'e': 'éèëêÉÈËÊ', 'i': 'íìïîÍÌÏÎ', //
      'o': 'óòöôõÓÒÖÔÕ', 'u': 'úùüûÚÙÜÛ', 'n~': 'ñÑ', 'c': 'çÇ',
    };
    folds.forEach((plain, accented) {
      for (final ch in accented.split('')) {
        sql = "replace($sql, '$ch', '$plain')";
      }
    });
    return 'lower($sql)';
  }());

  /// Canales [offset], [offset]+1… de [group], en su orden.
  Future<List<ContentItem>> page(LiveGroup group, int offset,
          {int limit = pageSize}) async =>
      _numbered(await _page(group, offset, limit));

  Future<List<ContentItem>> _page(
      LiveGroup group, int offset, int limit) async {
    final ids = group.ids;
    if (ids != null) {
      return _byIds(ids.skip(offset).take(limit).toList());
    }
    if (!_byProvider) {
      final rows = await _sortedRows(group);
      return _byRowIds(rows.skip(offset).take(limit).toList());
    }
    final category = group.categoryId;
    if (_xtream) {
      final rows = await (_db.select(_db.liveStreams)
            ..where((c) => _inXtream(c, category))
            ..orderBy([(_) => _rowOrder])
            ..limit(limit, offset: offset))
          .get();
      return _bake(() => [for (final r in rows) _xtreamItem(r)]);
    }
    final rows = await (_db.select(_db.m3uItems)
          ..where((c) => _inM3u(c, category))
          ..orderBy([(_) => _rowOrder])
          ..limit(limit, offset: offset))
        .get();
    return _bake(() => [for (final r in rows) _m3uItem(r)]);
  }

  Expression<bool> _inXtream($LiveStreamsTable c, String? category) =>
      c.playlistId.equals(playlist.id) &
      _shown(c.streamId) &
      (category != null
          ? c.categoryId.equals(category)
          : c.categoryId.isNotIn(_excluded));

  Expression<bool> _inM3u($M3uItemsTable c, String? category) =>
      _isLiveM3u(c) &
      _shown(_m3uKey) &
      (category != null
          ? c.categoryId.equals(category)
          : c.categoryId.isNull() | c.categoryId.isNotIn(_excluded));

  static const Expression<int> _rowId = CustomExpression<int>('rowid');

  /// `EpgChannelRef.m3uKey`, en SQL.
  static const Expression<String> _m3uKey = CustomExpression<String>(
      "coalesce(tvg_id, '') || '|' || coalesce(name, '')",
      precedence: Precedence.stringConcatenation);

  Expression<bool> _shown(Expression<String> key) => _rules.hidden.isEmpty
      ? const Constant(true)
      : _InJson(key, _rules.hidden).not();

  /// Posición en [group] del canal [id], o null si no está.
  Future<int?> indexOfId(LiveGroup group, String id) async {
    final ids = group.ids;
    if (ids != null) {
      final i = ids.indexOf(id);
      return i < 0 ? null : i;
    }
    return _xtream
        ? _rank(_db.liveStreams, group, _db.liveStreams.streamId.equals(id))
        : _rank(_db.m3uItems, group, _db.m3uItems.id.equals(id));
  }

  /// Posición a la que lleva escribir [number]: el canal con ese número (ver
  /// [numberOf]); si no está en el grupo, el siguiente que sí. Null si se pasa
  /// del final.
  Future<int?> indexOfNumber(LiveGroup group, int number) async {
    final ids = group.ids;
    if (ids != null) return nearest(ids, await numbersOf(ids), number);
    final table = _table;
    final field = _number;
    final here = _in(group);
    final next = await (_db.selectOnly(table)
          ..addColumns([field])
          ..where(here & field.isBiggerOrEqualValue(number))
          ..orderBy([OrderingTerm.asc(field)])
          ..limit(1))
        .getSingleOrNull();
    final provided = next?.read(field);
    if (provided != number && await _hasUnnumbered(here)) {
      final all = await (_allRows ??= _loadAllRows());
      final from = number < 1 ? 1 : number;
      final row = from > all.length
          ? null
          : await (_db.selectOnly(table)
                ..addColumns([_rowId])
                ..where(here &
                    field.isNull() &
                    _rowId.isBiggerOrEqualValue(all[from - 1]))
                ..orderBy([_rowOrder])
                ..limit(1))
              .getSingleOrNull();
      final at = row?.read(_rowId);
      if (at != null &&
          (provided == null || _lowerBound(all, at) + 1 < provided)) {
        return _rank(table, group, _rowId.equals(at));
      }
    }
    return provided == null
        ? null
        : _rank(table, group, field.equals(provided));
  }

  Future<bool> _hasUnnumbered(Expression<bool> here) async =>
      await (_db.selectOnly(_table)
            ..addColumns([_rowId])
            ..where(here & _number.isNull())
            ..limit(1))
          .getSingleOrNull() !=
      null;

  /// De [ids], el puesto del que tiene [number] o el siguiente número que haya.
  static int? nearest(List<String> ids, Map<String, int> numbers, int number) {
    int? best;
    for (var i = 0; i < ids.length; i++) {
      final n = numbers[ids[i]];
      if (n == null || n < number) continue;
      if (best == null || n < numbers[ids[best]]!) best = i;
    }
    return best;
  }

  /// De [ids], los que siguen en la lista y se pueden enseñar, en su orden.
  Future<List<String>> visible(List<String> ids) => _existing(ids);

  /// Puesto en [group] de la primera fila que cumple [target].
  Future<int?> _rank<T extends HasResultSet, R>(ResultSetImplementation<T, R> table,
      LiveGroup group, Expression<bool> target) async {
    final here = _in(group);
    final row = await (_db.selectOnly(table)
          ..addColumns([_rowId])
          ..where(here & target)
          ..orderBy([_rowOrder])
          ..limit(1))
        .getSingleOrNull();
    final at = row?.read<int>(_rowId);
    if (at == null) return null;
    if (!_byProvider) {
      final i = (await _sortedRows(group)).indexOf(at);
      return i < 0 ? null : i;
    }
    final n = countAll();
    final before = await (_db.selectOnly(table)
          ..addColumns([n])
          ..where(here & _rowId.isSmallerThanValue(at)))
        .getSingle();
    return before.read<int>(n) ?? 0;
  }

  /// Filtra por nombre en TODOS los canales, sin distinguir tildes ni
  /// mayúsculas. Solo guarda en memoria identificador y nombre plegado.
  Future<LiveGroup> search(String query) async {
    final words = foldForSearch(query).split(' ').where((w) => w.isNotEmpty);
    if (words.isEmpty) {
      return const LiveGroup(
          kind: LiveGroupKind.search, id: 'search:', count: 0, ids: []);
    }
    final loading = _index ??= _loadIndex();
    final List<_IndexEntry> index;
    try {
      index = await loading;
    } catch (_) {
      if (identical(_index, loading)) _index = null;
      rethrow;
    }
    final excluded = _excluded;
    final ids = [
      for (final e in index)
        if (!excluded.contains(e.category) &&
            words.every(e.folded.contains))
          e.id,
    ];
    return LiveGroup(
      kind: LiveGroupKind.search,
      id: 'search:${words.join(' ')}',
      count: ids.length,
      ids: ids,
    );
  }

  static const _accented = 'àáâãäåèéêëìíîïòóôõöùúûüñçý';
  static const _plain = 'aaaaaaeeeeiiiiooooouuuuncy';

  static final RegExp _separators = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

  static String foldForSearch(String input) {
    final lower = input.toLowerCase();
    final out = StringBuffer();
    var plain = true; // solo a-z y 0-9: no hace falta la expresión regular
    for (final c in lower.codeUnits) {
      if ((c >= 0x61 && c <= 0x7a) || (c >= 0x30 && c <= 0x39)) {
        out.writeCharCode(c);
        continue;
      }
      if (c < 0x80) {
        out.writeCharCode(0x20);
        continue;
      }
      final at = _accented.indexOf(String.fromCharCode(c));
      if (at < 0) plain = false;
      at >= 0 ? out.write(_plain[at]) : out.writeCharCode(c);
    }
    return (plain
            ? out.toString().replaceAll(_spaces, ' ')
            : out.toString().replaceAll(_separators, ' '))
        .trim();
  }

  static final RegExp _spaces = RegExp(' +');

  // --- Consultas ------------------------------------------------------------

  /// Orden de inserción = orden en que lo manda el proveedor.
  static final OrderingTerm _rowOrder =
      OrderingTerm(expression: const CustomExpression<int>('rowid'));

  Expression<bool> _isLiveM3u($M3uItemsTable t) =>
      t.playlistId.equals(playlist.id) &
      t.contentType.equals(ContentType.liveStream.index);

  Future<Map<String?, int>> _countByCategory() async {
    final n = countAll();
    if (_xtream) {
      final t = _db.liveStreams;
      final rows = await (_db.selectOnly(t)
            ..addColumns([t.categoryId, n])
            ..where(t.playlistId.equals(playlist.id) & _shown(t.streamId))
            ..groupBy([t.categoryId]))
          .get();
      return {for (final r in rows) r.read(t.categoryId): r.read(n) ?? 0};
    }
    final t = _db.m3uItems;
    final rows = await (_db.selectOnly(t)
          ..addColumns([t.categoryId, n])
          ..where(_isLiveM3u(t) & _shown(_m3uKey))
          ..groupBy([t.categoryId]))
        .get();
    return {for (final r in rows) r.read(t.categoryId): r.read(n) ?? 0};
  }

  /// Canales que se pliegan de una vez: poco más de un fotograma en una TV.
  static const int _indexPage = 500;

  /// Por tandas, soltando el hilo de la interfaz entre una y otra: de una vez,
  /// 30.000 canales la paraban medio segundo en un servidor.
  Future<List<_IndexEntry>> _loadIndex() async {
    final table = _table;
    final id = _xtream ? _db.liveStreams.streamId : _db.m3uItems.id;
    final name = _xtream ? _db.liveStreams.name : _db.m3uItems.name;
    final category =
        _xtream ? _db.liveStreams.categoryId : _db.m3uItems.categoryId;
    final here = _xtream
        ? _db.liveStreams.playlistId.equals(playlist.id) &
            _shown(_db.liveStreams.streamId)
        : _isLiveM3u(_db.m3uItems) & _shown(_m3uKey);
    final out = <_IndexEntry>[];
    var after = -1;
    while (true) {
      final rows = await (_db.selectOnly(table)
            ..addColumns([_rowId, id, name, category])
            ..where(here & _rowId.isBiggerThanValue(after))
            ..orderBy([_rowOrder])
            ..limit(_indexPage))
          .get();
      for (final r in rows) {
        out.add(_IndexEntry(r.read<String>(id)!,
            foldForSearch(r.read<String>(name) ?? ''), r.read<String>(category)));
      }
      if (rows.length < _indexPage) return out;
      after = rows.last.read(_rowId)!;
      await Future<void>.delayed(Duration.zero);
    }
  }

  /// Los vistos de verdad ([LiveRecents]); si aún no hay ninguno (versión
  /// anterior, copia restaurada), lo que diga el historial.
  Future<List<String>> _recentIds() async {
    final max = await liveRecentsCount.read();
    final keys = await LiveRecents.read(playlist.id);
    if (keys != null) return _idsOfKeys(keys);
    final rows = await (_db.select(_db.watchHistories)
          ..where((h) =>
              h.playlistId.equals(playlist.id) &
              h.contentType.equalsValue(ContentType.liveStream))
          ..orderBy([(h) => OrderingTerm.desc(h.lastWatched)])
          ..limit(max))
        .get();
    return [for (final h in rows) h.streamId];
  }

  /// Ids actuales de los canales con esas claves estables, en su orden.
  Future<List<String>> _idsOfKeys(List<String> keys) async {
    if (_xtream || keys.isEmpty) return keys;
    final t = _db.m3uItems;
    final rows = await (_db.selectOnly(t)
          ..addColumns([t.id, t.tvgId, t.name])
          ..where(_isLiveM3u(t) & _InJson(_m3uKey, keys)))
        .get();
    final byKey = <String, String>{};
    for (final r in rows) {
      byKey.putIfAbsent(
          EpgChannelRef.m3uKey(r.read(t.tvgId), r.read(t.name)),
          () => r.read(t.id)!);
    }
    return [
      for (final k in keys)
        if (byKey[k] != null) byKey[k]!,
    ];
  }

  /// Los canales ocultos a mano, para poder volver a enseñarlos. Los que ya no
  /// están en la lista no salen.
  Future<List<ContentItem>> hiddenChannels() async {
    final rules = await LiveRules.load(playlist.id);
    if (rules.hidden.isEmpty) return const [];
    if (_xtream) return _byIds(rules.hidden.toList());
    final t = _db.m3uItems;
    final rows = await (_db.select(t)
          ..where((_) => _isLiveM3u(t) & _InJson(_m3uKey, rules.hidden))
          ..orderBy([(_) => _rowOrder]))
        .get();
    return _bake(() => [for (final r in rows) _m3uItem(r)]);
  }

  Future<List<String>> _existing(List<String> ids) async {
    if (ids.isEmpty) return const [];
    final excluded = _excluded;
    final known = <String>{};
    for (final chunk in _chunks(ids)) {
      if (_xtream) {
        final t = _db.liveStreams;
        final rows = await (_db.selectOnly(t)
              ..addColumns([t.streamId, t.categoryId])
              ..where(t.playlistId.equals(playlist.id) &
                  t.streamId.isIn(chunk) &
                  _shown(t.streamId)))
            .get();
        for (final r in rows) {
          if (!excluded.contains(r.read(t.categoryId))) {
            known.add(r.read(t.streamId)!);
          }
        }
      } else {
        final t = _db.m3uItems;
        final rows = await (_db.selectOnly(t)
              ..addColumns([t.id, t.categoryId])
              ..where(t.playlistId.equals(playlist.id) &
                  t.id.isIn(chunk) &
                  _shown(_m3uKey)))
            .get();
        for (final r in rows) {
          if (!excluded.contains(r.read(t.categoryId))) known.add(r.read(t.id)!);
        }
      }
    }
    return [
      for (final id in {...ids})
        if (known.contains(id)) id,
    ];
  }

  Future<List<ContentItem>> _byIds(List<String> ids) async {
    if (ids.isEmpty) return const [];
    final byId = <String, ContentItem>{};
    for (final chunk in _chunks(ids)) {
      if (_xtream) {
        final rows = await (_db.select(_db.liveStreams)
              ..where((c) =>
                  c.playlistId.equals(playlist.id) & c.streamId.isIn(chunk)))
            .get();
        _bake(() {
          for (final r in rows) {
            byId[r.streamId] = _xtreamItem(r);
          }
        });
      } else {
        final rows = await (_db.select(_db.m3uItems)
              ..where(
                  (c) => c.playlistId.equals(playlist.id) & c.id.isIn(chunk)))
            .get();
        _bake(() {
          for (final r in rows) {
            byId[r.id] = _m3uItem(r);
          }
        });
      }
    }
    return [
      for (final id in ids)
        if (byId[id] != null) byId[id]!,
    ];
  }

  Future<List<ContentItem>> _byRowIds(List<int> rows) async {
    if (rows.isEmpty) return const [];
    final found = await _db.customSelect(
      _xtream
          ? 'SELECT rowid AS r, stream_id AS k FROM live_streams '
              'WHERE rowid IN (${rows.join(',')})'
          : 'SELECT rowid AS r, id AS k FROM m3u_items '
              'WHERE rowid IN (${rows.join(',')})',
    ).get();
    final keys = {for (final r in found) r.read<int>('r'): r.read<String>('k')};
    return _byIds([
      for (final r in rows)
        if (keys[r] != null) keys[r]!,
    ]);
  }

  /// La dirección de un canal se calcula al construirlo con las credenciales de
  /// la lista ACTIVA. Para los de otra lista se cambia y se repone en el mismo
  /// tick, sin ninguna espera en medio (ver `FavoritesRepository`).
  T _bake<T>(T Function() build) {
    final active = AppState.currentPlaylist;
    if (active?.id == playlist.id) return build();
    AppState.currentPlaylist = playlist;
    try {
      return build();
    } finally {
      AppState.currentPlaylist = active;
    }
  }

  /// SQLite admite 999 parámetros por consulta en Android antiguos.
  static Iterable<List<String>> _chunks(List<String> ids) sync* {
    for (var i = 0; i < ids.length; i += 500) {
      yield ids.sublist(i, i + 500 > ids.length ? ids.length : i + 500);
    }
  }

  static ContentItem _xtreamItem(LiveStreamsData row) {
    final s = LiveStream.fromDriftLiveStream(row);
    return ContentItem(
        s.streamId, s.name, s.streamIcon, ContentType.liveStream,
        liveStream: s);
  }

  static ContentItem _m3uItem(M3uItemData row) {
    final it = M3uItem.fromData(row);
    return ContentItem(
        it.url,
        it.name ?? activeLocalizations().acc_no_name,
        it.tvgLogo ?? '',
        ContentType.liveStream,
        m3uItem: it);
  }
}

class _IndexEntry {
  const _IndexEntry(this.id, this.folded, this.category);
  final String id;
  final String folded;
  final String? category;
}

/// `[value] IN (…)` con cualquier número de valores en un solo parámetro.
class _InJson extends Expression<bool> {
  _InJson(this.value, Iterable<String> values)
      : _json = jsonEncode(values.toList());

  final Expression<String> value;
  final String _json;

  @override
  Precedence get precedence => Precedence.comparisonEq;

  @override
  void writeInto(GenerationContext context) {
    context.buffer.write('(');
    value.writeInto(context);
    context.buffer.write(') IN (SELECT value FROM json_each(');
    Variable.withString(_json).writeInto(context);
    context.buffer.write('))');
  }
}
