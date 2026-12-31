import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/global_search_result.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/services/drive/drive_library.dart';
import 'package:rensi_iptv/services/drive/drive_link.dart';
import 'package:rensi_iptv/services/drive/drive_name_parser.dart';
import 'package:rensi_iptv/services/drive/drive_playback.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';

/// Las películas y series de Drive como una fuente más, con los tipos que ya
/// usan la búsqueda y el catálogo. Para abrir una: `openDriveMatch`.
///
/// Sale del índice que hay en el aparato: no toca la red, y sin Drive conectado
/// devuelve listas vacías. Nunca lanza.
abstract final class DriveCatalog {
  static bool owns(LocalContentMatch match) =>
      match.playlist.id == DrivePlayback.playlistId;

  /// Películas y series, por título.
  static Future<List<LocalContentMatch>> all({DriveService? service}) async {
    final library = await _library(service);
    if (library == null) return const [];
    return [
      for (final v in library.movies) _movie(v),
      for (final s in library.series) _serie(s),
    ];
  }

  /// Todas las palabras de [query] en el título, sin importar tildes ni orden.
  /// Primero lo que empieza igual. Incluye los vídeos personales.
  static Future<List<LocalContentMatch>> search(
    String query, {
    int limit = 40,
    DriveService? service,
  }) async {
    final wanted = driveTitleKey(query);
    if (wanted.isEmpty) return const [];
    final library = await _library(service);
    if (library == null) return const [];
    final words = wanted.split(' ');
    final found = <(int, String, LocalContentMatch)>[];
    void add(String title, LocalContentMatch Function() build) {
      final key = driveTitleKey(title);
      if (!words.every(key.contains)) return;
      final rank = key == wanted ? 0 : (key.startsWith(wanted) ? 1 : 2);
      found.add((rank, key, build()));
    }

    for (final v in [...library.movies, ...library.others]) {
      add(v.title, () => _movie(v));
    }
    for (final s in library.series) {
      add(s.title, () => _serie(s));
    }
    found.sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2.compareTo(b.$2));
    return [for (final f in found.take(limit)) f.$3];
  }

  /// Lo que hay detrás de un resultado, o null si ya no está en el índice.
  static (DriveVideo, DriveSeries?)? resolve(
      DriveLibrary library, LocalContentMatch match) {
    final id = match.content.id;
    if (match.content.contentType == ContentType.series) {
      final series =
          library.series.where((s) => _seriesId(s) == id).firstOrNull;
      return series == null ? null : (series.episodes.first, series);
    }
    final video = library.byId(DrivePlayback.fileIdOf(id) ?? '');
    return video == null ? null : (video, null);
  }

  static Future<DriveLibrary?> _library(DriveService? service) async {
    try {
      final s = service ?? await DriveService.instance();
      await s.library.load();
      return s.libraryReady ? s.library : null;
    } catch (_) {
      return null;
    }
  }

  static String _seriesId(DriveSeries s) => DriveLink.seriesIdOf(s.key);

  static LocalContentMatch _movie(DriveVideo v) => LocalContentMatch(
        playlist: DrivePlayback.playlist,
        content: _DriveContent(
          DrivePlayback.streamIdOf(v.id),
          v.displayTitle,
          v.poster,
          ContentType.vod,
          overview: v.overview,
          duration: v.duration,
          containerExtension: v.extension,
          tmdbId: v.tmdbId,
        ),
      );

  static LocalContentMatch _serie(DriveSeries s) => LocalContentMatch(
        playlist: DrivePlayback.playlist,
        content: _DriveContent(
          _seriesId(s),
          s.title,
          s.poster,
          ContentType.series,
          overview: s.overview,
          tmdbId:
              s.episodes.map((e) => e.tmdbId).nonNulls.firstOrNull,
        ),
      );
}

class _DriveContent extends ContentItem {
  _DriveContent(
    super.id,
    super.name,
    super.imagePath,
    super.contentType, {
    required String overview,
    super.duration,
    super.containerExtension,
    this.tmdbId,
  }) : super(
          description: overview.isEmpty ? null : overview,
          // La dirección de verdad la pone el reproductor al abrirlo.
          overrideUrl: id,
        );

  @override
  final int? tmdbId;
}
