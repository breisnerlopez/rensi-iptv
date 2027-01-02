import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/utils/provider_title.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/all_category_sentinel.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/category_view_model.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/series.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/navigation/home/home_layout.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart'
    show CatalogEntry;
import 'package:rensi_iptv/screens/drive/drive_ago.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/home_filter.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/sync/history_origin.dart';
import 'package:rensi_iptv/services/tmdb_service.dart';
import 'package:rensi_iptv/services/trakt/watched_mark.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/screens/detail/detail_player_page.dart'
    show openDetailPlayer;
import 'package:rensi_iptv/utils/navigate_by_content_type.dart';
import 'package:rensi_iptv/utils/remaining_time.dart';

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

enum _WatchPick { resume, restart, detail, watched, remove }

/// «Más opciones» de una tarjeta de «Seguir viendo» (OK mantenido, MENU o toque
/// largo). [onRemove] la quita, ya confirmado. Antes de abrirse lee la base: otra
/// pulsación mientras tanto no abre un segundo menú.
Future<void> showWatchMenu(
  BuildContext tile,
  WatchHistory h, {
  required String title,
  required VoidCallback onResume,
  required VoidCallback onRemove,
}) async {
  if (_watchMenuOn?.mounted ?? false) return;
  final _WatchPick? pick;
  final ContentItem? item;
  // La tarjeta puede desaparecer con el menú abierto (llega otro historial).
  final navigator = _watchMenuOn = Navigator.of(tile);
  try {
    item = await _titleOf(h);
    if (!tile.mounted) return;
    pick = await _askWatchMenu(tile, h, item, title);
  } finally {
    _watchMenuOn = null;
  }
  final context = navigator.context;
  if (!context.mounted) return;
  final loc = context.loc;
  if (pick == null) return;
  switch (pick) {
    case _WatchPick.resume:
      onResume();
    case _WatchPick.restart:
      if (!await parentalAllowsContent(context, item!) || !context.mounted) {
        return;
      }
      await openDetailPlayer(context,
          item: item, queue: [item], fromStart: true);
      EventBus().emit('history_changed', null);
    case _WatchPick.detail:
      await navigateByContentType(context, item!);
      EventBus().emit('history_changed', null);
    case _WatchPick.watched:
      var ok = true;
      try {
        final row = WatchHistory(
          playlistId: h.playlistId,
          contentType: h.contentType,
          streamId: h.streamId,
          seriesId: h.seriesId,
          watchDuration: h.totalDuration,
          totalDuration: h.totalDuration,
          lastWatched: DateTime.now(),
          imagePath: h.imagePath,
          title: h.title,
          containerExtension: h.containerExtension,
          providerId: h.providerId,
        );
        await WatchHistoryService().saveWatchHistory(row);
        // A Trakt, por su única puerta: ella decide si se envía.
        WatchedMark(watched: [row]).emit();
        EventBus().emit('history_changed', null);
      } catch (_) {
        ok = false;
      }
      if (context.mounted) {
        RensiToast.show(context,
            ok ? loc.cat_toast_watched : loc.cat_toast_failed,
            isError: !ok);
      }
    case _WatchPick.remove:
      if (await confirmRemoveFromHistory(context)) onRemove();
  }
}

/// Dónde está abierto (o abriéndose) el menú. Si ese navegador desaparece con él
/// puesto, no deja bloqueados los siguientes.
NavigatorState? _watchMenuOn;

Future<_WatchPick?> _askWatchMenu(
    BuildContext tile, WatchHistory h, ContentItem? item, String title) {
  final loc = tile.loc;
  final movie = h.contentType == ContentType.vod;
  return remoteNavigable(tile, () => showRensiMenu<_WatchPick>(tile, title: title, items: [
    RensiMenuItem(
        label: loc.nav_resume,
        icon: RensiIcons.play,
        value: _WatchPick.resume),
    // De un episodio, en su ficha: aquí no está la cola de la temporada.
    if (movie && item != null)
      RensiMenuItem(
          label: loc.fic_from_start,
          icon: RensiIcons.restart,
          value: _WatchPick.restart),
    if (item != null)
      RensiMenuItem(
          label: loc.nav_go_to_detail,
          icon: RensiIcons.info,
          value: _WatchPick.detail),
    RensiMenuItem(
        label: loc.cat_mark_watched,
        icon: RensiIcons.watched,
        value: _WatchPick.watched),
    RensiMenuItem(
        label: loc.remove_from_history,
        icon: RensiIcons.close,
        value: _WatchPick.remove),
  ]));
}

