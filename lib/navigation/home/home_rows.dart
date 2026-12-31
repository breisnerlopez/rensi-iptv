import 'package:flutter/foundation.dart' show listEquals;
import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/utils/provider_title.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/all_category_sentinel.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/category_view_model.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/series.dart';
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

List<CategoryViewModel>? _labelledRows;
List<String> _lastLabels = const [];

/// Se pide una vez por fila y dibujo: se recuerda la última lista.
List<String> _rowLabels(List<CategoryViewModel> rows) {
  if (!listEquals(_labelledRows, rows)) {
    _labelledRows = rows;
    _lastLabels = groupLabels([for (final r in rows) r.category.categoryName]);
  }
  return _lastLabels;
}

/// [all]: las filas que se ven a la vez, por si dos se quedaran igual.
String homeRowTitle(
    BuildContext context, CategoryViewModel c, List<CategoryViewModel> all) {
  if (!isAllCategorySentinel(c.category.categoryId)) {
    final same = [
      for (final o in all)
        if (o.category.type == c.category.type &&
            !isAllCategorySentinel(o.category.categoryId))
          o,
    ];
    final i = same.indexOf(c);
    return i < 0
        ? cleanGroupName(c.category.categoryName)
        : _rowLabels(same)[i];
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
  const EpisodeLabel(this.season, this.episode, this.series, {this.art});
  final int season, episode;
  final String? series;

  /// Imagen apaisada de la serie, si el proveedor la da.
  final String? art;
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
    out[h.streamId] = EpisodeLabel(row.season, row.episodeNum, show?.name,
        art: _wideArt(h, show));
  }
  return out;
}

/// El fotograma del episodio ya es apaisado; con solo la carátula de la serie,
/// mejor su fondo.
String? _wideArt(WatchHistory h, SeriesStreamsData? show) {
  final own = h.imagePath ?? '';
  if (show == null || own.isNotEmpty && own != show.cover) return null;
  return SeriesStream.fromDriftSeriesStream(show)
      .backdropPath
      ?.where((b) => b.trim().isNotEmpty)
      .firstOrNull;
}

/// Pregunta antes de quitar algo de «Seguir viendo».
Future<bool> confirmRemoveFromHistory(BuildContext context) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(context.loc.remove_from_history),
      content: Text(context.loc.remove_from_history_confirmation),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(context.loc.cancel),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(context.loc.remove),
        ),
      ],
    ),
  );
  return ok ?? false;
}

double watchProgress(WatchHistory h) {
  final total = h.totalDuration?.inSeconds ?? 0;
  final done = h.watchDuration?.inSeconds ?? 0;
  return total > 0 ? (done / total).clamp(0.0, 1.0) : 0.0;
}

String watchTitle(WatchHistory h, EpisodeLabel? episode) =>
    cleanProviderTitle(episode?.series ?? h.title);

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

