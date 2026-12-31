import 'package:drift/drift.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/favorite.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:uuid/uuid.dart';

/// Canales favoritos de una lista, que no tiene por qué ser la activa (En vivo
/// puede enseñar todas las fuentes). Son las mismas filas que «Mi lista».
class LiveFavorites {
  LiveFavorites(this._db, this.playlist);

  final AppDatabase _db;
  final Playlist playlist;

  Future<List<FavoritesData>> _rows() => (_db.select(_db.favorites)
        ..where((f) =>
            f.playlistId.equals(playlist.id) &
            f.contentType.equals(ContentType.liveStream.index))
        ..orderBy(_order))
      .get();

  static final List<OrderClauseGenerator<$FavoritesTable>> _order = [
    (f) => OrderingTerm(expression: f.sortOrder, nulls: NullsOrder.last),
    (f) => OrderingTerm.desc(f.createdAt),
  ];

  /// Ids de canal, en el orden del usuario. En M3U el id de una fila cambia al
  /// recargar la lista: si el guardado ya no existe se busca por su dirección,
  /// que es lo que también guarda el favorito.
  Future<List<String>> ids() async => [
        for (final (_, id) in await _resolved())
          if (id != null) id,
      ];

  Future<List<(FavoritesData, String?)>> _resolved() async {
    final rows = await _rows();
    if (playlist.type == PlaylistType.xtream || rows.isEmpty) {
      return [for (final f in rows) (f, f.streamId)];
    }
    final t = _db.m3uItems;
    final byId = <String>{};
    final byUrl = <String, String>{};
    for (var i = 0; i < rows.length; i += 400) {
      final part = rows.skip(i).take(400).toList();
      final found = await (_db.selectOnly(t)
            ..addColumns([t.id, t.url])
            ..where(t.playlistId.equals(playlist.id) &
                (t.id.isIn([for (final f in part) f.m3uItemId ?? '']) |
                    t.url.isIn([for (final f in part) f.streamId]))))
          .get();
      for (final r in found) {
        byId.add(r.read(t.id)!);
        byUrl.putIfAbsent(r.read(t.url)!, () => r.read(t.id)!);
      }
    }
    return [
      for (final f in rows)
        (f, byId.contains(f.m3uItemId) ? f.m3uItemId : byUrl[f.streamId]),
    ];
  }

  static String idOf(ContentItem item) => item.m3uItem?.id ?? item.id;

  /// Pone o quita [item]. Devuelve cómo queda.
  Future<bool> toggle(ContentItem item) async {
    final id = idOf(item);
    final mine = [
      for (final (f, now) in await _resolved())
        if (now == id || f.streamId == item.id) f,
    ];
    if (mine.isNotEmpty) {
      await _db.transaction(() async {
        for (final f in mine) {
          await _db.deleteFavorite(f.id);
        }
      });
    } else {
      final now = DateTime.now();
      await _db.insertFavorite(Favorite(
        id: const Uuid().v4(),
        playlistId: playlist.id,
        contentType: ContentType.liveStream,
        streamId: item.id,
        m3uItemId: item.m3uItem?.id,
        name: item.name,
        imagePath: item.imagePath,
        createdAt: now,
        updatedAt: now,
      ));
    }
    EventBus().emit('favorites_changed', null);
    return mine.isEmpty;
  }

  /// Guarda el orden de [ordered] (ids de canal). La posición es la de «Mi
  /// lista», compartida con películas y series: los canales se reparten los
  /// huecos que ya ocupaban y lo demás no se mueve.
  Future<void> reorder(List<String> ordered) async {
    final rowOf = {
      for (final (f, id) in await _resolved())
        if (id != null) id: f.id,
    };
    final next = [
      for (final id in ordered)
        if (rowOf[id] != null) rowOf[id]!,
    ];
    final moving = next.toSet();
    final all = await (_db.select(_db.favorites)..orderBy(_order)).get();
    var i = 0;
    await _db.setFavoriteSortOrders({
      for (final (at, f) in all.indexed)
        (moving.contains(f.id) ? next[i++] : f.id): at,
    });
    EventBus().emit('favorites_changed', null);
  }
}
