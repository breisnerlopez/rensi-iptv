import 'package:drift/drift.dart';

import '../../database/database.dart';
import '../../models/content_type.dart';
import '../../models/watch_history.dart';
import '../../repositories/user_preferences.dart';
import '../../utils/adult_content.dart';
import '../app_lock.dart';
import '../service_locator.dart';
import '../trakt/trakt_library.dart';
import '../trakt/trakt_store.dart';

/// Lo que la TV no cuenta a los teléfonos emparejados: lo de categorías
/// ocultas, bloqueadas o de adultos, se haya dado o no el PIN, y nada en
/// absoluto con la app cerrada con PIN. Lo que no se sabe de qué categoría es
/// tampoco sale.
abstract final class CastPrivacy {
  static TraktLibrary get _library =>
      TraktLibrary(getIt<AppDatabase>(), TraktStore(MemoryTraktStorage()));

  /// De [rows], de una misma lista, lo que puede salir.
  static Future<List<WatchHistory>> shareable(List<WatchHistory> rows) async {
    if (rows.isEmpty || await AppLock.blocksPlayback()) return const [];
    final known = {
      for (final e in await _library.resolve(rows)) e.row.streamId: e.id.private,
    };
    return [
      for (final h in rows)
        if (!isAdultTitle(h.title) &&
            // Lo que envió el propio teléfono de una lista que la TV no tiene:
            // no hay categoría que mirar, y él ya lo conoce.
            !(known[h.streamId] ?? !h.playlistId.startsWith('__cast__')))
          h,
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
