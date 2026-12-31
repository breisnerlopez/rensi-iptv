import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import '../../database/database.dart';
import '../../models/content_type.dart';
import '../../utils/source_privacy.dart';
import '../event_bus.dart';
import '../service_locator.dart';

typedef M3uTarget = ({String id, String url});

/// Vuelve a poner, con el catálogo de este aparato, las direcciones que una
/// copia sin cifrar no lleva (ver [SourcePrivacy]).
class SourceReferences {
  const SourceReferences(this._db);
  final AppDatabase _db;

  /// Acaba de cargarse el catálogo de [playlist]. Nunca lanza: lo que no se
  /// enlace ahora se intentará en la próxima carga.
  static Future<void> onCatalogue(String playlist) async {
    try {
      await SourceReferences(getIt<AppDatabase>()).relink(playlist: playlist);
    } catch (e) {
      debugPrint('Copia: sin enlazar (${e.runtimeType})');
    }
  }

  /// (lista, huella) → identificador y dirección de aquí. Recorre las listas
  /// enteras, por trozos: la huella no se puede buscar.
  Future<Map<(String, String), M3uTarget>> find(
    Set<String> marks,
    Set<String> playlists,
  ) async {
    final out = <(String, String), M3uTarget>{};
    if (marks.isEmpty) return out;
    final t = _db.m3uItems;
    for (final playlist in playlists) {
      var last = '';
      while (true) {
        final rows = await (_db.selectOnly(t)
              ..addColumns([t.id, t.url])
              ..where(
                  t.playlistId.equals(playlist) & t.id.isBiggerThanValue(last))
              ..orderBy([OrderingTerm.asc(t.id)])
              ..limit(1000))
            .get();
        if (rows.isEmpty) break;
        for (final r in rows) {
          final id = last = r.read(t.id)!, url = r.read(t.url)!;
          final mark = SourcePrivacy.mark(url);
          if (marks.contains(mark)) out[(playlist, mark)] = (id: id, url: url);
        }
      }
    }
    return out;
  }

  /// Enlaza los favoritos restaurados y repone las carátulas que falten. Se
  /// llama al restaurar y cada vez que se carga un catálogo: puede llegar
  /// mucho después que la copia. [playlist] nulo = todas las listas.
  Future<void> relink({String? playlist}) async {
    final f = _db.favorites;
    final pending = await (_db.select(f)
          ..where((t) =>
              t.streamId.like('${SourcePrivacy.referencePrefix}%') &
              (playlist == null
                  ? const Constant(true)
                  : t.playlistId.equals(playlist))))
        .get();
    var changed = 0;
    final found = await find(
      {for (final r in pending) SourcePrivacy.mark(r.streamId)},
      {for (final r in pending) r.playlistId},
    );
    for (final r in pending) {
      final target = found[(r.playlistId, SourcePrivacy.mark(r.streamId))] ??
          await _byTitle(r);
      if (target == null) continue;
      changed++;
      final twin = await (_db.select(f)
            ..where((t) =>
                t.playlistId.equals(r.playlistId) &
                t.contentType.equals(r.contentType) &
                t.streamId.equals(target.url) &
                t.id.equals(r.id).not())
            ..limit(1))
          .getSingleOrNull();
      if (twin != null) {
        await _db.deleteFavorite(r.id);
      } else {
        await (_db.update(f)..where((t) => t.id.equals(r.id))).write(
          FavoritesCompanion(
            streamId: Value(target.url),
            m3uItemId: Value(target.id),
          ),
        );
      }
    }
    changed += await _addresses(playlist);
    changed += await _images(playlist);
    if (changed > 0) {
      EventBus().emit('favorites_changed', null);
    }
  }

  /// Con otra clave la huella ya no coincide: vale el título, si solo hay uno.
  Future<M3uTarget?> _byTitle(FavoritesData r) async {
    final t = _db.m3uItems;
    final rows = await (_db.select(t)
          ..where((i) =>
              i.playlistId.equals(r.playlistId) &
              i.contentType.equals(r.contentType) &
              i.name.equals(r.name))
          ..limit(2))
        .get();
    return rows.length == 1 ? (id: rows.first.id, url: rows.first.url) : null;
  }

