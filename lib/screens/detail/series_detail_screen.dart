import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:rensi_iptv/utils/provider_title.dart';
import 'package:rensi_iptv/screens/trakt/trakt_unmark.dart';
import 'package:rensi_iptv/database/database.dart' show Download;
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/utils/resume_position.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/fichas_icons.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/input/input.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/playback/open/index_ahead.dart';
import 'package:rensi_iptv/screens/detail/detail_actions.dart';
import 'package:rensi_iptv/screens/detail/detail_cast.dart';
import 'package:rensi_iptv/screens/detail/detail_player_page.dart';
import 'package:rensi_iptv/screens/detail/detail_rails.dart';
import 'package:rensi_iptv/screens/detail/detail_services.dart';
import 'package:rensi_iptv/screens/detail/detail_watch_state.dart';
import 'package:rensi_iptv/screens/detail/detail_alma.dart';
import 'package:rensi_iptv/screens/detail/detail_widgets.dart';
import 'package:rensi_iptv/screens/detail/movie_detail_model.dart';
import 'package:rensi_iptv/screens/detail/goto_episode_panel.dart';
import 'package:rensi_iptv/screens/detail/series_detail_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';
import 'package:rensi_iptv/services/discovery/discovery_service.dart';
import 'package:rensi_iptv/widgets/discovery/discovery_rails.dart';
import 'package:rensi_iptv/services/drive/drive_link.dart';
import 'package:rensi_iptv/services/trailer_service.dart';
import 'package:rensi_iptv/widgets/cast/handoff_sheet.dart';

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
  RelatedTitles related = RelatedTitles.none;
  List<ContentItem> versions = const [];

  /// Coincidencia corregida a mano: null = automática, 0 = ninguna.
  int? _match;
  bool canFixMatch = false;

  /// Aviso sobre la columna de información (TV).
  ({String text, bool error})? notice;
  Timer? _noticeTimer;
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
    _noticeTimer?.cancel();
    super.dispose();
  }

  /// En TV el aviso va sobre la columna de información: centrado arriba, donde
  /// lo pone el resto de la app, taparía las temporadas.
  @override
  void toast(String message, {bool error = false}) {
    if (!mounted) return;
    if (!RensiFormFactor.of(context).isTv) {
      super.toast(message, error: error);
      return;
    }
    _noticeTimer?.cancel();
    setState(() => notice = (text: message, error: error));
    _noticeTimer = Timer(
      error ? RensiMotion.toastError : RensiMotion.toast,
      () {
        if (mounted) setState(() => notice = null);
      },
    );
  }

  // --- Carga --------------------------------------------------------------

  Future<void> load() async {
    // Antes que nada: el hueco de la frase se reserva desde el principio.
    await readDetailAlma();
    if (!mounted) return;
    final retry = loads > 0;
    setState(() {
      loads++;
      loading = detail == null;
      enriching = true;
      failed = false;
    });
    final services = DetailServices.instance;
    final item = widget.contentItem;
    try {
      canFixMatch = await services.tmdbConfigured;
      _match = await services.manualMatch(item);
    } catch (_) {
      /* automática */
    }

    final cached = await services.cachedSeries(item);
    if (!mounted) return;
    if (cached != null) await _show(cached);
    if (!mounted) return;
    unawaited(_loadVersions());

    // TMDb a la vez que el panel: con uno colgado, lo demás no espera.
    final enriched = _loadTmdb(detail);
    SeriesDetail? fresh;
    try {
      fresh = await services
          .fetchSeries(item, force: retry)
          .timeout(DetailServices.patience);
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
    if (!mounted) return;
    unawaited(_loadSimilar());
    await enriched;
    if (!mounted) return;
    // El panel puede traer un id que la búsqueda por título no acertó.
    final id = detail?.tmdbId;
    if (_match == null && id != null && id != tmdb?.id) {
      await _loadTmdb(detail);
      if (!mounted) return;
    }
    setState(() => enriching = false);
    final s = season;
    if (s != null) unawaited(_enrichSeason(s));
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

  Future<void> _loadSimilar() async {
    final d = detail;
    final list = await DetailServices.instance.similarSeries(
      widget.contentItem,
      categoryId: d?.categoryId,
      genre: d?.genre,
    );
    if (mounted) setState(() => similar = list);
    final item = widget.contentItem;
    final playlist = AppState.currentPlaylist?.id;
    // «Ninguna es correcta»: no hay de quién sacar parecidos.
    if (!mounted || playlist == null || _match == 0) return;
    final found = await DiscoveryService.instance.relatedTo(
      playlistId: playlist,
      id: item.id,
      series: true,
      locale: Localizations.localeOf(context),
      tmdbId: _match ?? d?.tmdbId ?? tmdb?.id,
    );
    if (mounted) setState(() => related = found);
  }

  Future<void> _loadVersions() async {
    final list = await DetailServices.instance.otherVersions(
      widget.contentItem,
    );
    if (mounted) setState(() => versions = list);
  }

  Future<void> _loadTmdb(SeriesDetail? d) async {
    if (_match == 0) return;
    TmdbDetailResult? result;
    try {
      result = await DetailServices.instance
          .tmdb(
            // Sin ficha guardada, el nombre viene tal cual del proveedor.
            title: d?.query ?? searchTitle(widget.contentItem.name),
            type: TmdbMediaType.tv,
            locale: Localizations.localeOf(context),
            year: yearIn(
              d?.releaseDate ?? widget.contentItem.seriesStream?.releaseDate,
            ),
            tmdbId:
                _match ??
                d?.tmdbId ??
                widget.contentItem.seriesStream?.tmdbId,
          )
          .timeout(DetailServices.patience);
    } catch (_) {
      /* sin TMDb */
    }
    if (!mounted || result == null) return;
    setState(() => tmdb = result);
    final s = season;
    if (s != null) unawaited(_enrichSeason(s));
  }

  @override
  List<String> get trailerKeys => trailerCandidates(
    videos: tmdb?.videos ?? const [],
    language: Localizations.localeOf(context).languageCode,
    panel: _fixed ? null : detail?.trailerKey,
  );

  @override
  bool get trailersLoading => enriching;

  @override
  int? get trailerYear => _year;

  /// El usuario corrigió la coincidencia: los textos del panel son de otra serie.
  bool get _fixed => (_match ?? 0) > 0 && tmdb != null;

  Future<void> _fixMatch() async {
    if (!await fixMatch(TmdbMediaType.tv, tmdb?.id)) return;
    final match = await DetailServices.instance.manualMatch(widget.contentItem);
    if (!mounted) return;
    setState(() {
      _match = match;
      tmdb = null;
      enriching = true;
      _tmdbSeasons.clear();
      _tmdbVersion++;
    });
    await _loadTmdb(detail);
    if (!mounted) return;
    setState(() => enriching = false);
  }

  /// Nombre, sinopsis y fotograma de TMDb para los episodios que no los traen.
  Future<void> _enrichSeason(int number) async {
    final id = _match == 0 ? null : _match ?? detail?.tmdbId ?? tmdb?.id;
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
    setState(() {
      _tmdbSeasons[number] = {for (final e in list) e.number: e};
      _tmdbVersion++;
    });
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
    final other = cleanText(tmdb?.overview);
    return _fixed ? other ?? own : own ?? other;
  }

  String? get backdrop {
    final own =
        detail?.backdrop ??
        firstUrl([widget.contentItem.seriesStream?.backdropPath]);
    final other = cleanText(tmdb?.backdropPath) == null
        ? null
        : tmdb!.backdropUrl;
    return _fixed ? other ?? own : own ?? other;
  }

  String? get poster => firstUrl([
    if (_fixed) tmdb!.posterUrl,
    detail?.poster,
    widget.contentItem.imagePath,
    tmdb?.posterUrl,
  ]);

  List<TmdbCredit> get credits => tmdb?.cast ?? const [];

  double? get rating =>
      (_fixed ? parseRating(tmdb!.voteAverage) : null) ??
      detail?.rating ??
      parseRating(widget.contentItem.seriesStream?.rating) ??
      ((tmdb?.voteAverage ?? 0) > 0 ? tmdb!.voteAverage : null);

  int? get _year => yearIn(
    (_fixed ? tmdb!.releaseDate : null) ??
        detail?.releaseDate ??
        widget.contentItem.seriesStream?.releaseDate ??
        tmdb?.releaseDate,
  );

  List<String> metaTexts() {
    final d = detail;
    final year = _year;
    final seasons = d?.seasons.where((s) => !s.isSpecials).length ?? 0;
    final own =
        cleanGenre(d?.genre ?? widget.contentItem.seriesStream?.genre);
    final other = (tmdb?.genres.isEmpty ?? true)
        ? null
        : tmdb!.genres.join(', ');
    final genre = _fixed ? other ?? own : own ?? other;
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
      UpNextKind.pending => loc.fic_pending_ep(code),
      UpNextKind.rewatch => loc.fic_rewatch_ep(code),
    };
  }

  /// Lo que se sabe de la serie para «Detalles con alma». Recorre todos los
  /// episodios, así que se guarda mientras no cambien el historial, los
  /// episodios ni lo cargado de TMDb (una telenovela tiene 900 capítulos).
  AlmaSerie? _almaFacts;
  (Object?, Object?, Object?, int)? _almaKey;
  int _tmdbVersion = 0;

  AlmaSerie? _facts() {
    final d = detail;
    final u = upNext;
    if (d == null || u == null) return null;
    final key = (d, states, u, _tmdbVersion);
    if (_almaKey == key) return _almaFacts;
    AlmaEp ep(EpisodeView e) {
      final s = stateOf(e);
      final byHand =
          s.isWatched &&
          AlmaHechos.markedByHand(
            _rows[e.historyKey]?.watchDuration,
            _rows[e.historyKey]?.totalDuration,
          );
      // La duración de una fila de «Marcar vista» es simbólica: no vale
      // para dar una hora.
      // Tampoco un total clavado en la simbólica cuando el episodio no trae
      // duración propia (marcado y reabierto unos segundos).
      final own = view(e).duration;
      final trusted =
          s.total > Duration.zero &&
          !byHand &&
          (own != null ||
              !isSymbolicDuration(
                s.total,
                episode: true,
                runTimeMinutes: d.episodeRunTime,
              ));
      final whole = own ?? (trusted ? s.total : null);
      return AlmaEp(
        season: e.season,
        number: e.number,
        watched: s.isWatched,
        left: s.canResume ? (trusted ? s.remaining : null) : whole,
        byHand: byHand,
      );
    }

    final resume = u.kind == UpNextKind.resume;
    _almaKey = key;
    return _almaFacts = AlmaHechos.serie(
      eps: [for (final e in d.episodes) ep(e)],
      next: ep(u.episode),
      resume: resume,
      lastWatched: resume ? stateOf(u.episode).lastWatched : null,
      knownOf: (season) {
        final known = _tmdbSeasons[season];
        return known == null || known.isEmpty ? null : known.keys.toSet();
      },
    );
  }

  /// Las frases de «Detalles con alma» de esta ficha, de la más completa a la
  /// más corta; vacía si no hay nada que decir. La hora se calcula al pintar.
  List<String> get alma => detailAlmaOn
      ? _almaClock.of(context).fichaSerie(_facts())
      : const [];

  final _almaClock = DetailAlmaClock();

  /// Repinta la frase si su hora ya no es la de ahora (el botón principal
  /// recupera el foco, o se vuelve a esta pantalla).
  void refreshAlma() {
    if (mounted && _almaClock.stale(context)) setState(() {});
  }

  /// Avance del episodio a medias, bajo el botón principal.
  Widget? progress({double width = 120}) {
    final u = upNext;
    if (u == null || u.kind != UpNextKind.resume) return null;
    final s = stateOf(u.episode);
    final left = s.remaining;
    if (left == null) return null;
    final rest = formatRemaining(context.loc, left);
    return DetailProgress(
      key: const ValueKey('ficha:progreso'),
      width: width,
      fraction: s.fraction,
      label: context.loc.fic_time_left(rest.n, rest.time),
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
    undo = null;
    final outcome = await openDetailPlayer(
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
      (e) => e.id == outcome.lastId,
      orElse: () => episode,
    );
    selectSeason(last.season);
    _tvKey.currentState?.focusEpisode(last);
    // Salió antes de que se viera nada: quizá no había nada que ver.
    if (outcome.gone ||
        (outcome.started == false &&
            await DetailServices.instance.isGone(last.content))) {
      if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
      await showGoneDialog(context, episodeItem(loc, d.name, view(last)));
    }
  }

  /// Envía a la TV desde [episode] con el resto de la serie en cola.
  Future<void> sendToTv(EpisodeView episode) async {
    final d = detail;
    if (d == null) return;
    final loc = context.loc;
    final meta = castMetaOf(
      title: name,
      plot: plot,
      year: yearIn(d.releaseDate ?? tmdb?.releaseDate),
      tmdbId: _fixed ? tmdb?.id : d.tmdbId ?? tmdb?.id,
      posterPath: tmdb?.posterPath,
      credits: credits,
    );
    final queue = playbackQueue(d.episodes, episode);
    await castFromDetail(
      context,
      [
        for (final e in queue)
          episodeCastMedia(
            view(e),
            title: episodeFullTitle(loc, d.name, view(e)),
            series: d.name,
            seriesId: d.id,
            meta: meta,
          ),
      ],
      queue.indexWhere((e) => e.id == episode.id),
    );
  }

  /// El primer episodio sin ver de [s]; vista entera, el primero.
  void sendSeasonToTv(SeasonView s) => sendToTv(
    s.episodes.firstWhere(
      (e) => !stateOf(e).isWatched,
      orElse: () => s.episodes.first,
    ),
  );

  /// Baja los episodios de [s] que aún no están en Descargas.
  Future<void> downloadSeason(SeasonView s) async {
    final loc = context.loc;
    final pending = <ContentItem>[];
    for (final e in s.episodes) {
      final item = episodeItem(loc, name, view(e));
      final row = await downloadOf(item);
      if (row == null || row.status == 'failed') pending.add(item);
    }
    if (!mounted) return;
    if (pending.isEmpty) {
      toast(loc.fic_download_have_all);
      return;
    }
    final ok = await confirmDetail(
      context,
      title: loc.fic_download_confirm(pending.length),
      body: loc.fic_download_confirm_body,
      confirm: loc.fic_download,
    );
    if (!ok || !mounted) return;
    // Se consulta el tamaño de cada uno: en una temporada larga, tarda.
    toast(loc.fic_download_preparing);
    try {
      final added = await DetailServices.instance.downloadAll(context, pending);
      if (added == null || !mounted) return;
      added == 0
          ? toast(loc.fic_action_failed, error: true)
          : toast(loc.fic_download_queued(added));
    } catch (e) {
      debugPrint('Descargar temporada: ${scrubCredentials(e)}');
      if (mounted) toast(loc.fic_action_failed, error: true);
    }
  }

  DetailMenuItem _downloadSeasonItem(SeasonView s) => DetailMenuItem(
    id: 'descargar-temporada',
    icon: RensiIcons.download,
    label: context.loc.fic_download_season,
    onSelected: () => downloadSeason(s),
  );

  /// Marca o desmarca [targets]. Pide confirmación si son más de diez, salvo con
  /// [confirm] falso: marcar una temporada dice ya lo que abarca y se deshace.
  Future<void> mark(
    List<EpisodeView> targets, {
    required bool watched,
    bool confirm = true,
  }) async {
    final d = detail;
    if (d == null) return;
    final loc = context.loc;
    final changed = [
      for (final e in targets)
        if (watched ? !stateOf(e).isWatched : _rows.containsKey(e.historyKey))
          e,
    ];
    if (changed.isEmpty) return;
    var inTrakt = false, asked = false;
    if (!watched) {
      final answer = await askTraktUnmark(
        context,
        () async => [for (final e in changed) _rows[e.historyKey]!],
        lead: changed.length > 1
            ? loc.fic_confirm_unwatched(changed.length)
            : null,
      );
      if (answer == null || !mounted) return;
      (:inTrakt, :asked) = answer;
    }
    // Una sola pregunta: la de Trakt ya dice cuántos son y deja cancelar.
    if (!asked && confirm && changed.length > 10) {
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
        inTrakt: inTrakt,
        delete: [for (final e in changed) e.historyKey],
        undoTo: undoTo,
        message: loc.fic_done_unwatched(changed.length),
      );
      return;
    }

    // Marcar capítulos ANTERIORES al que se está viendo no debe mover «el que
    // toca»: esas filas se fechan justo antes de la última que manda. Con un
    // episodio a medias, ninguno lo mueve, tampoco los posteriores.
    final current = upNext;
    final halfway =
        current?.kind == UpNextKind.resume &&
        !changed.any((e) => e.id == current!.episode.id);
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
            (halfway || order[changed[i].historyKey]! < lastIndex
                    ? before
                    : now)
                .add(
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
                  : kUnknownEpisodeDuration);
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
        if (canCastFrom(context))
          DetailMenuItem(
            id: 'enviar-tv',
            icon: RensiIcons.cast,
            label: loc.cast_to_tv,
            onSelected: () => sendToTv(raw),
          ),
        if (canHandoff(e.content))
          DetailMenuItem(
            id: 'enviar-aparato',
            icon: RensiIcons.cast,
            label: handoffSendLabel(loc),
            onSelected: () => sendFromDetail(
              context,
              e.content,
              posMs: s.canResume ? s.position.inMilliseconds : 0,
              seriesTitle: name,
              seriesId: detail?.id,
              episode: e.number,
            ),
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
          onSelected: () =>
              mark(seasonEpisodes, watched: !done, confirm: done),
        ),
        if (s.canResume)
          DetailMenuItem(
            id: 'inicio',
            icon: RensiIcons.restart,
            label: loc.fic_from_start,
            onSelected: () => play(raw, fromStart: true),
          ),
        if (!DriveLink.isDrive(item.url))
          DetailMenuItem(
            id: 'descargar',
            icon: d.icon,
            label: d.label,
            onSelected: d.run,
          ),
        if (!DriveLink.isDrive(item.url))
          _downloadSeasonItem(seasonView(e.season)!),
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
        if (canCastFrom(context))
          DetailMenuItem(
            id: 'enviar-temporada',
            icon: RensiIcons.cast,
            label: loc.cst_send_season,
            onSelected: () => sendSeasonToTv(s),
          ),
        if (!seasonWatched(s))
          DetailMenuItem(
            id: 'temporada-vista',
            icon: DetailIcons.markAll,
            label: loc.fic_mark_season_watched,
            onSelected: () => mark(s.episodes, watched: true, confirm: false),
          ),
        if (s.episodes.any((e) => _rows.containsKey(e.historyKey)))
          DetailMenuItem(
            id: 'temporada-no-vista',
            icon: DetailIcons.markNone,
            label: loc.fic_mark_season_unwatched,
            onSelected: () => mark(s.episodes, watched: false),
          ),
        if (!s.episodes.any((e) => DriveLink.isDrive(e.content.url)))
          _downloadSeasonItem(s),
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
        ...shareItem(
          year: _year,
          series: true,
          tmdbId: _match == 0
              ? null
              : _match ??
                    d?.tmdbId ??
                    widget.contentItem.seriesStream?.tmdbId ??
                    tmdb?.id,
        ),
        ...groupItem(
          series: true,
          tmdbId: _match == 0
              ? null
              : _match ??
                    d?.tmdbId ??
                    widget.contentItem.seriesStream?.tmdbId ??
                    tmdb?.id,
          year: _year,
          tmdb: tmdb,
        ),
        if (undo != null)
          DetailMenuItem(
            id: 'deshacer',
            icon: DetailIcons.undo,
            label: loc.fic_undo,
            onSelected: undoLast,
          ),
        if (credits.isNotEmpty ||
            similar.isNotEmpty ||
            !related.isEmpty ||
            versions.isNotEmpty)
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
        if (canFixMatch)
          DetailMenuItem(
            id: 'coincidencia',
            icon: DetailIcons.fixMatch,
            label: loc.fic_fix_match,
            onSelected: _fixMatch,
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
        related: related,
        versions: versions,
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
  Widget build(BuildContext context) => RemoteActionScope(
    onlyWithFocus: true,
    actions: {
      RensiAction.markWatched: _remoteMarkWatched,
      RensiAction.toggleMyList: (_) {
        unawaited(toggleFavorite());
        return true;
      },
    },
    child: RensiScreen(
      child: Builder(
        builder: (context) => RensiFormFactor.of(context).isTv
            ? _SeriesTvView(key: _tvKey, host: this)
            : _SeriesTouchView(key: _touchKey, host: this),
      ),
    ),
  );

  /// Botón del mando: el episodio enfocado; en otro sitio de la ficha, nada.
  bool _remoteMarkWatched(RemoteContextInfo _) {
    final tile = FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<_EpisodeTile>();
    if (tile == null) return false;
    unawaited(
      mark([tile.episode], watched: !stateOf(tile.episode).isWatched),
    );
    return true;
  }
}

/// Reparto y títulos parecidos. En TV la ficha de serie no tiene sitio para
/// carriles: sus tres columnas son información, temporadas y episodios.
class _SeriesExtrasPage extends StatelessWidget {
  const _SeriesExtrasPage({
    required this.title,
    required this.credits,
    required this.similar,
    required this.related,
    required this.versions,
    required this.onActor,
    required this.onSimilar,
  });

  final String title;
  final List<TmdbCredit> credits;
  final List<ContentItem> similar, versions;
  final RelatedTitles related;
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
                  if (versions.isNotEmpty)
                    DetailVersionsSection(items: versions, onOpen: onSimilar),
                  if (credits.isNotEmpty)
                    DetailCastSection(credits: credits, onActor: onActor),
                  if (similar.isNotEmpty || !related.isEmpty)
                    DetailKeys(
                      trapVertical: false,
                      child: RelatedRails(
                        id: title,
                        series: true,
                        initial: related,
                        fallback: similar.isEmpty
                            ? null
                            : DetailSimilarSection(
                                ownerId: title,
                                title: context.loc.fic_similar,
                                items: similar,
                                onOpen: onSimilar,
                              ),
                      ),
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
