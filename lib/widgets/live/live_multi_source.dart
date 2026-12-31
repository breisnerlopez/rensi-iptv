import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/prefs/vivo_prefs.dart';
import 'package:rensi_iptv/services/live/live_recents.dart';
import 'package:rensi_iptv/services/live/live_rules.dart';
import 'package:rensi_iptv/widgets/live/live_channel_source.dart';

/// «Todas las fuentes»: los canales de varias listas en una sola pantalla.
///
/// Favoritos, Recientes y el filtro mezclan todas; el resto de grupos son los de
/// cada lista, una detrás de otra. No copia nada: reparte cada consulta a la
/// [LiveChannelSource] de su lista.
class LiveMultiSource implements LiveChannelSource {
  LiveMultiSource(this.playlist, List<Playlist> playlists,
      {LiveChannelSource Function(Playlist)? create})
      : _children = {
          // La activa, primero.
          for (final p in [
            playlist,
            ...playlists.where((p) => p.id != playlist.id),
          ])
            p.id: (create ?? LiveChannelSource.new)(p),
        };

  @override
  final Playlist playlist;
  final Map<String, LiveChannelSource> _children;

  /// Los ids de dos listas pueden coincidir: aquí llevan delante la suya.
  static const String _separator = '\u0001';

  static String _join(String playlistId, String id) =>
      '$playlistId$_separator$id';

  static (String, String) _split(String id) {
    final at = id.indexOf(_separator);
    return at < 0
        ? ('', id)
        : (id.substring(0, at), id.substring(at + _separator.length));
  }

  static String _playlistId(ContentItem item) =>
      item.liveStream?.playlistId ?? item.m3uItem?.playlistId ?? '';

  LiveChannelSource _of(ContentItem item) =>
      _children[_playlistId(item)] ?? _children[playlist.id]!;

  @override
  Future<bool> hasNumbers() async {
    for (final child in _children.values) {
      if (await child.hasNumbers()) return true;
    }
    return false;
  }

  @override
  int? numberOf(ContentItem item) => _of(item).numberOf(item);

  Map<String, List<String>> _byPlaylist(List<String> ids) {
    final out = <String, List<String>>{};
    for (final id in ids) {
      final (p, own) = _split(id);
      if (_children.containsKey(p)) (out[p] ??= []).add(own);
    }
    return out;
  }

  @override
  Future<Map<String, int>> numbersOf(List<String> ids) async => {
        for (final MapEntry(key: p, value: own) in _byPlaylist(ids).entries)
          for (final e in (await _children[p]!.numbersOf(own)).entries)
            _join(p, e.key): e.value,
      };

  @override
  Future<List<String>> visible(List<String> ids) async {
    final ok = {
      for (final MapEntry(key: p, value: own) in _byPlaylist(ids).entries)
        for (final id in await _children[p]!.visible(own)) _join(p, id),
    };
    return [
      for (final id in ids)
        if (ok.contains(id)) id,
    ];
  }

  /// Id de grupo del canal [id] de la lista [playlistId].
  static String idIn(String playlistId, String id) => _join(playlistId, id);

  /// ¿Son estas mismas listas?
  bool covers(List<Playlist> playlists) {
    final now = {playlist.id, for (final p in playlists) p.id};
    return now.length == _children.length && now.containsAll(_children.keys);
  }

  @override
  Playlist playlistOf(ContentItem item) => _of(item).playlist;

  @override
  LiveRules rulesOf(ContentItem item) => _of(item).rulesOf(item);

  @override
  String idOf(ContentItem item) {
    final source = _of(item);
    return _join(source.playlist.id, source.idOf(item));
  }

  @override
  Future<bool> toggleFavorite(ContentItem item) =>
      _of(item).toggleFavorite(item);

  @override
  Future<List<ContentItem>> hiddenChannels() async => [
        for (final s in _children.values) ...await s.hiddenChannels(),
      ];