/// La película o la serie de [h] en la lista activa; null si ya no está.
Future<ContentItem?> _titleOf(WatchHistory h) async {
  final playlist = AppState.currentPlaylist;
  if (playlist == null || playlist.id != h.playlistId) return null;
  try {
    final db = getIt<AppDatabase>();
    final series = h.contentType == ContentType.series;
    if (playlist.type == PlaylistType.m3u) {
      if (series) return null; // su historial no dice de qué serie es
      final m = await db.getM3uItemsByIdAndPlaylist(playlist.id, h.streamId);
      return m == null
          ? null
          : ContentItem(m.url, m.name ?? h.title, m.tvgLogo ?? '',
              ContentType.vod,
              m3uItem: m);
    }
    if (series) {
      final s = h.seriesId == null
          ? null
          : await db.findSeriesById(h.seriesId!, playlist.id);
      return s == null
          ? null
          : ContentItem(s.seriesId, s.name, s.cover ?? '', ContentType.series,
              seriesStream: s);
    }
    final m = await db.findMovieById(h.streamId, playlist.id);
    return m == null
        ? null
        : ContentItem(m.streamId, m.name, m.streamIcon, ContentType.vod,
            containerExtension: m.containerExtension, vodStream: m);
  } catch (_) {
    return null; // sin su fila se ofrece lo básico
  }
}

