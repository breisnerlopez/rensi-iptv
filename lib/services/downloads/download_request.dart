import '../../database/database.dart';
import '../../models/content_type.dart';
import '../../models/playlist_content_model.dart';
import '../app_state.dart';

/// Lo que hace falta para bajar una película o un episodio.
class DownloadRequest {
  const DownloadRequest({
    required this.contentId,
    required this.contentType,
    required this.title,
    required this.url,
    required this.playlistId,
    this.imagePath = '',
    this.ext,
  });

  /// De lo que abre el reproductor. En una lista M3U el identificador es el de
  /// la entrada, no su dirección: es el mismo con el que se guarda el progreso.
  factory DownloadRequest.fromItem(ContentItem item, {String? playlistId}) =>
      DownloadRequest(
        contentId: item.m3uItem?.id ?? item.id,
        contentType: item.contentType == ContentType.series ? 'series' : 'vod',
        title: item.name,
        url: item.url,
        playlistId: playlistId ??
            item.m3uItem?.playlistId ??
            AppState.currentPlaylist?.id ??
            '',
        imagePath: item.imagePath,
        ext: item.containerExtension,
      );

  final String contentId;
  final String contentType; // 'vod' | 'series'
  final String title;
  final String url;
  final String playlistId;
  final String imagePath;
  final String? ext;

  /// El contenedor: el del catálogo o, en M3U, el de la dirección.
  String? get container {
    final own = ext?.trim().toLowerCase();
    if (own != null && own.isNotEmpty) return own;
    final path = Uri.tryParse(url)?.path ?? '';
    return RegExp(r'\.([a-z0-9]{2,4})$').firstMatch(path.toLowerCase())?[1];
  }

  /// Una lista de fragmentos (HLS) no es un archivo que se pueda guardar.
  bool get downloadable =>
      url.startsWith('http') && !const {'m3u8', 'm3u', 'mpd'}.contains(container);
}

/// Qué pasó al pedir varias de golpe.
class DownloadBatch {
  const DownloadBatch({
    this.added = 0,
    this.alreadyThere = 0,
    this.unsupported = 0,
  });

  final int added;

  /// Ya estaban descargadas o en la cola.
  final int alreadyThere;

  /// Emisiones por fragmentos: no hay archivo que bajar.
  final int unsupported;
}

/// Cómo va un grupo (una temporada).
class DownloadGroupProgress {
  const DownloadGroupProgress({
    required this.requested,
    this.complete = 0,
    this.downloading = 0,
    this.queued = 0,
    this.paused = 0,
    this.failed = 0,
    this.fraction = 0,
  });

  factory DownloadGroupProgress.of(int requested, Iterable<Download> rows) {
    var complete = 0, downloading = 0, queued = 0, paused = 0, failed = 0;
    var sum = 0.0;
    for (final d in rows) {
      switch (d.status) {
        case 'complete':
          complete++;
        case 'downloading':
          downloading++;
        case 'paused':
          paused++;
        case 'failed':
          failed++;
        default:
          queued++;
      }
      sum += downloadFraction(d) ?? 0;
    }
    return DownloadGroupProgress(
      requested: requested,
      complete: complete,
      downloading: downloading,
      queued: queued,
      paused: paused,
      failed: failed,
      fraction: requested == 0 ? 0 : (sum / requested).clamp(0.0, 1.0),
    );
  }

  /// Episodios del grupo, estén o no en Descargas.
  final int requested;
  final int complete, downloading, queued, paused, failed;

  /// Del grupo entero, de 0 a 1.
  final double fraction;

  int get pending => downloading + queued + paused;
  bool get active => downloading + queued > 0;
  bool get allComplete => requested > 0 && complete == requested;
}

/// De 0 a 1; null si aún no se sabe el tamaño.
double? downloadFraction(Download d) {
  if (d.status == 'complete') return 1;
  final total = d.totalBytes;
  if (total == null || total <= 0) return null;
  return (d.bytesDownloaded / total).clamp(0.0, 1.0);
}
