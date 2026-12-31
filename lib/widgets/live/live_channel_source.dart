import 'package:drift/drift.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';

enum LiveGroupKind { favorites, recents, all, category, search }

/// Un grupo de canales: automático (Favoritos, Recientes, Todos), una categoría
/// del proveedor o el resultado de un filtro.
class LiveGroup {
  const LiveGroup._({
    required this.kind,
    required this.id,
    required this.count,
    this.name = '',
    this.locked = false,
    this.ids,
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
  static const int maxRecents = 20;

  bool get _xtream => playlist.type == PlaylistType.xtream;

  Set<String> _hidden = const {};
  Set<String> _locked = const {};
  List<_IndexEntry>? _index;

  /// Categorías que no deben asomar en los grupos mezclados.
  Set<String> get _excluded =>
      ParentalService.instance.isUnlocked ? _hidden : {..._hidden, ..._locked};

  /// Los grupos, con su recuento real. Vuelve a leer ajustes y base de datos.
  Future<List<LiveGroup>> groups() async {
    _index = null;
    _hidden = (await UserPreferences.getHiddenCategories()).toSet();
    _locked = (await UserPreferences.getLockedCategories()).toSet();
    final unlocked = ParentalService.instance.isUnlocked;

    final counts = await _countByCategory();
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

    final favorites = await _existing(await _favoriteIds());
    final recents = await _existing(await _recentIds());

    return [
      LiveGroup._(
        kind: LiveGroupKind.favorites,
        id: 'favorites',
        count: favorites.length,
        ids: favorites,
      ),
      if (recents.isNotEmpty)
        LiveGroup._(
          kind: LiveGroupKind.recents,
          id: 'recents',
          count: recents.length,
          ids: recents,
        ),
      LiveGroup._(kind: LiveGroupKind.all, id: 'all', count: total),
      for (final c in categories)
        if (!_hidden.contains(c.categoryId) && (counts[c.categoryId] ?? 0) > 0)
          LiveGroup._(
            kind: LiveGroupKind.category,
            id: 'c:${c.categoryId}',
            name: c.categoryName,
            count: counts[c.categoryId]!,
            locked: !unlocked && _locked.contains(c.categoryId),
          ),
    ];
  }

  /// Canales [offset], [offset]+1… de [group], en el orden del proveedor.
  Future<List<ContentItem>> page(LiveGroup group, int offset,
      {int limit = pageSize}) async {
    final ids = group.ids;
    if (ids != null) {
      return _byIds(ids.skip(offset).take(limit).toList());
    }
    final category =
        group.kind == LiveGroupKind.category ? group.id.substring(2) : null;
    if (_xtream) {
      final rows = await (_db.select(_db.liveStreams)
            ..where((c) => _inXtream(c, category))
            ..orderBy([(_) => _rowOrder])
            ..limit(limit, offset: offset))
          .get();
      return [for (final r in rows) _xtreamItem(r)];
    }
    final rows = await (_db.select(_db.m3uItems)
          ..where((c) => _inM3u(c, category))
          ..orderBy([(_) => _rowOrder])
          ..limit(limit, offset: offset))
        .get();
    return [for (final r in rows) _m3uItem(r)];
  }

  Expression<bool> _inXtream($LiveStreamsTable c, String? category) =>
      c.playlistId.equals(playlist.id) &
      (category != null
          ? c.categoryId.equals(category)
          : c.categoryId.isNotIn(_excluded));

  Expression<bool> _inM3u($M3uItemsTable c, String? category) =>
      _isLiveM3u(c) &
      (category != null
          ? c.categoryId.equals(category)
          : c.categoryId.isNull() | c.categoryId.isNotIn(_excluded));

  static const Expression<int> _rowId = CustomExpression<int>('rowid');

  /// Posición en [group] del canal [id], o null si no está.
  Future<int?> indexOfId(LiveGroup group, String id) async {
    final ids = group.ids;
    if (ids != null) {
      final i = ids.indexOf(id);
      return i < 0 ? null : i;
    }
    final category =
        group.kind == LiveGroupKind.category ? group.id.substring(2) : null;
    if (_xtream) {
      final t = _db.liveStreams;
      return _rank(t, _inXtream(t, category), t.streamId.equals(id));
    }
    final t = _db.m3uItems;
    return _rank(t, _inM3u(t, category), t.id.equals(id));
  }

  /// Posición a la que lleva escribir [number]: el canal con ese número del
  /// proveedor; si no existe, el siguiente que lo tenga; y si la lista no trae
  /// números, el que ocupa ese puesto. Null si se pasa del final.
  Future<int?> indexOfNumber(LiveGroup group, int number) async {
    if (_xtream) {
      final t = _db.liveStreams;
      final ids = group.ids;
      if (ids != null) {
        final numbers = <String, int>{};
        for (final chunk in _chunks(ids)) {
          final rows = await (_db.selectOnly(t)
                ..addColumns([t.streamId, t.channelNumber])
                ..where(t.playlistId.equals(playlist.id) &
                    t.streamId.isIn(chunk) &
                    t.channelNumber.isNotNull()))
              .get();
          for (final r in rows) {
            numbers[r.read(t.streamId)!] = r.read(t.channelNumber)!;
          }
        }
        if (numbers.isNotEmpty) {
          int? best;
          for (var i = 0; i < ids.length; i++) {
            final n = numbers[ids[i]];
            if (n == null || n < number) continue;
            if (best == null || n < numbers[ids[best]]!) best = i;
          }
          return best;
        }
      } else {
        final category =
            group.kind == LiveGroupKind.category ? group.id.substring(2) : null;
        final here = _inXtream(t, category);
        final next = await (_db.selectOnly(t)
              ..addColumns([t.channelNumber])
              ..where(here & t.channelNumber.isBiggerOrEqualValue(number))
              ..orderBy([OrderingTerm.asc(t.channelNumber)])
              ..limit(1))
            .getSingleOrNull();
        if (next != null) {
          return _rank(
              t, here, t.channelNumber.equals(next.read(t.channelNumber)!));
        }
        final any = await (_db.selectOnly(t)
              ..addColumns([t.channelNumber])
              ..where(here & t.channelNumber.isNotNull())
              ..limit(1))
            .getSingleOrNull();
        if (any != null) return null;
      }
    }
    return number >= 1 && number <= group.count ? number - 1 : null;
  }

  /// Cuántas filas de [here] van antes de la primera que cumple [target].
  Future<int?> _rank<T extends HasResultSet, R>(ResultSetImplementation<T, R> table,
      Expression<bool> here, Expression<bool> target) async {
    final row = await (_db.selectOnly(table)
          ..addColumns([_rowId])
          ..where(here & target)
          ..orderBy([_rowOrder])
          ..limit(1))
        .getSingleOrNull();
    final at = row?.read<int>(_rowId);
    if (at == null) return null;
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
      return const LiveGroup._(
          kind: LiveGroupKind.search, id: 'search:', count: 0, ids: []);
    }
    final index = _index ??= await _loadIndex();
    final excluded = _excluded;
    final ids = [
      for (final e in index)
        if (!excluded.contains(e.category) &&
            words.every(e.folded.contains))
          e.id,
    ];
    return LiveGroup._(
      kind: LiveGroupKind.search,
      id: 'search:${words.join(' ')}',
      count: ids.length,
      ids: ids,
    );
  }

  static const _accented = 'àáâãäåèéêëìíîïòóôõöùúûüñçý';
  static const _plain = 'aaaaaaeeeeiiiiooooouuuuncy';

  static String foldForSearch(String input) {
    final out = StringBuffer();
    for (final rune in input.toLowerCase().runes) {
      final ch = String.fromCharCode(rune);
      final at = _accented.indexOf(ch);
      out.write(at >= 0 ? _plain[at] : ch);
    }
    return out
        .toString()
        .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
        .trim();
  }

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
            ..where(t.playlistId.equals(playlist.id))
            ..groupBy([t.categoryId]))
          .get();
      return {for (final r in rows) r.read(t.categoryId): r.read(n) ?? 0};
    }
    final t = _db.m3uItems;
    final rows = await (_db.selectOnly(t)
          ..addColumns([t.categoryId, n])
          ..where(_isLiveM3u(t))
          ..groupBy([t.categoryId]))
        .get();
    return {for (final r in rows) r.read(t.categoryId): r.read(n) ?? 0};
  }

  Future<List<_IndexEntry>> _loadIndex() async {
    if (_xtream) {
      final t = _db.liveStreams;
      final rows = await (_db.selectOnly(t)
            ..addColumns([t.streamId, t.name, t.categoryId])
            ..where(t.playlistId.equals(playlist.id))
            ..orderBy([_rowOrder]))
          .get();
      return [
        for (final r in rows)
          _IndexEntry(r.read(t.streamId)!, foldForSearch(r.read(t.name) ?? ''),
              r.read(t.categoryId)),
      ];
    }
    final t = _db.m3uItems;
    final rows = await (_db.selectOnly(t)
          ..addColumns([t.id, t.name, t.categoryId])
          ..where(_isLiveM3u(t))
          ..orderBy([_rowOrder]))
        .get();
    return [
      for (final r in rows)
        _IndexEntry(r.read(t.id)!, foldForSearch(r.read(t.name) ?? ''),
            r.read(t.categoryId)),
    ];
  }

  Future<List<String>> _favoriteIds() async {
    final rows = await (_db.select(_db.favorites)
          ..where((f) =>
              f.playlistId.equals(playlist.id) &
              f.contentType.equals(ContentType.liveStream.index))
          ..orderBy([
            (f) => OrderingTerm(
                expression: f.sortOrder, nulls: NullsOrder.last),
            (f) => OrderingTerm.desc(f.createdAt),
          ]))
        .get();
    return [
      for (final f in rows) _xtream ? f.streamId : f.m3uItemId ?? f.streamId,
    ];
  }

  Future<List<String>> _recentIds() async {
    final rows = await (_db.select(_db.watchHistories)
          ..where((h) =>
              h.playlistId.equals(playlist.id) &
              h.contentType.equalsValue(ContentType.liveStream))
          ..orderBy([(h) => OrderingTerm.desc(h.lastWatched)])
          ..limit(maxRecents))
        .get();
    return [for (final h in rows) h.streamId];
  }

  /// De [ids], los que siguen en la lista y se pueden enseñar, en su orden.
  Future<List<String>> _existing(List<String> ids) async {
    if (ids.isEmpty) return const [];
    final excluded = _excluded;
    final known = <String>{};
    for (final chunk in _chunks(ids)) {
      if (_xtream) {
        final t = _db.liveStreams;
        final rows = await (_db.selectOnly(t)
              ..addColumns([t.streamId, t.categoryId])
              ..where(t.playlistId.equals(playlist.id) & t.streamId.isIn(chunk)))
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
              ..where(t.playlistId.equals(playlist.id) & t.id.isIn(chunk)))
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
        for (final r in rows) {
          byId[r.streamId] = _xtreamItem(r);
        }
      } else {
        final rows = await (_db.select(_db.m3uItems)
              ..where(
                  (c) => c.playlistId.equals(playlist.id) & c.id.isIn(chunk)))
            .get();
        for (final r in rows) {
          byId[r.id] = _m3uItem(r);
        }
      }
    }
    return [
      for (final id in ids)
        if (byId[id] != null) byId[id]!,
    ];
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
        it.url, it.name ?? '', it.tvgLogo ?? '', ContentType.liveStream,
        m3uItem: it);
  }
}

class _IndexEntry {
  const _IndexEntry(this.id, this.folded, this.category);
  final String id;
  final String folded;
  final String? category;
}