/// Lo que se lee en una tarjeta. El nombre de un canal se deja como viene: «HD»
/// o «[Ejemplo]» distinguen un canal de otro.
String displayName(ContentItem item) =>
    item.contentType == ContentType.liveStream
        ? item.name
        : cleanProviderTitle(item.name);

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
    final live = item.contentType == ContentType.liveStream;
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
      title: displayName(item),
      rating: rating.isEmpty || double.tryParse(rating) == 0 ? null : rating,
      meta: [
        if (yearOf(series?.releaseDate) ??
                (live ? null : providerTitle(item.name).year?.toString())
            case final year?)
          year,
        if (genre.isNotEmpty) genre,
        if (!live) ...providerTitle(item.name).badges,
      ],
      synopsis: plot.isEmpty ? null : plot,
      backdrop:
          art != null && art.isNotEmpty && art.first.isNotEmpty ? art.first : null,
      tmdbId: item.contentType == ContentType.vod ? item.tmdbId : null,
      movie: item.vodStream,
    );
  }

  /// Un título del catálogo («Porque viste…»).
  factory HomeSpotlight.entry(CatalogEntry e) {
    final genre = (e.genre ?? '').split(',').first.trim();
    return HomeSpotlight(
      id: e.key,
      title: e.title,
      rating: e.rating == null ? null : '${e.rating}',
      meta: [
        if (e.year != null) '${e.year}',
        if (genre.isNotEmpty) genre,
        ...providerTitle(e.rawName).badges,
      ],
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
/// el idioma del usuario; su servicio ya recuerda cada ficha) y, si no basta, el
/// panel.
///
/// Al proveedor se le molesta lo menos posible: una petición a la vez, con el
/// foco quieto un segundo, y se recuerda también que no tiene datos.
class MovieDetail {
  const MovieDetail(this.synopsis, this.backdrop);
  final String? synopsis, backdrop;

  /// Con los 250 ms que tarda en cambiar la franja, un segundo de foco quieto.
  static const Duration panelDelay = Duration(milliseconds: 750);

  /// Cuánto vale un «no tiene ficha» y cuánto se espera tras un fallo suelto.
  static const Duration emptyFor = Duration(hours: 6);
  static const Duration failedFor = Duration(minutes: 10);
  static const int _limit = 500;

  /// null = sin datos hasta esa hora.
  static final Map<String, (MovieDetail?, DateTime)> _known = {};
  static Future<void>? _busy;
  static int _failures = 0;
  static DateTime? _pausedUntil;

  @visibleForTesting
  static void forget() {
    _known.clear();
    _busy = null;
    _failures = 0;
    _pausedUntil = null;
  }

  static String _key(VodStream m) => '${m.playlistId}|${m.streamId}';

  /// Lo que el panel ya contó de esta película.
  static MovieDetail? known(HomeSpotlight s) =>
      s.movie == null ? null : _known[_key(s.movie!)]?.$1;

  static Future<MovieDetail?> fromTmdb(HomeSpotlight s, Locale locale) async {
    final id = s.tmdbId ?? 0;
    if (id <= 0) return null;
    try {
      final d = await TmdbService()
          .detail(id, TmdbMediaType.movie, locale: locale);
      return MovieDetail(_text(d.overview),
          _text(d.backdropPath) == null ? null : d.backdropUrl);
    } catch (_) {
      return null; // Sin clave o sin red: queda el panel.
    }
  }

  /// [wanted]: si al llegar el turno ya no interesa, no se pide.
  static Future<MovieDetail?> fromPanel(
      HomeSpotlight s, bool Function() wanted) async {
    final movie = s.movie;
    if (movie == null) return null;
    while (_busy != null) {
      await _busy;
    }
    final key = _key(movie);
    final now = clock.now();
    final known = _known[key];
    if (known != null && (known.$1 != null || now.isBefore(known.$2))) {
      return known.$1;
    }
    final panel = AppState.xtreamCodeRepository;
    if (panel == null ||
        movie.playlistId != AppState.currentPlaylist?.id ||
        (_pausedUntil?.isAfter(now) ?? false) ||
        !wanted()) {
      return null;
    }
    final done = Completer<void>();
    _busy = done.future;
    MovieDetail? found;
    var answered = false;
    try {
      final info = (await panel.getVodInfo(movie.streamId))?['info'];
      if (info is Map) {
        answered = true;
        final art = info['backdrop_path'];
        final plot = _text(info['plot']);
        final backdrop = _text(art is List ? art.firstOrNull : art);
        if (plot != null || backdrop != null) {
          found = MovieDetail(plot, backdrop);
        }
      }
    } catch (_) {
      // Opcional: no es un error que enseñar.
    } finally {
      _busy = null;
      done.complete();
    }
    if (answered) {
      _failures = 0;
      _pausedUntil = null;
    } else if (++_failures >= 2) {
      // Uno suelto puede ser de ese título; dos seguidos, del panel: se le deja
      // en paz 30 s, 1 min, 2 min… hasta 10.
      final wait = Duration(seconds: 30 * (1 << (_failures - 2).clamp(0, 5)));
      _pausedUntil = clock.now().add(wait < failedFor ? wait : failedFor);
    }
    if (_known.length >= _limit) _known.remove(_known.keys.first);
    _known[key] = (found, clock.now().add(answered ? emptyFor : failedFor));
    return found;
  }

  static String? _text(Object? v) =>
      v is String && v.trim().isNotEmpty ? v.trim() : null;
}
