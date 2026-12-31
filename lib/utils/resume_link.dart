import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/tv_home_service.dart';
import 'package:rensi_iptv/services/drive/drive_link.dart';

/// Enlace que, al arrancar la app, vuelve a reproducir [item] desde donde lo dejó
/// el historial. Null si no se puede volver a encontrar por su lista: un cast
/// recibido, una descarga, un vídeo de Drive sin su lista, el archivo de un canal.
Future<String?> resumeLink(
  ContentItem item,
  Playlist? playlist,
  AppDatabase db,
) async {
  if (playlist == null ||
      playlist.id.startsWith('__') && !DriveLink.isListed(playlist) ||
      item.isCatchup) {
    return null;
  }
  final isM3u = playlist.type == PlaylistType.m3u;
  final isEpisode = item.contentType == ContentType.series;
  final seriesId = item.seriesStream?.seriesId ?? item.seriesId;
  var id = item.id;
  if (isEpisode) {
    if (seriesId == null) return null;
    if (isM3u) {
      final episode = (await db.getM3uEpisodesBySeriesId(playlist.id, seriesId))
          .where((e) =>
              e.url == item.id ||
              // La dirección local de Drive no es la del catálogo.
              DriveLink.isSource(playlist) &&
                  DriveLink.parse(e.url)?.streamId == item.m3uItem?.id)
          .firstOrNull;
      if (episode == null) return null;
      id = TvHomePayloads.m3uEpisodeId(episode);
    }
  } else if (isM3u) {
    final m3uId = item.m3uItem?.id;
    if (m3uId == null) return null;
    id = m3uId;
  }
  return TvHomeLink(
    playlistId: playlist.id,
    type: switch (item.contentType) {
      ContentType.series => 'episode',
      ContentType.liveStream => 'live',
      ContentType.vod => 'movie',
    },
    id: id,
    seriesId: isEpisode ? seriesId : null,
    play: true,
  ).toUri();
}