/// Pregunta antes de quitar algo de «Seguir viendo». Con el diálogo de la casa:
/// foco visible en la TV, nace en «Cancelar», la cruceta llega a «Eliminar» y
/// ATRÁS cierra sin quitar nada.
Future<bool> confirmRemoveFromHistory(BuildContext context) async {
  final loc = context.loc;
  final ok = await showRensiDialog<bool>(
    context,
    title: loc.remove_from_history,
    message: loc.remove_from_history_confirmation,
    actions: [
      RensiDialogAction(label: loc.cancel, value: false, autofocus: true),
      RensiDialogAction(
          label: loc.remove,
          value: true,
          style: RensiButtonStyle.destructive),
    ],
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

/// «T1 E3 · Quedan 34 min», o «T1 E3 · Desde Salón · hace 5 min». Sin duración
/// conocida no se dice cuánto queda.
String watchCaption(BuildContext context, WatchHistory h, EpisodeLabel? e) {
  final loc = context.loc;
  // Lo que llegó de otro aparato dice de cuál y cuándo; cuánto queda ya lo
  // enseña la barra.
  if (HistoryOrigin.of(h) case final origin?) {
    return [
      if (e != null) loc.nav_season_episode(e.season, e.episode),
      loc.drv_from_device(origin.device, driveAgo(loc, origin.at)),
    ].join(' · ');
  }
  final left = remainingCaption(loc, h.watchDuration, h.totalDuration);
  return [
    if (e != null) loc.nav_season_episode(e.season, e.episode),
    if (left != null) left,
  ].join(' · ');
}

/// Lo que queda por ver de [h]; null si no se sabe (la misma regla que
/// «Quedan 34 min»: sin duración, o con la posición en el final o más allá).
Duration? watchRemaining(WatchHistory h) {
  final total = h.totalDuration;
  if (remainingMinutes(h.watchDuration, total) == null) return null;
  final pos = h.watchDuration;
  return total! - (pos == null || pos.isNegative ? Duration.zero : pos);
}

/// «Termina a las 23:47», si se siguiera ahora. Solo con los detalles
/// encendidos (`AlmaPieza.hora`: el bloqueo de la app no la calla) y cuando también se dice cuánto queda. Se calcula al enfocar la
/// tarjeta o al rehacer la fila, nunca por fotograma.
String? watchEnds(Alma alma, WatchHistory h) {
  // La compuerta (interruptor de detalles) va dentro de `endsAt`.
  final left = watchRemaining(h);
  return left == null ? null : alma.endsAt(left);
}

/// Lo que se averiguó del primer «Seguir viendo» para poder saludar: de qué
/// fila se habla, su categoría (una consulta de una fila, hecha por la
/// pantalla después de pintar y solo en la TV) y la regla de privacidad con el
/// filtro que Inicio ya tenía.
@immutable
class HomeHello {
  const HomeHello(this.playlistId, this.type, this.streamId, this.categoryId,
      this.privacy);

  HomeHello.of(WatchHistory h, this.categoryId, this.privacy)
      : playlistId = h.playlistId,
        type = h.contentType,
        streamId = h.streamId;

  final String playlistId;
  final ContentType type;
  final String streamId;

  /// Null: la fila ya no está en el catálogo (o no se preguntó), y entonces
  /// no se nombra.
  final String? categoryId;
  final AlmaPrivacy privacy;

  /// El veredicto es de ESTA fila: la película 123 de otra lista, o el
  /// episodio 123, son otra cosa.
  bool isFor(WatchHistory h) =>
      h.playlistId == playlistId &&
      h.contentType == type &&
      h.streamId == streamId;
}

/// Por donde llega [HomeHello] a la cabecera de «Seguir viendo» y al
/// destacado sin repintar Inicio entero. [tick] avisa de que ha corrido el
/// reloj (se volvió de segundo plano, cambió el minuto al mover el foco): las
/// frases con hora se rehacen.
class HomeHelloNotifier extends ValueNotifier<HomeHello?> {
  HomeHelloNotifier() : super(null);
  void tick() => notifyListeners();
}

/// El saludo útil de Inicio: «Buenas noches. Te da tiempo a acabar Dune».
/// Función pura del reloj de [alma], sin azar, con el saludo de su franja.
///
/// Regla sobria: solo habla cuando decirlo sirve de algo.
///  - De noche (de 20:00 a 0:30), si lo que queda acaba antes de la 1:00.
///  - De 7:00 a 0:30, si quedan 45 minutos o menos.
/// El resto del día calla. También calla con los detalles apagados, mientras
/// no se sabe de quién se puede hablar ([hello] es de otra fila), con la app
/// bloqueada o una sesión en incógnito, y sin duración fiable. El saludo solo,
/// sin dato, sería relleno.
///
/// No da hora: la exacta ya está en la franja del enfocado («Termina a las
/// 22:34»), y dos horas para lo mismo confunden.
///
/// El título sale solo con [named] y si pasa por [AlmaPrivacy]; si no, «tu
/// película» o «tu episodio». En el teléfono va sin título: está justo debajo.
String? homeHello(Alma alma, WatchHistory first, EpisodeLabel? episode,
    HomeHello? hello,
    {bool named = true}) {
  if (!Alma.permite(AlmaPieza.titulo) ||
      hello == null ||
      !hello.isFor(first) ||
      hello.privacy.silent) {
    return null;
  }
  final left = watchRemaining(first);
  if (left == null) return null;
  final end = alma.end(left);
  if (end == null) return null;
  final now = alma.now();
  final late = now.hour == 0 && now.minute <= 30;
  if (left <= const Duration(minutes: 45)) {
    // De madrugada «te da tiempo» no se refiere a nada.
    if (now.hour < 7 && !late) return null;
  } else {
    final night = now.hour >= 20 || late;
    // La 1:00 de esta noche: de mañana si aún no son las doce.
    final one = DateTime(now.year, now.month, now.day + (now.hour >= 20 ? 1 : 0), 1);
    if (!night || !end.at.isBefore(one)) return null;
  }

  final series = first.contentType == ContentType.series;
  // De una serie solo se nombra la serie: el título suelto de un episodio no
  // dice nada, y «acabar la serie» sería mentira.
  final shown = series ? episode?.series : first.title;
  final names = named &&
      shown != null &&
      hello.privacy.canMention(
        playlistId: first.playlistId,
        type: first.contentType,
        categoryId: hello.categoryId,
        title: shown,
        hasCover: (first.imagePath ?? '').isNotEmpty,
      ) &&
      // También el título con el que se guardó.
      hello.privacy.canMention(
        playlistId: first.playlistId,
        type: first.contentType,
        categoryId: hello.categoryId,
        title: first.title,
        hasCover: true,
      );
  final kind =
      names ? (series ? 't2' : 't1') : (series ? 'episode' : 'p1');

  final loc = alma.loc;
  final greeting = now.hour >= 5 && now.hour < 12
      ? loc.greeting_morning
      : now.hour >= 12 && now.hour < 20
          ? loc.greeting_afternoon
          : loc.greeting_evening;
  return loc.nav_home_hello(
      greeting, kind, names ? cleanProviderTitle(shown) : '');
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
    this.ends,
    this.synopsis,
    this.backdrop,
    this.tmdbId,
    this.series = false,
    this.movie,
    this.lookup,
  });

  /// [ask]: se le puede preguntar a TMDb por él ([HomeFilter.isPublicItem]).
  factory HomeSpotlight.item(ContentItem item, {bool ask = true}) {
    final live = item.contentType == ContentType.liveStream;
    final series = item.seriesStream;
    final rating = (item.vodStream?.rating ?? series?.rating ?? '').trim();
    final genre = (cleanGenre(item.vodStream?.genre ?? series?.genre) ?? '')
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
      tmdbId: !ask || item.contentType == ContentType.liveStream
          ? null
          : item.tmdbId,
      series: item.contentType == ContentType.series,
      movie: item.vodStream,
    );
  }

  /// Un título del catálogo del que solo se tiene lo justo para su tarjeta. El
  /// resto se lee de la base ([resolve]) cuando el foco se para en él.
  factory HomeSpotlight.entry(
    CatalogEntry e, {
    required bool series,
    int? tmdbId,
    required Future<ContentItem?> Function() resolve,
  }) =>
      HomeSpotlight(
        id: e.key,
        title: e.title,
        rating: (e.rating ?? 0) > 0 ? '${e.rating}' : null,
        meta: [
          if (e.year != null) '${e.year}',
          if ((cleanGenre(e.genre) ?? '').split(',').first.trim() case final g
              when g.isNotEmpty)
            g,
          ...providerTitle(e.rawName).badges,
        ],
        tmdbId: tmdbId,
        series: series,
        lookup: _once(() async {
          final item = await resolve();
          return item == null ? null : HomeSpotlight.item(item);
        }),
      );

  /// La franja y el fondo preguntan cada uno por su cuenta: se lee una vez.
  static Future<HomeSpotlight?> Function() _once(
      Future<HomeSpotlight?> Function() load) {
    Future<HomeSpotlight?>? running;
    return () => running ??= load().catchError((Object _) => null);
  }

  final String id, title;
  final String? rating, synopsis, backdrop;
  final List<String> meta;

  /// «Termina a las 23:47», tal como era al enfocar. Va aparte de [meta]: es
  /// lo único que cambia con el reloj, y no debe hacer que se vuelva a buscar
  /// la sinopsis o el fondo.
  final String? ends;

  /// Lo que se lee en la línea de datos: [ends] va tras lo que queda.
  List<String> get facts => ends == null
      ? meta
      : [...meta.take(1), ends!, ...meta.skip(1)];

  /// El mismo título con la hora de fin de ahora.
  HomeSpotlight withEnds(String? ends) => HomeSpotlight(
        id: id,
        title: title,
        rating: rating,
        meta: meta,
        ends: ends,
        synopsis: synopsis,
        backdrop: backdrop,
        tmdbId: tmdbId,
        series: series,
        movie: movie,
        lookup: lookup,
      );

  /// Título con ficha de TMDb: de ahí salen sinopsis y fondo si faltan.
  final int? tmdbId;
  final bool series;

  /// Película de un panel Xtream, que también da la ficha.
  final VodStream? movie;

  /// Lo demás que ya está guardado en el aparato. Nunca falla ni usa la red.
  final Future<HomeSpotlight?> Function()? lookup;

  /// Lo de aquí manda; [found] solo rellena.
  HomeSpotlight completedBy(HomeSpotlight found) => HomeSpotlight(
        id: id,
        title: title,
        rating: rating ?? found.rating,
        meta: meta.isEmpty ? found.meta : meta,
        ends: ends,
        synopsis: synopsis ?? found.synopsis,
        backdrop: backdrop ?? found.backdrop,
        tmdbId: tmdbId ?? found.tmdbId,
        series: series,
        movie: movie ?? found.movie,
      );

  HomeSpotlight withDetail(
          {String? synopsis,
          String? backdrop,
          int? tmdbId,
          List<String> meta = const []}) =>
      HomeSpotlight(
        id: id,
        title: title,
        rating: rating,
        meta: this.meta.isEmpty ? meta : this.meta,
        ends: ends,
        synopsis: this.synopsis ?? synopsis,
        backdrop: this.backdrop ?? backdrop,
        tmdbId: this.tmdbId ?? tmdbId,
        series: series,
        movie: movie,
      );
}

