// «Otra versión»: cuando la TV no puede con un título, busca el mismo en la
// misma lista con otro enlace (4K/HD, otro códec, otro servidor).
import 'package:drift/drift.dart';

import '../../controllers/cast_sender_controller.dart';
import '../../database/database.dart';
import '../tmdb_cast_resolver.dart';

/// La siguiente versión de [media] que no esté en [tried], o null.
Future<CastMedia?> findOtherVersion(
  AppDatabase db,
  CastMedia media, {
  required String playlistId,
  required Set<String> tried,
  required int startPositionMs,
}) async {
  if (playlistId.isEmpty || media.localFilePath != null) return null;

  CastMedia as(String id, String title,
          {String ext = '',
          String image = '',
          String? seriesId,
          String url = '',
          String historyId = ''}) =>
      CastMedia(
        channelId: id,
        contentType: media.contentType,
        title: title,
        ext: ext,
        imagePath: image.isNotEmpty ? image : media.imagePath,
        playlistId: playlistId,
        seriesId: seriesId,
        historyId: historyId.isNotEmpty ? historyId : id,
        meta: media.meta,
        startPositionMs: media.contentType == 'live' ? 0 : startPositionMs,
        season: media.season,
        episode: media.episode,
        seriesTitle: media.seriesTitle,
        durationMs: media.durationMs,
        url: url,
      );
  bool fresh(String id) => id != media.channelId && !tried.contains(id);

  switch (media.contentType) {
    case 'vod':
      final own = await db.findMovieById(media.channelId, playlistId);
      final title = own?.name ?? media.title;
      final rows = await (db.select(db.vodStreams)
            ..where((t) =>
                t.playlistId.equals(playlistId) & t.name.like(_pattern(title)))
            ..limit(80))
          .get();
      for (final r in rows) {
        if (fresh(r.streamId) &&
            sameTitle(title, r.name, own?.tmdbId, r.tmdbId)) {
          return as(r.streamId, r.name,
              ext: r.containerExtension, image: r.streamIcon);
        }
      }
    case 'live':
      final rows = await (db.select(db.liveStreams)
            ..where((t) =>
                t.playlistId.equals(playlistId) &
                t.name.like(_pattern(media.title)))
            ..limit(80))
          .get();
      for (final r in rows) {
        if (fresh(r.streamId) && sameTitle(media.title, r.name)) {
          return as(r.streamId, r.name, image: r.streamIcon);
        }
      }
    case 'series':
      final sid = media.seriesId;
      if (sid == null || media.season == null || media.episode == null) break;
      final own = await db.findSeriesById(sid, playlistId);
      if (own == null) break;
      final rows = await (db.select(db.seriesStreams)
            ..where((t) =>
                t.playlistId.equals(playlistId) &
                t.name.like(_pattern(own.name)))
            ..limit(80))
          .get();
      for (final r in rows) {
        if (r.seriesId == sid ||
            !sameTitle(own.name, r.name, own.tmdbId, r.tmdbId)) {
          continue;
        }
        // Solo las que ya tienen sus episodios descargados del proveedor.
        for (final e in await db.getEpisodesBySeriesId(r.seriesId, playlistId)) {
          if (e.season == media.season &&
              e.episodeNum == media.episode &&
              fresh(e.episodeId)) {
            return as(e.episodeId, e.title,
                ext: e.containerExtension ?? '',
                image: e.movieImage ?? '',
                seriesId: r.seriesId);
          }
        }
      }
  }
  // Listas M3U: todo está en la misma tabla.
  if (media.contentType == 'series') return null;
  final rows = await (db.select(db.m3uItems)
        ..where((t) =>
            t.playlistId.equals(playlistId) &
            t.name.like(_pattern(media.title)))
        ..limit(80))
      .get();
  for (final r in rows) {
    if (fresh(r.url) &&
        r.id != media.historyId &&
        sameTitle(media.title, r.name ?? '')) {
      return as(r.url, r.name ?? '',
          image: r.tvgLogo ?? '', url: r.url, historyId: r.id);
    }
  }
  return null;
}

String _pattern(String title) =>
    '%${TmdbCastResolver.cleanTitle(title).replaceAll(RegExp('[%_]'), ' ').trim().split(' ').first}%';

final _year = RegExp(r'\b(19|20)\d{2}\b');

/// ¿Son el mismo título con otra calidad? Con dudas, no.
bool sameTitle(String a, String b, [int? tmdbA, int? tmdbB]) {
  if (tmdbA != null && tmdbB != null) return tmdbA == tmdbB;
  final ta = TmdbCastResolver.cleanTitle(a).toLowerCase();
  if (ta.isEmpty || ta != TmdbCastResolver.cleanTitle(b).toLowerCase()) {
    return false;
  }
  final ya = _year.firstMatch(a)?[0], yb = _year.firstMatch(b)?[0];
  return ya == null || yb == null || ya == yb;
}
