import 'package:drift/drift.dart';

import '../../database/database.dart';
import '../../models/playlist_model.dart';
import '../playlist_service.dart';
import 'download_request.dart';

/// Rótulo de un episodio en Descargas.
typedef EpisodeTitle = String Function(
    String series, int season, int episode, String title);

/// Posición de una descarga dentro de su serie.
class EpisodeKey {
  const EpisodeKey(this.seriesId, this.season, this.episode);
  final String seriesId;
  final int season;
  final int episode;

  static int compare(EpisodeKey a, EpisodeKey b) {
    final s = a.season.compareTo(b.season);
    return s != 0 ? s : a.episode.compareTo(b.episode);
  }
}

/// Lo que Descargas necesita saber del catálogo, en Xtream y en M3U.
class DownloadCatalog {
  const DownloadCatalog(this._db);

  final AppDatabase _db;

  /// En M3U hay pantallas que identifican el título por su dirección; el
  /// progreso se guarda siempre con el número de la entrada.
  Future<String> canonicalId(DownloadRequest r) async {
    if (!r.contentId.startsWith('http')) return r.contentId;
    final item = await (_db.select(_db.m3uItems)
          ..where((i) =>
              i.playlistId.equals(r.playlistId) & i.url.equals(r.contentId))
          ..limit(1))
        .getSingleOrNull();
    return item?.id ?? r.contentId;
  }

  /// Null si no se encuentra en el catálogo.
  Future<EpisodeKey?> keyOf(Download d) async {
    final ep = await _db.findEpisodesById(d.contentId, d.playlistId);
    if (ep != null) return EpisodeKey(ep.seriesId, ep.season, ep.episodeNum);
    final m = await _m3uEpisode(d);
    return m == null
        ? null
        : EpisodeKey(m.seriesId, m.seasonNumber, m.episodeNumber);
  }

  /// M3U: Downloads.contentId == M3uItems.id → url → M3uEpisodes (misma url).
  Future<M3uEpisodesData?> _m3uEpisode(Download d) async {
    final item = await _db.getM3uItemsByIdAndPlaylist(d.playlistId, d.contentId);
    final url = item?.url ?? d.url;
    if (url == null) return null;
    return (_db.select(_db.m3uEpisodes)
          ..where((e) => e.playlistId.equals(d.playlistId) & e.url.equals(url))
          ..limit(1))
        .getSingleOrNull();
  }

  /// El episodio que va después de [d], o null si era el último o no se conoce
  /// la serie.
  Future<DownloadRequest?> nextOf(Download d, EpisodeTitle title) async {
    final ep = await _db.findEpisodesById(d.contentId, d.playlistId);
    if (ep != null) {
      final next = await (_db.select(_db.episodes)
            ..where((e) =>
                e.playlistId.equals(d.playlistId) &
                e.seriesId.equals(ep.seriesId) &
                (e.season.isBiggerThanValue(ep.season) |
                    (e.season.equals(ep.season) &
                        e.episodeNum.isBiggerThanValue(ep.episodeNum))))
            ..orderBy([
              (e) => OrderingTerm(expression: e.season),
              (e) => OrderingTerm(expression: e.episodeNum),
            ])
            ..limit(1))
          .getSingleOrNull();
      final url = d.url;
      if (next == null || url == null) return null;
      final cut = url.lastIndexOf('/');
      final ext = next.containerExtension;
      return DownloadRequest(
        contentId: next.episodeId,
        contentType: 'series',
        title: title(await _xtreamName(d.playlistId, ep.seriesId), next.season,
            next.episodeNum, next.title),
        // Mismo servidor y misma cuenta que el anterior.
        url: '${url.substring(0, cut + 1)}${next.episodeId}'
            '${ext == null || ext.isEmpty ? '' : '.$ext'}',
        playlistId: d.playlistId,
        imagePath: next.movieImage ?? d.imagePath,
        ext: ext,
      );
    }
    final m = await _m3uEpisode(d);
    if (m == null) return null;
    final next = await (_db.select(_db.m3uEpisodes)
          ..where((e) =>
              e.playlistId.equals(d.playlistId) &
              e.seriesId.equals(m.seriesId) &
              (e.seasonNumber.isBiggerThanValue(m.seasonNumber) |
                  (e.seasonNumber.equals(m.seasonNumber) &
                      e.episodeNumber.isBiggerThanValue(m.episodeNumber))))
          ..orderBy([
            (e) => OrderingTerm(expression: e.seasonNumber),
            (e) => OrderingTerm(expression: e.episodeNumber),
          ])
          ..limit(1))
        .getSingleOrNull();
    return next == null ? null : _m3uRequest(next, title);
  }

  /// Los episodios de una temporada, en orden, listos para
  /// `DownloadService.enqueueAll`.
  Future<List<DownloadRequest>> season({
    required String playlistId,
    required String seriesId,
    required int season,
    required EpisodeTitle title,
  }) async {
    final playlist = await PlaylistService.getPlaylistById(playlistId);
    if (playlist == null) return const [];
    if (playlist.type == PlaylistType.m3u) {
      final rows = await (_db.select(_db.m3uEpisodes)
            ..where((e) =>
                e.playlistId.equals(playlistId) &
                e.seriesId.equals(seriesId) &
                e.seasonNumber.equals(season))
            ..orderBy([(e) => OrderingTerm(expression: e.episodeNumber)]))
          .get();
      return [for (final e in rows) await _m3uRequest(e, title)];
    }
    final name = await _xtreamName(playlistId, seriesId);
    final rows = await (_db.select(_db.episodes)
          ..where((e) =>
              e.playlistId.equals(playlistId) &
              e.seriesId.equals(seriesId) &
              e.season.equals(season))
          ..orderBy([(e) => OrderingTerm(expression: e.episodeNum)]))
        .get();
    return [
      for (final e in rows)
        DownloadRequest(
          contentId: e.episodeId,
          contentType: 'series',
          title: title(name, e.season, e.episodeNum, e.title),
          url: '${playlist.url}/series/${playlist.username}/'
              '${playlist.password}/${e.episodeId}'
              '${(e.containerExtension ?? '').isEmpty ? '' : '.${e.containerExtension}'}',
          playlistId: playlistId,
          imagePath: e.movieImage ?? '',
          ext: e.containerExtension,
        ),
    ];
  }

  Future<DownloadRequest> _m3uRequest(
      M3uEpisodesData e, EpisodeTitle title) async {
    final item = await (_db.select(_db.m3uItems)
          ..where((i) => i.playlistId.equals(e.playlistId) & i.url.equals(e.url))
          ..limit(1))
        .getSingleOrNull();
    final series = await (_db.select(_db.m3uSeries)
          ..where((s) =>
              s.playlistId.equals(e.playlistId) & s.seriesId.equals(e.seriesId))
          ..limit(1))
        .getSingleOrNull();
    return DownloadRequest(
      contentId: item?.id ?? e.url,
      contentType: 'series',
      title: title(series?.name ?? '', e.seasonNumber, e.episodeNumber, e.name),
      url: e.url,
      playlistId: e.playlistId,
      imagePath: e.cover ?? series?.cover ?? '',
    );
  }

  Future<String> _xtreamName(String playlistId, String seriesId) async {
    final row = await (_db.select(_db.seriesStreams)
          ..where((s) =>
              s.playlistId.equals(playlistId) & s.seriesId.equals(seriesId))
          ..limit(1))
        .getSingleOrNull();
    return row?.name ?? '';
  }
}
