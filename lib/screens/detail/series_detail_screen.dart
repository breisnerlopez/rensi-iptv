import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:rensi_iptv/database/database.dart' show Download;
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/fichas_icons.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/screens/detail/detail_actions.dart';
import 'package:rensi_iptv/screens/detail/detail_player_page.dart';
import 'package:rensi_iptv/screens/detail/detail_rails.dart';
import 'package:rensi_iptv/screens/detail/detail_services.dart';
import 'package:rensi_iptv/screens/detail/detail_watch_state.dart';
import 'package:rensi_iptv/screens/detail/detail_widgets.dart';
import 'package:rensi_iptv/screens/detail/movie_detail_model.dart';
import 'package:rensi_iptv/screens/detail/goto_episode_panel.dart';
import 'package:rensi_iptv/screens/detail/series_detail_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';

part 'series_tv_view.dart';
part 'series_touch_view.dart';

/// «T2 E5» en el idioma de la app; «Especial 3» en la temporada 0.
String episodeCode(AppLocalizations loc, int season, int number) => season == 0
    ? loc.fic_special_code(number)
    : loc.fic_ep_code(season, number);

/// Nombre con el que un episodio viaja al reproductor, al historial y a
/// Descargas: «Faro · T1 E3 · La tormenta». El del proveedor suele ser
/// «Episodio 3», que en «Seguir viendo» no dice de qué serie es.
String episodeFullTitle(AppLocalizations loc, String series, EpisodeView e) => [
  series,
  episodeCode(loc, e.season, e.number),
  if (e.title != null) e.title!,
].where((s) => s.trim().isNotEmpty).join(' · ');

/// El ítem de [e] listo para reproducir o descargar, con su nombre completo.
ContentItem episodeItem(AppLocalizations loc, String series, EpisodeView e) =>
    ContentItem(
      e.content.id,
      episodeFullTitle(loc, series, e),
      e.image ?? e.content.imagePath,
      ContentType.series,
      containerExtension: e.content.containerExtension,
      season: e.season,
      seriesId: e.content.seriesId,
      m3uItem: e.content.m3uItem,
      duration: e.duration,
    );

/// Ficha de serie: información, temporadas y episodios a la vista, sin hojas.
///
/// Pinta primero lo guardado y refresca con el panel detrás; si el panel falla
/// y había algo guardado, se queda con ello.
class SeriesDetailScreen extends StatefulWidget {
  const SeriesDetailScreen({super.key, required this.contentItem});

  final ContentItem contentItem;

  @override
  State<SeriesDetailScreen> createState() => _SeriesDetailScreenState();
}