  @override
  Future<List<LiveGroup>> groups() async {
    final favorites = <String>[], recents = <String>[];
    final own = <LiveGroup>[];
    for (final MapEntry(key: id, value: source) in _children.entries) {
      for (final g in await source.groups()) {
        switch (g.kind) {
          case LiveGroupKind.favorites:
            favorites.addAll([for (final i in g.ids!) _join(id, i)]);
          case LiveGroupKind.recents:
            recents.addAll([for (final i in g.ids!) _join(id, i)]);
          case LiveGroupKind.all when g.count == 0:
            break; // Una lista sin canales no ocupa sitio.
          case _:
            own.add(LiveGroup(
              kind: g.kind,
              id: '$id/${g.id}',
              name: g.kind == LiveGroupKind.all ? source.playlist.name : g.name,
              count: g.count,
              locked: g.locked,
              categoryId: g.categoryId,
              pinned: g.pinned,
              playlist: source.playlist,
            ));
        }
      }
    }
    final ordered = await _byRecency(recents);
    return [
      LiveGroup(
          kind: LiveGroupKind.favorites,
          id: 'favorites',
          count: favorites.length,
          ids: favorites),
      if (ordered.isNotEmpty)
        LiveGroup(
            kind: LiveGroupKind.recents,
            id: 'recents',
            count: ordered.length,
            ids: ordered),
      ...own,
    ];
  }

  /// Los recientes de cada lista vienen ordenados; entre listas manda el
  /// registro común.
  Future<List<String>> _byRecency(List<String> ids) async {
    final max = await liveRecentsCount.read();
    final queues = <String, List<String>>{};
    for (final id in ids) {
      (queues[_split(id).$1] ??= []).add(id);
    }
    final out = <String>[];
    for (final (p, _) in await LiveRecents.readAll()) {
      final mine = queues[p];
      if (mine != null && mine.isNotEmpty) out.add(mine.removeAt(0));
    }
    return [...out, for (final q in queues.values) ...q].take(max).toList();
  }

  @override
  Future<List<ContentItem>> page(LiveGroup group, int offset,
      {int limit = LiveChannelSource.pageSize}) async {
    final ids = group.ids;
    if (ids == null) {
      return _children[group.playlist!.id]!.page(group, offset, limit: limit);
    }
    final wanted = ids.skip(offset).take(limit).toList();
    final byList = <String, List<String>>{};
    for (final id in wanted) {
      final (p, own) = _split(id);
      (byList[p] ??= []).add(own);
    }
    final found = <String, ContentItem>{};
    for (final MapEntry(key: p, value: own) in byList.entries) {
      final source = _children[p];
      if (source == null) continue;
      final items = await source.page(
          LiveGroup(kind: group.kind, id: group.id, count: own.length, ids: own),
          0,
          limit: own.length);
      for (final item in items) {
        found[_join(p, source.idOf(item))] = item;
      }
    }
    return [
      for (final id in wanted)
        if (found[id] != null) found[id]!,
    ];
  }

  @override
  Future<int?> indexOfId(LiveGroup group, String id) async {
    final ids = group.ids;
    if (ids != null) {
      final i = ids.indexOf(id);
      return i < 0 ? null : i;
    }
    final (p, own) = _split(id);
    return p == group.playlist!.id ? _children[p]!.indexOfId(group, own) : null;
  }

  @override
  Future<int?> indexOfNumber(LiveGroup group, int number) async {
    final ids = group.ids;
    if (ids == null) {
      return _children[group.playlist!.id]!.indexOfNumber(group, number);
    }
    // Entre listas un número se puede repetir: vale el primero.
    return LiveChannelSource.nearest(ids, await numbersOf(ids), number);
  }

  @override
  Future<LiveGroup> search(String query) async {
    final ids = <String>[];
    var id = 'search:';
    for (final MapEntry(key: p, value: source) in _children.entries) {
      final found = await source.search(query);
      id = found.id;
      ids.addAll([for (final i in found.ids!) _join(p, i)]);
    }
    return LiveGroup(
        kind: LiveGroupKind.search, id: id, count: ids.length, ids: ids);
  }
}
