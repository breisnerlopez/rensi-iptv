import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/live/m3u_catchup.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/utils/build_media_url.dart';

/// Archivo del proveedor: ver un canal hacia atrás, en Xtream y en M3U.
abstract final class LiveArchive {
  /// Días que se pueden retroceder en [item]; 0 = sin archivo.
  static int daysOf(ContentItem item) {
    final live = item.liveStream;
    if (live != null) return live.hasArchive ? live.tvArchiveDuration : 0;
    return M3uCatchup.decode(item.m3uItem?.tvgRec)?.days ?? 0;
  }

  /// Dirección de lo emitido en el canal [channelId] desde [start]. Null si no
  /// tiene archivo.
  static Future<String?> url(
    Playlist playlist,
    String channelId, {
    required DateTime start,
    required int minutes,
    M3uItem? m3uItem,
  }) async {
    if (playlist.type == PlaylistType.xtream) {
      return buildTimeshiftUrl(
        streamId: channelId,
        start: start,
        durationMinutes: minutes,
        playlist: playlist,
        serverOffset: await serverOffset(playlist.id),
      );
    }
    final item = m3uItem ?? await _m3u(playlist.id, channelId);
    return item == null
        ? null
        : M3uCatchup.decode(item.tvgRec)
            ?.url(item.url, start, Duration(minutes: minutes));
  }

  static Future<M3uItem?> _m3u(String playlistId, String id) async {
    final db = getIt<AppDatabase>();
    final row = await (db.select(db.m3uItems)
          ..where((t) => t.playlistId.equals(playlistId))
          ..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    return row == null ? null : M3uItem.fromData(row);
  }

  /// Diferencia entre el reloj de pared del panel y UTC. El panel busca la
  /// grabación por SU hora local, no por la del televisor: con otra zona
  /// horaria se veía el programa equivocado. Null si el panel no la dice.
  static Future<Duration?> serverOffset(String playlistId) async {
    try {
      final info =
          await getIt<AppDatabase>().getServerInfoByPlaylistId(playlistId);
      return info == null
          ? null
          : offsetFrom(info.timeNow, info.timestampNow);
    } catch (_) {
      return null;
    }
  }

  /// De `time_now` («2026-12-31 10:00:00») y `timestamp_now` del panel.
  static Duration? offsetFrom(String timeNow, int timestampNow) {
    final wall = DateTime.tryParse('${timeNow.trim().replaceFirst(' ', 'T')}Z');
    if (wall == null || timestampNow <= 0) return null;
    final minutes =
        (wall.millisecondsSinceEpoch ~/ 1000 - timestampNow) / 60;
    // Las zonas van de cuarto en cuarto de hora: lo demás es el reloj.
    final rounded = (minutes / 15).round() * 15;
    return rounded.abs() > 14 * 60 || (minutes - rounded).abs() > 5
        ? null
        : Duration(minutes: rounded);
  }
}