class _SeriesDetailScreenState extends State<SeriesDetailScreen>
    with DetailActions {
  final _tvKey = GlobalKey<_SeriesTvViewState>();

  SeriesDetail? detail;
  TmdbDetailResult? tmdb;
  bool loading = true;
  bool enriching = true;
  bool failed = false;

  /// Cargas empezadas: más de una es que se pulsó «Reintentar».
  int loads = 0;

  Map<String, WatchHistory> _rows = const {};
  Map<String, WatchState> states = const {};
  UpNext? upNext;

  /// Número de la temporada visible.
  int? season;
  final Map<int, Map<int, TmdbEpisodeInfo>> _tmdbSeasons = {};

  List<ContentItem> similar = const [];
  bool _started = false;
  bool _playing = false;
  StreamSubscription<dynamic>? _historySub;

  @override
  ContentItem get detailItem => widget.contentItem;
  @override
  String get detailTitle => name;

  String get name => detail?.name ?? MovieDetail.from(widget.contentItem).title;

  @override
  void initState() {
    super.initState();
    initDetailActions();
    _historySub = EventBus()
        .on<dynamic>('history_changed')
        // Con el vídeo delante, el historial se guarda cada 5 s: se relee al
        // volver, no en cada guardado.
        .listen((_) {
          if (!_playing) loadHistory();
        });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    unawaited(load());
  }

  @override
  void dispose() {
    disposeDetailActions();
    _historySub?.cancel();
    super.dispose();
  }

  // --- Carga --------------------------------------------------------------

  Future<void> load() async {
    setState(() {
      loads++;
      loading = detail == null;
      enriching = true;
      failed = false;
    });
    final services = DetailServices.instance;
    final item = widget.contentItem;

    final cached = await services.cachedSeries(item);
    if (!mounted) return;
    if (cached != null) await _show(cached);

    SeriesDetail? fresh;
    try {
      fresh = await services.fetchSeries(item);
    } catch (_) {
      /* se trata como «no disponible» */
    }
    if (!mounted) return;
    if (fresh != null && (fresh.episodes.isNotEmpty || detail == null)) {
      await _show(fresh);
    } else if (detail == null) {
      setState(() {
        loading = false;
        enriching = false;
        failed = true;
      });
      return;
    }
    if (mounted) await _enrich();
  }

  Future<void> _show(SeriesDetail d) async {
    final rows = await _readRows(d);
    if (!mounted) return;
    setState(() {
      detail = d;
      loading = false;
      failed = false;
      _applyRows(d, rows);
      final numbers = [for (final s in d.seasons) s.number];
      if (season == null || !numbers.contains(season)) {
        season =
            upNext?.episode.season ?? (numbers.isEmpty ? null : numbers.first);
      }
    });
    unawaited(updateTrailer(d.trailerKey));
  }

  Future<Map<String, WatchHistory>> _readRows(SeriesDetail d) async {
    try {
      final keys = {for (final e in d.episodes) e.historyKey};
      return {
        for (final h in await DetailServices.instance.seriesHistory())
          if (keys.contains(h.streamId)) h.streamId: h,
      };
    } catch (_) {
      return const {};
    }
  }

  void _applyRows(SeriesDetail d, Map<String, WatchHistory> rows) {
    _rows = rows;
    states = episodeStates(d.episodes, rows.values);
    upNext = resolveUpNext(d.episodes, states);
  }

  Future<void> loadHistory() async {
    final d = detail;
    if (d == null) return;
    final rows = await _readRows(d);
    if (mounted && identical(d, detail)) setState(() => _applyRows(d, rows));
  }

  Future<void> _enrich() async {
    final d = detail!;
    final services = DetailServices.instance;
    unawaited(
      services
          .similarSeries(
            widget.contentItem,
            categoryId: d.categoryId,
            genre: d.genre,
          )
          .then((list) {
            if (mounted) setState(() => similar = list);
          }),
    );
    TmdbDetailResult? result;
    try {
      result = await services.tmdb(
        title: d.name,
        type: TmdbMediaType.tv,
        locale: Localizations.localeOf(context),
        year: yearIn(d.releaseDate),
        tmdbId: d.tmdbId,
      );
    } catch (_) {
      /* sin TMDb */
    }
    if (!mounted) return;
    setState(() {
      tmdb = result;
      enriching = false;
    });
    unawaited(updateTrailer(d.trailerKey ?? result?.bestTrailer?.key));
    final s = season;
    if (s != null) unawaited(_enrichSeason(s));
  }

  /// Nombre, sinopsis y fotograma de TMDb para los episodios que no los traen.
  Future<void> _enrichSeason(int number) async {
    final id = detail?.tmdbId ?? tmdb?.id;
    if (id == null || _tmdbSeasons.containsKey(number)) return;
    final view = seasonView(number);
    if (view == null ||
        view.episodes.every(
          (e) => e.title != null && e.plot != null && e.image != null,
        )) {
      return;
    }
    _tmdbSeasons[number] = const {};
    final list = await DetailServices.instance.tmdbSeason(
      id,
      number,
      Localizations.localeOf(context),
    );
    if (!mounted || list.isEmpty) return;
    setState(() => _tmdbSeasons[number] = {for (final e in list) e.number: e});
  }

  // --- Lectura ------------------------------------------------------------

  SeasonView? seasonView(int? number) {
    for (final s in detail?.seasons ?? const <SeasonView>[]) {
      if (s.number == number) return s;
    }
    return null;
  }

  List<EpisodeView> get episodes => seasonView(season)?.episodes ?? const [];

  /// [e] con los huecos rellenos por TMDb.
  EpisodeView view(EpisodeView e) {
    final info = _tmdbSeasons[e.season]?[e.number];
    return info == null
        ? e
        : e.merge(
            title: info.name,
            plot: info.overview,
            image: info.still,
            duration: info.runtime,
            airDate: info.airDate,
          );
  }

  WatchState stateOf(EpisodeView e) => states[e.historyKey] ?? WatchState.none;

  bool isUpNext(EpisodeView e) => upNext?.episode.id == e.id;

  bool seasonWatched(SeasonView s) =>
      s.episodes.isNotEmpty && s.episodes.every((e) => stateOf(e).isWatched);

  String seasonName(int number) =>
      number == 0 ? context.loc.fic_specials : context.loc.fic_season(number);

  String episodeName(EpisodeView e) =>
      e.title ?? context.loc.fic_episode(e.number);

  String? get plot {
    final own =
        detail?.plot ?? cleanText(widget.contentItem.seriesStream?.plot);
    return own ?? cleanText(tmdb?.overview);
  }

  String? get backdrop =>
      detail?.backdrop ??
      firstUrl([widget.contentItem.seriesStream?.backdropPath]) ??
      (cleanText(tmdb?.backdropPath) == null ? null : tmdb!.backdropUrl);

  String? get poster =>
      firstUrl([detail?.poster, widget.contentItem.imagePath, tmdb?.posterUrl]);

  List<TmdbCredit> get credits => tmdb?.cast ?? const [];

  double? get rating =>
      detail?.rating ??
      parseRating(widget.contentItem.seriesStream?.rating) ??
      ((tmdb?.voteAverage ?? 0) > 0 ? tmdb!.voteAverage : null);

  List<String> metaTexts() {
    final d = detail;
    final year = yearIn(
      d?.releaseDate ??
          widget.contentItem.seriesStream?.releaseDate ??
          tmdb?.releaseDate,
    );
    final seasons = d?.seasons.where((s) => !s.isSpecials).length ?? 0;
    final genre =
        d?.genre ??
        cleanText(widget.contentItem.seriesStream?.genre) ??
        ((tmdb?.genres.isEmpty ?? true) ? null : tmdb!.genres.join(', '));
    return [
      if (year != null) '$year',
      if (seasons > 0) context.loc.fic_seasons_count(seasons),
      if (genre != null) genre,
    ];
  }

  String get primaryLabel {
    final loc = context.loc;
    final u = upNext;
    if (u == null) return loc.fic_play;
    final code = episodeCode(loc, u.episode.season, u.episode.number);
    return switch (u.kind) {
      UpNextKind.start => loc.fic_start_ep(code),
      UpNextKind.resume => loc.fic_continue_ep(code),
      UpNextKind.next => loc.fic_next_ep(code),
      UpNextKind.rewatch => loc.fic_rewatch_ep(code),
    };
  }

  /// Avance del episodio a medias, bajo el botón principal.
  Widget? progress({double width = 120}) {
    final u = upNext;
    if (u == null || u.kind != UpNextKind.resume) return null;
    final s = stateOf(u.episode);
    final left = s.remaining;
    if (left == null) return null;
    return DetailProgress(
      key: const ValueKey('ficha:progreso'),
      width: width,
      fraction: s.fraction,
      label: context.loc.fic_time_left(formatRuntime(context.loc, left)),
    );
  }

  /// Hace falta un salto directo a partir de aquí: con la cruceta sola, la
  /// lista ya no cabe en dos pantallas.
  bool get showGoto => episodes.length > 12;

  // --- Acciones -----------------------------------------------------------

  void selectSeason(int number) {
    if (season == number) return;
    setState(() => season = number);
    unawaited(_enrichSeason(number));
  }

  Future<void> playUpNext() async {
    final u = upNext;
    if (u != null) await play(u.episode);
  }

  Future<void> play(EpisodeView episode, {bool fromStart = false}) async {
    final d = detail;
    if (d == null) return;
    final loc = context.loc;
    final queue = [
      for (final e in playbackQueue(d.episodes, episode))
        episodeItem(loc, d.name, view(e)),
    ];
    final item = queue.firstWhere((q) => q.id == episode.id);
    _playing = true;
    final lastId = await openDetailPlayer(
      context,
      item: item,
      queue: queue,
      fromStart: fromStart,
    );
    _playing = false;
    if (!mounted) return;
    await loadHistory();
    if (!mounted) return;
    // Se vuelve al episodio que sonaba, que puede ser otro si encadenó.
    final last = d.episodes.firstWhere(
      (e) => e.id == lastId,
      orElse: () => episode,
    );
    selectSeason(last.season);
    _tvKey.currentState?.focusEpisode(last);
  }

  /// Marca o desmarca [targets]. Pide confirmación si son más de diez.
  Future<void> mark(List<EpisodeView> targets, {required bool watched}) async {
    final d = detail;
    if (d == null) return;
    final loc = context.loc;
    final changed = [
      for (final e in targets)
        if (watched ? !stateOf(e).isWatched : _rows.containsKey(e.historyKey))
          e,
    ];
    if (changed.isEmpty) return;
    if (changed.length > 10) {
      final ok = await confirmDetail(
        context,
        title: watched
            ? loc.fic_confirm_watched(changed.length)
            : loc.fic_confirm_unwatched(changed.length),
        body: loc.fic_confirm_body,
        confirm: loc.fic_confirm_yes,
      );
      if (!ok || !mounted) return;
    }

    final undoTo = HistoryUndo(
      restore: [
        for (final e in changed)
          if (_rows[e.historyKey] != null) _rows[e.historyKey]!,
      ],
      delete: [
        for (final e in changed)
          if (_rows[e.historyKey] == null) e.historyKey,
      ],
    );
    if (!watched) {
      await changeHistory(
        delete: [for (final e in changed) e.historyKey],
        undoTo: undoTo,
        message: loc.fic_done_unwatched(changed.length),
      );
      return;
    }

    // Marcar capítulos ANTERIORES al que se está viendo no debe mover «el que
    // toca»: esas filas se fechan justo antes de la última que manda.
    final order = {
      for (var i = 0; i < d.episodes.length; i++) d.episodes[i].historyKey: i,
    };
    String? lastKey;
    for (final s in states.entries) {
      if (s.value.status == WatchStatus.none) continue;
      final at = s.value.lastWatched!;
      if (lastKey == null || at.isAfter(states[lastKey]!.lastWatched!)) {
        lastKey = s.key;
      }
    }
    final now = DateTime.now();
    final before = lastKey == null
        ? now
        : states[lastKey]!.lastWatched!.subtract(const Duration(minutes: 1));
    final lastIndex = lastKey == null ? -1 : order[lastKey] ?? -1;

    await changeHistory(
      save: [
        for (var i = 0; i < changed.length; i++)
          _watchedRow(
            d,
            view(changed[i]),
            (order[changed[i].historyKey]! < lastIndex ? before : now).add(
              Duration(milliseconds: i),
            ),
          ),
      ],
      undoTo: undoTo,
      message: loc.fic_done_watched(changed.length),
    );
  }

  WatchHistory _watchedRow(SeriesDetail d, EpisodeView e, DateTime at) {
    final previous = _rows[e.historyKey];
    final known = stateOf(e).total;
    final total = known > Duration.zero
        ? known
        : e.duration ??
              (d.episodeRunTime != null
                  ? Duration(minutes: d.episodeRunTime!)
                  : const Duration(minutes: 45));
    return WatchHistory(
      playlistId: AppState.currentPlaylist!.id,
      contentType: ContentType.series,
      streamId: e.historyKey,
      seriesId: e.content.seriesId ?? d.id,
      title: episodeFullTitle(context.loc, d.name, e),
      imagePath: e.image ?? d.poster,
      watchDuration: total,
      totalDuration: total,
      lastWatched: at,
      containerExtension: previous?.containerExtension,
      providerId: previous?.providerId,
    );
  }

  List<EpisodeView> _until(EpisodeView e) {
    final all = detail!.episodes.where((x) => x.isSpecial == e.isSpecial);
    return [...all.takeWhile((x) => x.id != e.id), e];
  }

  Future<void> openEpisodeMenu(EpisodeView raw) async {
    final loc = context.loc;
    final e = view(raw);
    final s = stateOf(e);
    final item = episodeItem(loc, name, e);
    final Download? row = await downloadOf(item);
    if (!mounted) return;
    final d = downloadAction(item, row, onChanged: () {});
    final seasonEpisodes = seasonView(e.season)?.episodes ?? const [];
    final done = seasonEpisodes.every((x) => stateOf(x).isWatched);
    final earlier = _until(e);
    await showDetailMenu(
      context,
      title: episodeName(e),
      subtitle: '$name · ${episodeCode(loc, e.season, e.number)}',
      items: [
        DetailMenuItem(
          id: 'reproducir',
          icon: RensiIcons.play,
          label: s.canResume
              ? loc.fic_resume_from(formatClock(s.position))
              : loc.fic_play,
          onSelected: () => play(raw),
        ),
        if (s.canResume)
          DetailMenuItem(
            id: 'inicio',
            icon: RensiIcons.restart,
            label: loc.fic_from_start,
            onSelected: () => play(raw, fromStart: true),
          ),
        DetailMenuItem(
          id: 'visto',
          icon: s.isWatched ? DetailIcons.markNone : RensiIcons.watched,
          label: s.isWatched
              ? loc.fic_mark_ep_unwatched
              : loc.fic_mark_ep_watched,
          onSelected: () => mark([raw], watched: !s.isWatched),
        ),
        if (earlier.length > 1)
          DetailMenuItem(
            id: 'hasta-aqui',
            icon: DetailIcons.markUntil,
            label: loc.fic_mark_until,
            onSelected: () => mark(earlier, watched: true),
          ),
        DetailMenuItem(
          id: 'temporada',
          icon: DetailIcons.markAll,
          label: done
              ? loc.fic_mark_season_unwatched
              : loc.fic_mark_season_watched,
          onSelected: () => mark(seasonEpisodes, watched: !done),
        ),
        DetailMenuItem(
          id: 'descargar',
          icon: d.icon,
          label: d.label,
          onSelected: d.run,
        ),
        if (DetailServices.instance.externalPlayerSupported)
          DetailMenuItem(
            id: 'externo',
            icon: DetailIcons.external,
            label: loc.open_external_player,
            onSelected: () => openExternal(item, item.name),
          ),
        if (undo != null)
          DetailMenuItem(
            id: 'deshacer',
            icon: DetailIcons.undo,
            label: loc.fic_undo,
            onSelected: undoLast,
          ),
        DetailMenuItem(
          id: 'info',
          icon: RensiIcons.info,
          label: loc.fic_more_info,
          onSelected: () => _openEpisodeInfo(e),
        ),
      ],
    );
  }

  void _openEpisodeInfo(EpisodeView e) => showDetailInfo(
    context,
    title: episodeName(e),
    subtitle: [
      episodeCode(context.loc, e.season, e.number),
      ...episodeFacts(e),
    ].join('  ·  '),
    text: e.plot,
  );

  /// Duración y fecha de emisión, ya con formato.
  List<String> episodeFacts(EpisodeView e) => [
    if (e.duration != null) formatRuntime(context.loc, e.duration!),
    if (e.airDate != null)
      DateFormat.yMMMd(
        Localizations.localeOf(context).toLanguageTag(),
      ).format(e.airDate!),
  ];

  void openSeasonMenu(SeasonView s) {
    final loc = context.loc;
    showDetailMenu(
      context,
      title: seasonName(s.number),
      subtitle: '$name · ${loc.fic_episodes_count(s.episodes.length)}',
      items: [
        if (!seasonWatched(s))
          DetailMenuItem(
            id: 'temporada-vista',
            icon: DetailIcons.markAll,
            label: loc.fic_mark_season_watched,
            onSelected: () => mark(s.episodes, watched: true),
          ),
        if (s.episodes.any((e) => _rows.containsKey(e.historyKey)))
          DetailMenuItem(
            id: 'temporada-no-vista',
            icon: DetailIcons.markNone,
            label: loc.fic_mark_season_unwatched,
            onSelected: () => mark(s.episodes, watched: false),
          ),
        if (undo != null)
          DetailMenuItem(
            id: 'deshacer',
            icon: DetailIcons.undo,
            label: loc.fic_undo,
            onSelected: undoLast,
          ),
      ],
    );
  }

  void openMore() {
    final loc = context.loc;
    final d = detail;
    final u = upNext;
    final regular = [
      for (final e in d?.episodes ?? const <EpisodeView>[])
        if (!e.isSpecial) e,
    ];
    final all = regular.isEmpty ? d?.episodes ?? const [] : regular;
    final done = all.isNotEmpty && all.every((e) => stateOf(e).isWatched);
    showDetailMenu(
      context,
      title: name,
      items: [
        DetailMenuItem(
          id: 'info',
          icon: RensiIcons.info,
          label: loc.fic_more_info,
          onSelected: openInfo,
        ),
        if (undo != null)
          DetailMenuItem(
            id: 'deshacer',
            icon: DetailIcons.undo,
            label: loc.fic_undo,
            onSelected: undoLast,
          ),
        if (credits.isNotEmpty || similar.isNotEmpty)
          DetailMenuItem(
            id: 'reparto',
            icon: DetailIcons.castGroup,
            label: loc.fic_cast_similar,
            onSelected: _openExtras,
          ),
        if (u != null && u.kind == UpNextKind.resume)
          DetailMenuItem(
            id: 'inicio',
            icon: RensiIcons.restart,
            label:
                '${episodeCode(loc, u.episode.season, u.episode.number)}'
                ' · ${loc.fic_from_start}',
            onSelected: () => play(u.episode, fromStart: true),
          ),
        if (all.isNotEmpty && !done)
          DetailMenuItem(
            id: 'serie-vista',
            icon: DetailIcons.markAll,
            label: loc.fic_mark_series_watched,
            onSelected: () => mark(all, watched: true),
          ),
        if (_rows.isNotEmpty)
          DetailMenuItem(
            id: 'serie-no-vista',
            icon: DetailIcons.markNone,
            label: loc.fic_mark_series_unwatched,
            onSelected: () => mark(d!.episodes, watched: false),
          ),
      ],
    );
  }

  void openInfo() {
    final loc = context.loc;
    final d = detail;
    final cast = credits.isNotEmpty
        ? credits.take(12).map((c) => c.name).join(', ')
        : d?.cast;
    showDetailInfo(
      context,
      title: name,
      subtitle: metaTexts().join('  ·  '),
      text: plot,
      facts: [
        if (cast != null) (label: loc.cast, value: cast),
        if (d?.director != null) (label: loc.director, value: d!.director!),
        if (d != null && d.episodes.isNotEmpty)
          (
            label: loc.episodes,
            value: loc.fic_episodes_count(d.episodes.length),
          ),
      ],
    );
  }

  void _openExtras() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => _SeriesExtrasPage(
        title: name,
        credits: credits,
        similar: similar,
        onActor: openActor,
        onSimilar: openSimilar,
      ),
    ),
  );

  Future<void> openGoto([int? firstDigit]) async {
    final list = episodes;
    if (list.isEmpty) return;
    final n = await showGotoEpisode(
      context,
      numbers: [for (final e in list) e.number],
      seasonName: seasonName(list.first.season),
      firstDigit: firstDigit,
    );
    if (n == null || !mounted) return;
    final target = list.firstWhere((e) => e.number == n);
    final tv = _tvKey.currentState;
    if (tv != null) {
      tv.focusEpisode(target);
    } else {
      _touchKey.currentState?.reveal(target);
    }
  }

  final _touchKey = GlobalKey<_SeriesTouchViewState>();

  // --- Pintado ------------------------------------------------------------

  @override
  Widget build(BuildContext context) => RensiScreen(
    child: Builder(
      builder: (context) => RensiFormFactor.of(context).isTv
          ? _SeriesTvView(key: _tvKey, host: this)
          : _SeriesTouchView(key: _touchKey, host: this),
    ),
  );
}

