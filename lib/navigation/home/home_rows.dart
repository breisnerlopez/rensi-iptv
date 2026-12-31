import 'package:flutter/material.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/all_category_sentinel.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/category_view_model.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/services/service_locator.dart';

/// Los carriles de categorías del Inicio, sin vacíos y en su orden: «Todas las
/// películas», «Todas las series» y luego las categorías del proveedor. Sin
/// subir el segundo, quedaba enterrado bajo 15 o más categorías de películas.
List<CategoryViewModel> homeCategories(
    List<CategoryViewModel> movies, List<CategoryViewModel> series) {
  final m = [for (final c in movies) if (c.contentItems.isNotEmpty) c];
  final s = [for (final c in series) if (c.contentItems.isNotEmpty) c];
  final at = s.indexWhere((c) => isAllCategorySentinel(c.category.categoryId));
  final allSeries = at == -1 ? null : s.removeAt(at);
  final cats = [...m, ...s];
  if (allSeries != null) {
    final afterAllMovies =
        m.isNotEmpty && isAllCategorySentinel(m.first.category.categoryId);
    cats.insert(afterAllMovies ? 1 : 0, allSeries);
  }
  return cats;
}

String homeRowTitle(BuildContext context, CategoryViewModel c) {
  if (!isAllCategorySentinel(c.category.categoryId)) {
    return c.category.categoryName;
  }
  return switch (c.category.type) {
    CategoryType.vod => context.loc.view_all_movies,
    CategoryType.series => context.loc.view_all_series,
    CategoryType.live => context.loc.view_all_live,
  };
}

/// Lo que se sabe de un episodio a medias, para rotularlo como serie.
@immutable
class EpisodeLabel {
  const EpisodeLabel(this.season, this.episode, this.series);
  final int season, episode;
  final String? series;
}

/// Pone a cada episodio de «Seguir viendo» su serie, temporada y número. El
/// historial solo guarda el título del episodio, que suelto no dice nada.
Future<Map<String, EpisodeLabel>> loadEpisodeLabels(
    List<WatchHistory> items) async {
  final out = <String, EpisodeLabel>{};
  final db = getIt<AppDatabase>();
  for (final h in items) {
    final series = h.seriesId;
    if (h.contentType != ContentType.series || series == null) continue;
    final row = await (db.select(db.episodes)
          ..where((e) => e.playlistId.equals(h.playlistId))
          ..where((e) => e.seriesId.equals(series))
          ..where((e) => e.episodeId.equals(h.streamId))
          ..limit(1))
        .getSingleOrNull();
    if (row == null) continue;
    final show = await (db.select(db.seriesStreams)
          ..where((s) => s.playlistId.equals(h.playlistId))
          ..where((s) => s.seriesId.equals(series))
          ..limit(1))
        .getSingleOrNull();
    out[h.streamId] = EpisodeLabel(row.season, row.episodeNum, show?.name);
  }
  return out;
}

double watchProgress(WatchHistory h) {
  final total = h.totalDuration?.inSeconds ?? 0;
  final done = h.watchDuration?.inSeconds ?? 0;
  return total > 0 ? (done / total).clamp(0.0, 1.0) : 0.0;
}

String watchTitle(WatchHistory h, EpisodeLabel? episode) =>
    episode?.series ?? h.title;

/// «T1 E3 · Quedan 34 min».
String watchCaption(BuildContext context, WatchHistory h, EpisodeLabel? e) {
  final left = (h.totalDuration ?? Duration.zero) -
      (h.watchDuration ?? Duration.zero);
  final minutes = left.inSeconds <= 0 ? 0 : (left.inSeconds / 60).ceil();
  final loc = context.loc;
  return [
    if (e != null) loc.nav_season_episode(e.season, e.episode),
    if (minutes >= 60)
      loc.nav_remaining_h(minutes ~/ 60, minutes % 60)
    else
      loc.nav_remaining_min(minutes),
  ].join(' · ');
}

/// Un año de cuatro cifras dentro de una fecha del proveedor.
String? yearOf(String? date) =>
    date == null ? null : RegExp(r'(19|20)\d\d').firstMatch(date)?.group(0);

/// «Título (1999)» o «Título - 1999»: así escriben los proveedores el año de las
/// películas, que en su lista no viene aparte.
final RegExp _yearTail = RegExp(
    r'\s*(?:[\(\[]|[-–|]\s)\s*((?:19|20)\d\d)\s*[\)\]]?\s*$');

/// Lo que enseña la franja de contexto del elemento enfocado.
@immutable
class HomeSpotlight {
  const HomeSpotlight({
    required this.id,
    required this.title,
    this.rating,
    this.meta = const [],
    this.synopsis,
    this.backdrop,
    this.tmdbId,
  });

  factory HomeSpotlight.item(ContentItem item) {
    final series = item.seriesStream;
    final rating = (item.vodStream?.rating ?? series?.rating ?? '').trim();
    final genre = (item.vodStream?.genre ?? series?.genre ?? '')
        .split(',')
        .first
        .trim();
    final plot = (series?.plot ?? item.description ?? '').trim();
    final art = series?.backdropPath;
    return HomeSpotlight(
      id: '${item.contentType.name}:${item.id}',
      title: item.name.replaceFirst(_yearTail, '').trim().isEmpty
          ? item.name
          : item.name.replaceFirst(_yearTail, '').trim(),
      rating: rating.isEmpty || double.tryParse(rating) == 0 ? null : rating,
      meta: [
        if (yearOf(series?.releaseDate) ??
                _yearTail.firstMatch(item.name)?.group(1)
            case final year?)
          year,
        if (genre.isNotEmpty) genre,
      ],
      synopsis: plot.isEmpty ? null : plot,
      backdrop:
          art != null && art.isNotEmpty && art.first.isNotEmpty ? art.first : null,
      tmdbId: item.contentType == ContentType.vod ? item.tmdbId : null,
    );
  }

  final String id, title;
  final String? rating, synopsis, backdrop;
  final List<String> meta;

  /// Película con ficha de TMDb: de ahí salen sinopsis y fondo si faltan.
  final int? tmdbId;

  HomeSpotlight withDetail({String? synopsis, String? backdrop}) =>
      HomeSpotlight(
        id: id,
        title: title,
        rating: rating,
        meta: meta,
        synopsis: this.synopsis ?? synopsis,
        backdrop: this.backdrop ?? backdrop,
        tmdbId: tmdbId,
      );
}