/// Lo guardado de la película o la serie de [h]; nada si no puede asomar sin el
/// PIN. Con él abierto se ve, pero sin id de TMDb: no se le pregunta por ella.
Future<HomeSpotlight?> spotlightOfWatched(WatchHistory h) async {
  final db = getIt<AppDatabase>();
  final series = h.contentType == ContentType.series;
  final s = series && h.seriesId != null
      ? await db.findSeriesById(h.seriesId!, h.playlistId)
      : null;
  final m = series ? null : await db.findMovieById(h.streamId, h.playlistId);
  if (s == null && m == null) return null;
  final category = s?.categoryId ?? m?.categoryId;
  final filter = await HomeFilter.load();
  if (!filter.shows(h.playlistId, category, h.contentType)) return null;
  final plot = (s?.plot ?? '').trim();
  final art = s?.backdropPath?.firstOrNull ?? '';
  return HomeSpotlight(
    id: '',
    title: s?.name ?? m!.name,
    synopsis: plot.isEmpty ? null : plot,
    backdrop: art.isEmpty ? null : art,
    tmdbId: filter.isPublic(h.playlistId, category, h.contentType)
        ? s?.tmdbId ?? m?.tmdbId
        : null,
    series: series,
    movie: m,
  );
}

/// Sinopsis y fondo de una película o serie: las listas no los traen. Primero TMDb (en
/// el idioma del usuario; su servicio ya recuerda cada ficha) y, si no basta, el
/// panel.
///
/// Al proveedor se le molesta lo menos posible: una petición a la vez, con el
/// foco quieto un segundo, y se recuerda también que no tiene datos.
class MovieDetail {
  const MovieDetail(this.synopsis, this.backdrop, [this.meta = const []]);
  final String? synopsis, backdrop;