/// Reparto y títulos parecidos. En TV la ficha de serie no tiene sitio para
/// carriles: sus tres columnas son información, temporadas y episodios.
class _SeriesExtrasPage extends StatelessWidget {
  const _SeriesExtrasPage({
    required this.title,
    required this.credits,
    required this.similar,
    required this.onActor,
    required this.onSimilar,
  });

  final String title;
  final List<TmdbCredit> credits;
  final List<ContentItem> similar;
  final ValueChanged<TmdbCredit> onActor;
  final ValueChanged<ContentItem> onSimilar;

  @override
  Widget build(BuildContext context) => RensiScreen(
    child: SafeArea(
      child: Builder(
        builder: (context) {
          final m = RensiMetrics.of(context);
          return _AutofocusFirst(
            child: SingleChildScrollView(
              padding: EdgeInsets.symmetric(vertical: m.marginV),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: m.marginH),
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RensiType.of(context).display,
                    ),
                  ),
                  SizedBox(height: m.sectionGap),
                  if (credits.isNotEmpty)
                    DetailCastSection(credits: credits, onActor: onActor),
                  if (similar.isNotEmpty)
                    DetailSimilarSection(
                      ownerId: title,
                      title: context.loc.fic_similar,
                      items: similar,
                      onOpen: onSimilar,
                    ),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );
}

/// En TV, enfoca lo primero enfocable al abrir la página.
class _AutofocusFirst extends StatefulWidget {
  const _AutofocusFirst({required this.child});
  final Widget child;

  @override
  State<_AutofocusFirst> createState() => _AutofocusFirstState();
}

class _AutofocusFirstState extends State<_AutofocusFirst> {
  final _node = FocusNode(canRequestFocus: false, skipTraversal: true);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !RensiFormFactor.of(context).isTv) return;
      final targets = _node.traversalDescendants;
      if (targets.isNotEmpty) targets.first.requestFocus();
    });
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Focus(focusNode: _node, child: widget.child);
}