  /// Un favorito M3U guarda la dirección de su vídeo: si el elemento cambió de
  /// dirección (otra clave), la suya también.
  Future<int> _addresses(String? playlist) => _db.customUpdate(
        'UPDATE favorites SET stream_id = '
        '(SELECT i.url FROM m3u_items i WHERE i.id = favorites.m3u_item_id) '
        'WHERE content_type <> ${ContentType.series.index} '
        'AND EXISTS (SELECT 1 FROM m3u_items i '
        'WHERE i.id = favorites.m3u_item_id '
        'AND i.playlist_id = favorites.playlist_id '
        'AND i.url <> favorites.stream_id)'
        '${playlist == null ? '' : ' AND playlist_id = ?'}',
        variables: [if (playlist != null) Variable<String>(playlist)],
        updates: {_db.favorites},
        updateKind: UpdateKind.update,
      );

  /// La carátula de un título según el catálogo de aquí, o null.
  Future<String?> image(
    String playlist,
    ContentType type,
    String stream, {
    String? series,
  }) async {
    final row = await _db.customSelect(
      'SELECT ${_imageOf('?1', '?2', '?3', '?4')} AS image',
      variables: [
        Variable<String>(playlist),
        Variable<int>(type.index),
        Variable<String>(stream),
        Variable<String>(series),
      ],
    ).getSingle();
    return row.read<String?>('image');
  }

  /// Un identificador de Xtream no puede coincidir con uno de M3U: cada lista
  /// está solo en sus tablas.
  static String _imageOf(
          String playlist, String type, String stream, String series) =>
      'COALESCE('
      '(SELECT NULLIF(c.tvg_logo, \'\') FROM m3u_items c '
      'WHERE c.id = $stream AND c.playlist_id = $playlist), '
      'CASE $type '
      'WHEN ${ContentType.liveStream.index} THEN '
      '(SELECT NULLIF(c.stream_icon, \'\') FROM live_streams c '
      'WHERE c.stream_id = $stream AND c.playlist_id = $playlist) '
      'WHEN ${ContentType.vod.index} THEN '
      '(SELECT NULLIF(c.stream_icon, \'\') FROM vod_streams c '
      'WHERE c.stream_id = $stream AND c.playlist_id = $playlist) '
      'ELSE COALESCE('
      '(SELECT NULLIF(c.cover, \'\') FROM series_streams c '
      'WHERE c.series_id = COALESCE($series, $stream) '
      'AND c.playlist_id = $playlist), '
      '(SELECT NULLIF(c.cover, \'\') FROM m3u_series c '
      'WHERE c.series_id = COALESCE($series, $stream) '
      'AND c.playlist_id = $playlist)) END)';

  Future<int> _images(String? playlist) async {
    var changed = 0;
    for (final (table, stream, series) in [
      ('watch_histories', 'stream_id', 'series_id'),
      ('favorites', 'COALESCE(m3u_item_id, stream_id)', 'NULL'),
    ]) {
      String of(String column) =>
          column.replaceAllMapped(RegExp(r'\b(m3u_item_id|stream_id|series_id)\b'),
              (m) => '$table.${m[1]}');
      final image = _imageOf('$table.playlist_id', '$table.content_type',
          of(stream), of(series));
      changed += await _db.customUpdate(
        'UPDATE $table SET image_path = $image '
        'WHERE image_path IS NULL AND $image IS NOT NULL'
        '${playlist == null ? '' : ' AND playlist_id = ?'}',
        variables: [if (playlist != null) Variable<String>(playlist)],
        updates: {
          if (table == 'favorites') _db.favorites else _db.watchHistories,
        },
        updateKind: UpdateKind.update,
      );
    }
    return changed;
  }
}
