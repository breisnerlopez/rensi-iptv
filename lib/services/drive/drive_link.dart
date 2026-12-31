import 'package:rensi_iptv/models/playlist_model.dart';

/// Cómo se nombra un vídeo de Drive en el catálogo: `gdrive://archivo/<id>/<nombre>`.
///
/// Es lo único que se guarda, se copia o se publica fuera del reproductor: ni
/// testigo de sesión ni dirección que se pueda abrir. Se convierte en algo
/// reproducible en el último momento (`DrivePlayback.playable`).
class DriveLink {
  const DriveLink(this.fileId, this.fileName, {this.byLink = false});

  final String fileId;
  final String fileName;

  /// De una carpeta compartida por enlace: se lee sin cuenta.
  final bool byLink;

  static const scheme = 'gdrive';

  /// La lista «Google Drive». Siempre la misma: el historial y los favoritos
  /// siguen valiendo al volver a conectar o en otro aparato.
  static const playlistId = '__drive__';
  static const playlistUrl = '$scheme://videos';
  static const _host = 'archivo';
  static const _linkMark = '~';
  static const _idPrefix = 'drive:';

  static bool isSource(Playlist? p) => p?.id == playlistId;
  /// La de verdad, no la que se pone mientras suena un vídeo abierto desde los
  /// ajustes de Drive con otra lista activa.
  static bool isListed(Playlist p) => isSource(p) && p.url == playlistUrl;
  static bool isDrive(String url) => url.startsWith('$scheme://');

  /// Identificador en el catálogo, el historial y los favoritos.
  static String streamIdOf(String fileId) => '$_idPrefix$fileId';
  static String? fileIdOf(String streamId) => streamId.startsWith(_idPrefix)
      ? streamId.substring(_idPrefix.length)
      : null;
  static String seriesIdOf(String seriesKey) => '${_idPrefix}serie:$seriesKey';

  String get streamId => streamIdOf(fileId);

  @override
  String toString() => '$scheme://$_host/${byLink ? _linkMark : ''}'
      '${Uri.encodeComponent(fileId)}/${Uri.encodeComponent(fileName)}';

  static DriveLink? parse(String url) {
    if (!url.startsWith('$scheme://$_host/')) return null;
    final parts = url.substring('$scheme://$_host/'.length).split('/');
    if (parts.length != 2) return null;
    try {
      final id = Uri.decodeComponent(parts[0]);
      final byLink = id.startsWith(_linkMark);
      final fileId = byLink ? id.substring(1) : id;
      return fileId.isEmpty
          ? null
          : DriveLink(fileId, Uri.decodeComponent(parts[1]), byLink: byLink);
    } on ArgumentError {
      return null;
    }
  }
}
