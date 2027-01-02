import 'package:drift/drift.dart';

import '../../database/database.dart';
import '../../models/content_type.dart';
import '../../models/watch_history.dart';
import '../../repositories/user_preferences.dart';
import '../../utils/adult_content.dart';
import '../app_lock.dart';
import '../groups/group_private.dart';
import '../service_locator.dart';
import '../trakt/trakt_library.dart';
import '../trakt/trakt_store.dart';
import 'cast_protocol.dart';

/// Lo que ni la TV ni el teléfono se cuentan al compartir el historial: lo de
/// categorías ocultas, bloqueadas o de adultos, se haya dado o no el PIN, y nada
/// en absoluto con la app cerrada con PIN. Lo que no se sabe de qué categoría es
/// tampoco sale. Al recibir, ver [receivable].
abstract final class CastPrivacy {
  static TraktLibrary get _library =>
      TraktLibrary(getIt<AppDatabase>(), TraktStore(MemoryTraktStorage()));

  /// De [rows], de una misma lista, lo que puede salir.
  static Future<List<WatchHistory>> shareable(List<WatchHistory> rows) async {
    if (rows.isEmpty || await AppLock.blocksPlayback()) return const [];
    final known = {
      for (final e in await _library.resolve(rows)) e.row.streamId: e.id.private,
    };
    // Lo de una sesión que pasó a incógnito a mitad no se cuenta al otro
    // extremo: allí llegaría sin la marca y acabaría compartido con el grupo.
    final private = await GroupPrivateSessions.read();
    bool marked(WatchHistory h) {
      final until =
          private[GroupPrivateSessions.idOf(h.playlistId, h.streamId)];
      return until != null && h.lastWatched.millisecondsSinceEpoch <= until;
    }

    return [
      for (final h in rows)
        if (!marked(h) &&
            !isAdultTitle(h.title) &&
            // Lo que envió el propio teléfono de una lista que la TV no tiene:
            // no hay categoría que mirar, y él ya lo conoce.
            !(known[h.streamId] ?? !h.playlistId.startsWith('__cast__')))
          h,
    ];
  }

  /// De [items], recibidos del otro aparato para la lista [playlistId], lo que
  /// se puede guardar: fuera lo que AQUÍ esté oculto, bloqueado o sea de adultos,
  /// aunque el otro no lo sepa o sea de una versión que no filtra.
  ///
  /// Lo que no está en el catálogo sí pasa: se guarda sin título, que no se
  /// enseña, y es la posición de un episodio aún sin cargar.
  static Future<List<HistorySyncItem>> receivable(
      String playlistId, List<HistorySyncItem> items) async {
    if (playlistId.isEmpty || items.isEmpty) return const [];
    final rows = <WatchHistory>[
      for (final i in items)
        if (i.contentTypeIndex >= 0 &&
            i.contentTypeIndex < ContentType.values.length)
          WatchHistory(
            playlistId: playlistId,
            contentType: ContentType.values[i.contentTypeIndex],
            streamId: i.streamId,
            lastWatched: DateTime.fromMillisecondsSinceEpoch(0),
            title: '',
          ),
    ];
    String key(int type, String id) => '$type|$id';
    final private = {
      for (final e in await _library.resolve(rows))
        if (e.id.private) key(e.row.contentType.index, e.row.streamId),
      for (final r in rows)
        if (r.contentType == ContentType.liveStream &&
            await hides(
                playlistId: playlistId.startsWith('__cast__') ? '' : playlistId,
                contentType: 'live',
                streamId: r.streamId))
          key(r.contentType.index, r.streamId),
    };
    return [
      for (final i in items)
        if (!private.contains(key(i.contentTypeIndex, i.streamId))) i,
    ];
  }

  /// ¿Hay que callar este título? [playlistId] vacío: la TV no tiene la lista.
  static Future<bool> hides({
    required String playlistId,
    required String contentType,
    required String streamId,
    String seriesId = '',
    String title = '',
  }) async {
    if (isAdultTitle(title) || await AppLock.blocksPlayback()) return true;
    if (playlistId.isEmpty) return false;
    final db = getIt<AppDatabase>();
    if (contentType == 'live' || contentType == 'series' && seriesId.isNotEmpty) {
      final (table, id, type) = contentType == 'live'
          ? ('live_streams', 'stream_id', 'live')
          : ('series_streams', 'series_id', 'series');
      final row = await db.customSelect(
        'SELECT s.category_id AS c, s.name AS n, '
        '(SELECT category_name FROM categories c WHERE c.playlist_id = ?1 '
        "AND c.type = '$type' AND c.category_id = s.category_id) AS g "
        'FROM $table s WHERE s.playlist_id = ?1 AND s.$id = ?2 LIMIT 1',
        variables: [
          Variable.withString(playlistId),
          Variable.withString(contentType == 'live' ? streamId : seriesId),
        ],
      ).getSingleOrNull();
      if (row != null) {
        final category = row.read<String?>('c');
        return isAdultTitle(row.read<String?>('n')) ||
            isAdultCategory(row.read<String?>('g')) ||
            (await UserPreferences.getHiddenCategories()).contains(category) ||
            (await UserPreferences.getLockedCategories()).contains(category);
      }
      if (contentType == 'live') return true;
    }
    final id = await _library.identify(
      playlistId: playlistId,
      streamId: streamId,
      type: contentType == 'series' ? ContentType.series : ContentType.vod,
    );
    return id?.private ?? true;
  }
}