  /// Año y género, por si el proveedor no los da.
  final List<String> meta;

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
    _asking.clear();
    _busy = null;
    _failures = 0;
    _pausedUntil = null;
  }

  static String _key(VodStream m) => '${m.playlistId}|${m.streamId}';

  /// Lo que el panel ya contó de esta película.
  static MovieDetail? known(HomeSpotlight s) =>
      s.movie == null ? null : _known[_key(s.movie!)]?.$1;

  @visibleForTesting
  static TmdbService Function() tmdb = TmdbService.new;

  /// Las que están en camino: la franja y el fondo piden lo mismo a la vez.
  static final Map<String, Future<MovieDetail?>> _asking = {};

  static Future<MovieDetail?> fromTmdb(HomeSpotlight s, Locale locale) {
    final id = s.tmdbId ?? 0;
    if (id <= 0) return Future.value();
    final type = s.series ? TmdbMediaType.tv : TmdbMediaType.movie;
    final key = '${type.name}|$id|$locale';
    // Con llaves: devolver lo que da `remove` sería esperarse a sí mismo.
    return _asking[key] ??= _fromTmdb(id, type, locale).whenComplete(() {
      _asking.remove(key);
    });
  }

  static Future<MovieDetail?> _fromTmdb(
      int id, TmdbMediaType type, Locale locale) async {
    try {
      final d = await tmdb().detail(id, type, locale: locale);
      return MovieDetail(
          _text(d.overview),
          _text(d.backdropPath) == null ? null : d.backdropUrl,
          [?yearOf(d.releaseDate), ?d.genres.firstOrNull]);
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
