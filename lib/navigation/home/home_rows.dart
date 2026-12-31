import 'package:flutter/material.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/all_category_sentinel.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/category_view_model.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/navigation/home/home_layout.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/tmdb_service.dart';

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

/// Las filas de categorías que se enseñan. «Todas las películas» muestra lo
/// último añadido, igual que «Añadido recientemente»: con las dos a la vista
/// sobra una, y su «Ver todo» pasa a la de lo reciente.
class HomeCategoryRows {
  const HomeCategoryRows._(this.shown, this.allMovies, this.allSeries);

  factory HomeCategoryRows.of(
    List<CategoryViewModel> categories,
    HomeLayout layout, {
    required List<ContentItem> movies,
    required List<ContentItem> series,
  }) {
    CategoryViewModel? repeated(
            HomeBlock block, CategoryType type, List<ContentItem> recent) =>
        recent.isEmpty || !layout.visible.contains(block)
            ? null
            : categories
                .where((c) =>
                    c.category.type == type &&
                    isAllCategorySentinel(c.category.categoryId))
                .firstOrNull;
    final m = repeated(HomeBlock.recentMovies, CategoryType.vod, movies);
    final s = repeated(HomeBlock.recentSeries, CategoryType.series, series);
    return HomeCategoryRows._([
      for (final c in categories)
        if (c != m && c != s) c,
    ], m, s);
  }

  final List<CategoryViewModel> shown;

  /// Adónde lleva el «Ver todo» de lo reciente; null si no sustituye a nadie.
  final CategoryViewModel? allMovies, allSeries;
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
    this.movie,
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
      movie: item.vodStream,
    );
  }

  final String id, title;
  final String? rating, synopsis, backdrop;
  final List<String> meta;

  /// Película con ficha de TMDb: de ahí salen sinopsis y fondo si faltan.
  final int? tmdbId;

  /// Película de un panel Xtream, que también da la ficha.
  final VodStream? movie;

  HomeSpotlight withDetail(
          {String? synopsis, String? backdrop, int? tmdbId}) =>
      HomeSpotlight(
        id: id,
        title: title,
        rating: rating,
        meta: meta,
        synopsis: this.synopsis ?? synopsis,
        backdrop: this.backdrop ?? backdrop,
        tmdbId: this.tmdbId ?? tmdbId,
        movie: movie,
      );
}

/// Sinopsis y fondo de una película: las listas no los traen. Primero TMDb (en
/// el idioma del usuario) y, sin clave o si no la conoce, el panel. Se pide una
/// vez por título y solo tras quedarse quieto en él.
class MovieDetail {
  const MovieDetail(this.synopsis, this.backdrop);
  final String? synopsis, backdrop;

  static final Map<String, Future<MovieDetail?>> _known = {};

  @visibleForTesting
  static void forget() => _known.clear();

  static Future<MovieDetail?> of(HomeSpotlight s, Locale locale) {
    final tmdb = s.tmdbId ?? 0;
    final movie = s.movie;
    if (tmdb <= 0 && movie == null) return Future.value();
    final key = '${movie?.playlistId}|${movie?.streamId}|$tmdb|$locale';
    if (_known.length > 200) _known.clear();
    return _known[key] ??= _load(tmdb, movie, locale).then((d) {
      // Un fallo de red no es «no tiene»: se podrá volver a pedir.
      if (d == null) _known.remove(key);
      return d;
    });
  }

  static Future<MovieDetail?> _load(
      int tmdb, VodStream? movie, Locale locale) async {
    String? synopsis, backdrop;
    if (tmdb > 0) {
      try {
        final d = await TmdbService()
            .detail(tmdb, TmdbMediaType.movie, locale: locale);
        synopsis = _text(d.overview);
        if (_text(d.backdropPath) != null) backdrop = d.backdropUrl;
      } catch (_) {
        // Sin clave o sin red: queda el panel.
      }
    }
    final panel = AppState.xtreamCodeRepository;
    if ((synopsis == null || backdrop == null) &&
        panel != null &&
        movie != null &&
        movie.playlistId == AppState.currentPlaylist?.id) {
      try {
        final info = (await panel.getVodInfo(movie.streamId))?['info'];
        if (info is Map) {
          final art = info['backdrop_path'];
          synopsis ??= _text(info['plot']);
          backdrop ??= _text(art is List ? art.firstOrNull : art);
        }
      } catch (_) {
        // Opcional: no es un error que enseñar.
      }
    }
    return synopsis == null && backdrop == null
        ? null
        : MovieDetail(synopsis, backdrop);
  }

  static String? _text(Object? v) =>
      v is String && v.trim().isNotEmpty ? v.trim() : null;
}
