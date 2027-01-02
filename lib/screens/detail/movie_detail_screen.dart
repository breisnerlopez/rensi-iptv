import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:rensi_iptv/utils/provider_title.dart'
    show cleanGenre, cleanGroupName;
import 'package:rensi_iptv/screens/trakt/trakt_unmark.dart';
import 'package:rensi_iptv/database/database.dart' show Download;
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/utils/resume_position.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/fichas_icons.dart';
import 'package:rensi_iptv/input/input.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/category_type.dart';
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
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/discovery/discovery_service.dart';
import 'package:rensi_iptv/widgets/discovery/discovery_rails.dart';
import 'package:rensi_iptv/services/drive/drive_link.dart';
import 'package:rensi_iptv/services/trailer_service.dart';
import 'package:rensi_iptv/widgets/cast/handoff_sheet.dart';

/// Ficha de película para TV, teléfono y tableta.
///
/// Se pinta al instante con lo que trae la tarjeta y se completa por capas:
/// historial, `get_vod_info` y TMDb. Los botones funcionan desde el primer
/// fotograma y no se mueven al llegar los datos.
class MovieDetailScreen extends StatefulWidget {
  const MovieDetailScreen({
    super.key,
    required this.contentItem,
    this.gone = false,
  });

  final ContentItem contentItem;

  /// Se llega aquí porque el proveedor ya no tiene el archivo.
  final bool gone;

  @override
  State<MovieDetailScreen> createState() => _MovieDetailScreenState();
}

class _MovieDetailScreenState extends State<MovieDetailScreen>
    with DetailActions {
  /// Ancho del texto y de los botones en TV. A su derecha, el póster o el fondo.
  static const double _textWidth = 520;
  static const double _actionsWidth = 640;
  static const Size _backdropSize = Size(640, 360);
  static const Size _posterSize = Size(240, 360);

  final _primary = FocusNode(debugLabel: 'ficha:principal');
  late final IndexAhead _ahead;
  final _playRow = FocusNode(
    debugLabel: 'ficha:reproducción',
    canRequestFocus: false,
    skipTraversal: true,
  );
  final _actionRow = FocusNode(
    debugLabel: 'ficha:acciones',
    canRequestFocus: false,
    skipTraversal: true,
  );
  final _scroll = ScrollController();

  late MovieDetail _movie = MovieDetail.from(widget.contentItem);
  Map<String, dynamic>? _info;
  TmdbDetailResult? _tmdb;

  /// Coincidencia corregida a mano: null = automática, 0 = ninguna.
  int? _match;
  List<ContentItem> _versions = const [];
  late bool _gone = widget.gone;
  bool _checking = false;
  WatchHistory? _history;
  Download? _download;
  List<ContentItem> _similar = const [];
  RelatedTitles _related = RelatedTitles.none;
  String? _category;
  bool _loading = true;
  bool _started = false;
  bool _canFixMatch = false;
  StreamSubscription<dynamic>? _historySub;
  Timer? _downloadPoll;

  @override
  ContentItem get detailItem => widget.contentItem;
  @override
  String get detailTitle => _movie.title;

  @override
  List<String> get trailerKeys => trailerCandidates(
    videos: _tmdb?.videos ?? const [],
    language: Localizations.localeOf(context).languageCode,
    // Con la coincidencia corregida, el del panel es de otra película.
    panel: (_match ?? 0) > 0 ? null : _movie.trailerKey,
  );

  @override
  bool get trailersLoading => _loading;

  @override
  int? get trailerYear => _movie.year;

  String get _historyKey => DetailPlayerPage.historyKeyOf(widget.contentItem);
  WatchState get _watch => WatchState.of(_history);

  @override
  void initState() {
    super.initState();
    initDetailActions();
    _ahead = IndexAhead(_primary, () => _gone ? null : widget.contentItem.url,
        item: () => widget.contentItem);
    _primary.addListener(_refreshAlma);
    _loadHistory();
    _loadDownload();
    _historySub = EventBus()
        .on<dynamic>('history_changed')
        .listen((_) => _loadHistory());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    unawaited(_loadDetails(Localizations.localeOf(context)));
  }

  @override
  void dispose() {
    disposeDetailActions();
    _historySub?.cancel();
    _downloadPoll?.cancel();
    _ahead.dispose();
    _primary.dispose();
    _playRow.dispose();
    _actionRow.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// La hora de fin se calcula al pintar y no hay temporizador: se refresca
  /// cuando el botón principal recupera el foco (también al volver de otra
  /// pantalla).
  void _refreshAlma() {
    if (mounted && _primary.hasFocus) _staleAlma();
  }

  void _staleAlma() {
    if (mounted && _almaClock.stale(context)) setState(() {});
  }

  final _almaClock = DetailAlmaClock();

  Future<void> _loadHistory() async {
    // Antes que el historial: el hueco de la frase no espera a nadie.
    final was = detailAlmaOn;
    await readDetailAlma();
    if (mounted && was != detailAlmaOn) setState(() {});
    try {
      final h = await DetailServices.instance.history(_historyKey);
      if (mounted) setState(() => _history = h);
    } catch (_) {
      /* sin historial: se ofrece reproducir */
    }
  }

  /// El panel y TMDb a la vez: uno lento no retrasa al otro. Pasada la
  /// paciencia, la ficha se queda con lo que haya.
  Future<void> _loadDetails(Locale locale) async {
    final services = DetailServices.instance;
    final item = widget.contentItem;
    unawaited(_loadVersions());
    try {
      _canFixMatch = await services.tmdbConfigured;
      _match = await services.manualMatch(item);
    } catch (_) {
      /* automática */
    }
    if (!mounted) return;
    await Future.wait([_loadInfo(), _loadTmdb(locale)]);
    // El panel puede traer un id que la búsqueda por título no acertó.
    final panelId = _match == null ? _movieFrom(null).tmdbId : null;
    if (mounted && panelId != null && panelId != _tmdb?.id) {
      await _loadTmdb(locale, id: panelId);
    }
    if (mounted) setState(() => _loading = false);
  }

  MovieDetail _movieFrom(TmdbDetailResult? tmdb) => MovieDetail.from(
    widget.contentItem,
    vodInfo: _info,
    tmdb: tmdb,
    preferTmdb: (_match ?? 0) > 0,
  );

  void _rebuildMovie() {
    if (!mounted) return;
    setState(() => _movie = _movieFrom(_tmdb));
  }

  Future<void> _loadInfo() async {
    final services = DetailServices.instance;
    final item = widget.contentItem;
    try {
      _info = await services.vodInfo(item).timeout(DetailServices.patience);
    } catch (_) {
      /* la ficha se queda con lo de la tarjeta */
    }
    if (!mounted) return;
    _rebuildMovie();
    unawaited(_loadSimilar());
    final panelId = _movieFrom(null).tmdbId;
    if (_match == null &&
        panelId != null &&
        item.vodStream?.tmdbId != panelId) {
      unawaited(services.persistMovieTmdbId(item, panelId));
    }
  }

  Future<void> _loadTmdb(Locale locale, {int? id}) async {
    if (_match == 0) return;
    final base = _movieFrom(null);
    try {
      final found = await DetailServices.instance
          .tmdb(
            title: widget.contentItem.name,
            type: TmdbMediaType.movie,
            locale: locale,
            year: base.year,
            tmdbId: _match ?? id ?? widget.contentItem.vodStream?.tmdbId,
          )
          .timeout(DetailServices.patience);
      if (found != null) _tmdb = found;
    } catch (_) {
      /* sin TMDb */
    }
    _rebuildMovie();
  }

  /// La elección vive solo en las preferencias. Escrita además en el catálogo,
  /// «Volver a la automática» la encontraría allí y seguiría mandando.
  Future<void> _fixMatch() async {
    if (!await fixMatch(TmdbMediaType.movie, _tmdb?.id)) return;
    setState(() {
      _tmdb = null;
      _loading = true;
    });
    if (!mounted) return;
    await _loadDetails(Localizations.localeOf(context));
  }

  Future<void> _loadVersions() async {
    final list = await DetailServices.instance.otherVersions(
      widget.contentItem,
    );
    if (mounted) setState(() => _versions = list);
  }

  Future<void> _loadSimilar() async {
    final item = widget.contentItem;
    final categoryId = item.vodStream?.categoryId ?? item.m3uItem?.categoryId;
    final similar = await DetailServices.instance.similarMovies(
      item,
      genre: _movie.genre,
    );
    final category = await DetailServices.instance.categoryName(
      categoryId,
      CategoryType.vod,
    );
    if (mounted) {
      setState(() {
        _similar = similar;
        _category = category == null ? null : cleanGroupName(category);
      });
    }
    // «Ninguna es correcta»: no hay de quién sacar parecidos.
    final playlist = AppState.currentPlaylist?.id;
    if (!mounted || playlist == null || _match == 0) return;
    final related = await DiscoveryService.instance.relatedTo(
      playlistId: playlist,
      id: item.id,
      series: false,
      locale: Localizations.localeOf(context),
      tmdbId: _movie.tmdbId,
    );
    if (mounted) setState(() => _related = related);
  }

  Future<void> _loadDownload() async {
    final row = await downloadOf(widget.contentItem);
    if (!mounted) return;
    setState(() => _download = row);
    _downloadPoll?.cancel();
    if (row != null &&
        (row.status == 'downloading' || row.status == 'queued')) {
      _downloadPoll = Timer(const Duration(seconds: 2), _loadDownload);
    }
  }

  // --- Acciones -----------------------------------------------------------

  Future<void> _play({bool fromStart = false}) async {
    if (_checking) return;
    if (_gone) {
      // Ya falló: antes de volver a un reproductor en negro, se pregunta.
      setState(() => _checking = true);
      final still = await DetailServices.instance.isGone(widget.contentItem);
      if (!mounted) return;
      setState(() {
        _checking = false;
        _gone = still;
      });
      if (still) {
        toast(context.loc.fic_gone_movie, error: true);
        return;
      }
    }
    undo = null;
    final outcome = await openDetailPlayer(
      context,
      item: widget.contentItem,
      queue: [widget.contentItem],
      fromStart: fromStart,
    );
    if (!mounted) return;
    if (outcome.gone) setState(() => _gone = true);
    await _loadHistory();
    if (!mounted) return;
    focusExplicitly(_primary);
    // Salió antes de que se viera nada: quizá no había nada que ver.
    if (!outcome.gone && outcome.started == false) {
      final gone = await DetailServices.instance.isGone(widget.contentItem);
      if (mounted && gone) setState(() => _gone = true);
    }
  }

  Future<void> _sendToTv() async {
    if (_gone) {
      toast(context.loc.fic_gone_movie, error: true);
      return;
    }
    final media = movieCastMedia(
      widget.contentItem,
      title: _movie.title,
      meta: castMetaOf(
        title: _movie.title,
        plot: _movie.plot,
        year: _movie.year,
        tmdbId: _movie.tmdbId,
        posterPath: _tmdb?.posterPath,
        credits: _movie.credits,
      ),
    );
    await castFromDetail(context, [media], 0);
  }

  Future<void> _toggleWatched() async {
    final loc = context.loc;
    final previous = _history;
    final restore = HistoryUndo(
      restore: [if (previous != null) previous],
      delete: [if (previous == null) _historyKey],
    );
    if (_watch.isWatched) {
      final answer = await askTraktUnmark(
        context,
        () async => [if (previous != null) previous],
      );
      if (answer == null || !mounted) return;
      await changeHistory(
        inTrakt: answer.inTrakt,
        delete: [_historyKey],
        undoTo: restore,
        message: loc.fic_done_unwatched(1),
      );
    } else {
      final total = _watch.total > Duration.zero
          ? _watch.total
          : _movie.duration ?? kUnknownDurationDetail;
      await changeHistory(
        save: [
          WatchHistory(
            playlistId: AppState.currentPlaylist!.id,
            contentType: ContentType.vod,
            streamId: _historyKey,
            title: widget.contentItem.name,
            imagePath: widget.contentItem.imagePath,
            watchDuration: total,
            totalDuration: total,
            lastWatched: DateTime.now(),
            containerExtension: previous?.containerExtension,
            providerId: previous?.providerId,
          ),
        ],
        undoTo: restore,
        message: loc.fic_done_watched(1),
      );
    }
  }

  Future<void> _removeFromHistory() async {
    final previous = _history;
    if (previous == null) return;
    await changeHistory(
      delete: [_historyKey],
      undoTo: HistoryUndo(restore: [previous]),
      message: context.loc.fic_history_removed,
      change: HistoryChange.other,
    );
  }

  void _openInfo() {
    final loc = context.loc;
    final tech = _movie.tech;
    final added = widget.contentItem.vodStream?.createdAt;
    String? join(List<String?> parts) {
      final l = [
        for (final p in parts)
          if (p != null) p,
      ];
      return l.isEmpty ? null : l.join(' · ');
    }

    final facts = <(String, String?)>[
      (loc.director, _movie.director),
      (
        loc.cast,
        _movie.credits.isNotEmpty
            ? _movie.credits.take(12).map((c) => c.name).join(', ')
            : _movie.cast,
      ),
      (loc.fic_country, _movie.country),
      (
        loc.fic_video,
        join([
          if (tech.width != null && tech.height != null)
            '${tech.width}×${tech.height}',
          tech.videoCodecLabel,
          if (tech.bitrateKbps != null)
            '${(tech.bitrateKbps! / 1000).toStringAsFixed(1)} Mbps',
        ]),
      ),
      (
        loc.fic_audio,
        join([
          tech.audioLanguage?.toUpperCase(),
          tech.audioCodecLabel,
          tech.channelsLabel,
        ]),
      ),
      (loc.fic_container, tech.container?.toUpperCase()),
      (
        loc.fic_added,
        added == null
            ? null
            : DateFormat.yMMMMd(
                Localizations.localeOf(context).toLanguageTag(),
              ).format(added),
      ),
    ];
    showDetailInfo(
      context,
      title: _movie.title,
      subtitle: _metaTexts().join('  ·  '),
      text: _movie.plot,
      facts: [
        for (final (label, value) in facts)
          if (value != null) (label: label, value: value),
      ],
    );
  }

  void _openMore() {
    final loc = context.loc;
    showDetailMenu(
      context,
      title: _movie.title,
      items: [
        DetailMenuItem(
          id: 'info',
          icon: RensiIcons.info,
          label: loc.fic_more_info,
          onSelected: _openInfo,
        ),
        ...shareItem(
          year: _movie.year,
          series: false,
          tmdbId: _match == 0 ? null : _movie.tmdbId,
        ),
        ...groupItem(
          series: false,
          tmdbId: _match == 0 ? null : _match ?? _movie.tmdbId,
          year: _movie.year,
          tmdb: _tmdb,
        ),
        if (undo != null)
          DetailMenuItem(
            id: 'deshacer',
            icon: DetailIcons.undo,
            label: loc.fic_undo,
            onSelected: undoLast,
          ),
        if (_canFixMatch)
          DetailMenuItem(
            id: 'coincidencia',
            icon: DetailIcons.fixMatch,
            label: loc.fic_fix_match,
            onSelected: _fixMatch,
          ),
        if (!RensiFormFactor.of(context).isTv &&
            canHandoff(widget.contentItem))
          DetailMenuItem(
            id: 'enviar-aparato',
            icon: RensiIcons.cast,
            label: loc.env_send_to,
            onSelected: _sendToDevice,
          ),
        if (DetailServices.instance.externalPlayerSupported)
          DetailMenuItem(
            id: 'externo',
            icon: DetailIcons.external,
            label: loc.open_external_player,
            onSelected: () => openExternal(widget.contentItem, _movie.title),
          ),
        if (_history != null)
          DetailMenuItem(
            id: 'historial',
            icon: DetailIcons.removeHistory,
            label: loc.fic_remove_history,
            onSelected: _removeFromHistory,
          ),
      ],
    );
  }

  String? _downloadStatus() {
    final d = _download;
    if (d == null) return null;
    if (d.status == 'complete') return context.loc.fic_downloaded;
    final total = d.totalBytes;
    if (d.status == 'downloading' && total != null && total > 0) {
      return context.loc.fic_downloading(
        (d.bytesDownloaded * 100 / total).round(),
      );
    }
    return null;
  }

  // --- Piezas -------------------------------------------------------------

  List<String> _metaTexts() => [
    if (_movie.year != null) '${_movie.year}',
    if (_movie.duration != null) formatRuntime(context.loc, _movie.duration!),
    ?cleanGenre(_movie.genre),
  ];

  Widget _meta({WrapAlignment alignment = WrapAlignment.start}) =>
      DetailMetaLine(
        rating: _movie.rating,
        texts: _metaTexts(),
        alignment: alignment,
        badges: [
          if (_movie.ageRating != null) _movie.ageRating!,
          ..._movie.badges,
          if (_movie.tech.channelsLabel == '5.1' ||
              _movie.tech.channelsLabel == '7.1')
            _movie.tech.channelsLabel!,
        ],
      );

  String get _primaryLabel {
    final loc = context.loc;
    if (_watch.canResume) {
      final left = _watch.remaining;
      if (left == null) return loc.fic_resume_from(formatClock(_watch.position));
      final rest = formatRemaining(loc, left);
      return loc.fic_resume_left(rest.n, rest.time);
    }
    return _watch.isWatched ? loc.fic_watch_again : loc.fic_play;
  }

  /// La frase de «Detalles con alma» de esta ficha: una o ninguna. Se calcula
  /// al pintar, con el historial que ya está cargado.
  List<String> get _alma {
    if (!detailAlmaOn || _gone) return const [];
    final w = _watch;
    final h = _history;
    final byHand = AlmaHechos.markedByHand(h?.watchDuration, h?.totalDuration);
    // La duración de una fila de «Marcar vista» es simbólica (1 h, o 1 min en
    // el catálogo): con ella la hora de fin sería falsa. Sin duración en la
    // ficha, tampoco se fía de un total clavado en una de las simbólicas.
    final known = _movie.duration;
    final own =
        w.total > Duration.zero &&
        !byHand &&
        (known != null || !isSymbolicDuration(w.total));
    final total = own ? w.total : known;
    return _almaClock.of(context).fichaPelicula(
      watched: w.isWatched,
      resume: w.canResume,
      // Vista y no a medias: el botón la empieza de cero.
      left: w.canResume ? (own ? w.remaining : null) : total,
      lastWatched: w.lastWatched,
      watchedAt: h?.watchedAt,
      byHand: byHand,
    );
  }

  Widget _primaryButton({bool expand = false}) => detailAlmaHint(
    _alma,
    RensiButton(
      key: const ValueKey('f:ficha:reproducir'),
      icon: _watch.isWatched ? RensiIcons.restart : RensiIcons.play,
      label: _primaryLabel,
      style: RensiButtonStyle.primary,
      loading: _checking,
      expand: expand,
      autofocus: true,
      focusNode: _primary,
      onPressed: _play,
    ),
  );

  Widget? _progress({double width = 160, bool tight = false}) {
    if (!_watch.canResume || _watch.total <= Duration.zero) return null;
    return DetailProgress(
      key: const ValueKey('ficha:progreso'),
      fraction: _watch.fraction,
      // Lo que queda ya lo dice el botón.
      // Con letra grande no cabe a la izquierda del póster.
      label: tight
          ? null
          : '${formatClock(_watch.position)} / ${formatClock(_watch.total)}',
      width: width,
    );
  }

  Widget _credits({int maxLines = 1}) => DetailCredits(
    director: _movie.director,
    cast: _movie.credits.isEmpty ? _movie.cast : null,
    warning: _gone ? context.loc.fic_gone_movie : null,
    maxLines: maxLines,
  );

  Widget _versionsSection() =>
      DetailVersionsSection(items: _versions, onOpen: openSimilar);

  Widget _castSection() =>
      DetailCastSection(credits: _movie.credits, onActor: openActor);

  bool get _hasSimilar => _similar.isNotEmpty || !_related.isEmpty;

  /// Saga y similares según TMDb; sin ellos, los de la misma categoría.
  Widget _similarSection() => DetailKeys(
    trapVertical: false,
    child: RelatedRails(
      id: widget.contentItem.id,
      series: false,
      initial: _related,
      fallback: _similar.isEmpty
          ? null
          : DetailSimilarSection(
              ownerId: widget.contentItem.id,
              title: _category == null
                  ? context.loc.fic_similar
                  : '${context.loc.fic_similar} · $_category',
              items: _similar,
              onOpen: openSimilar,
            ),
    ),
  );

  @override
  Widget build(BuildContext context) => RemoteActionScope(
    onlyWithFocus: true,
    actions: {
      RensiAction.markWatched: (_) {
        unawaited(_toggleWatched());
        return true;
      },
      RensiAction.toggleMyList: (_) {
        unawaited(toggleFavorite());
        return true;
      },
    },
    child: RensiScreen(
      child: Builder(
        builder: (context) => RensiFormFactor.of(context).isTv
            ? _buildTv(context)
            : _buildTouch(context),
      ),
    ),
  );

  // --- TV -----------------------------------------------------------------

  Widget _buildTv(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final m = RensiMetrics.of(context);
    final loc = context.loc;
    final screen = MediaQuery.sizeOf(context);

    final text = SizedBox(
      width: _textWidth,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            loc.fic_movie_kicker.toUpperCase(),
            style: t.caption.weight(700).copyWith(color: c.accentText),
          ),
          const SizedBox(height: 6),
          Semantics(
            header: true,
            child: Text(
              _movie.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: t.display,
            ),
          ),
          const SizedBox(height: 10),
          ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: linesHeight(context, t.label, 1),
            ),
            child: _meta(),
          ),
          const SizedBox(height: 10),
          // ABAJO va siempre a la acción principal: por geometría caería en el
          // botón que quede bajo el centro del texto.
          CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                  focusExplicitly(_primary),
            },
            child: DetailSynopsis(
              text: _movie.plot,
              maxLines: 4,
              reserve: true,
              style: t.bodyLarge,
              loading: _loading,
              onOpen: _openInfo,
            ),
          ),
          const SizedBox(height: 8),
          // Alto fijo: al llegar los datos no se mueve nada.
          ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: linesHeight(context, t.label, 1),
            ),
            child: _credits(),
          ),
        ],
      ),
    );

    final hero = RensiFocusSection(
      // Al volver a los botones, la ficha entera desde arriba.
      reveal: const RensiReveal.anchorTop(0),
      child: Padding(
        padding: EdgeInsetsDirectional.only(
          start: m.marginH,
          top: m.marginV,
          bottom: 20,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            text,
            const SizedBox(height: 14),
            _tvPlayRow(),
            SizedBox(
              width: _actionsWidth,
              child: DetailAlmaLine(
                _alma,
                onReturn: _staleAlma,
                lines: 1,
                padding: const EdgeInsets.only(top: 6),
              ),
            ),
            const SizedBox(height: 8),
            _tvActionRow(),
          ],
        ),
      ),
    );

    final backdrop = _movie.backdrop;
    return SingleChildScrollView(
      controller: _scroll,
      padding: EdgeInsets.only(bottom: m.marginV),
      child: Stack(
        children: [
          // Fondo si lo hay; si no, el póster nítido a la derecha. Nunca un
          // póster estirado y desenfocado a pantalla completa.
          if (backdrop != null)
            PositionedDirectional(
              key: const ValueKey('ficha:fondo'),
              end: 0,
              top: 0,
              width: _backdropSize.width,
              height: _backdropSize.height,
              child: DetailBackdrop(
                url: backdrop,
                // El texto entra en la imagen: opaca hasta donde acaba.
                textUntil:
                    (m.marginH +
                        _textWidth -
                        (screen.width - _backdropSize.width)) /
                    _backdropSize.width,
              ),
            )
          else
            PositionedDirectional(
              key: const ValueKey('ficha:poster'),
              end: m.marginH,
              top: m.marginV,
              child: DetailImage(
                url: _movie.poster,
                width: _posterSize.width,
                height: _posterSize.height,
                fallbackTitle: _movie.title,
              ),
            ),
          // Todo el ancho, haya carriles o no: el fondo y el póster se anclan al
          // borde de este `Stack`.
          ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: double.infinity,
              minHeight: m.marginV + _posterSize.height,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                hero,
                if (_versions.isNotEmpty) _versionsSection(),
                if (_movie.credits.isNotEmpty) _castSection(),
                if (_hasSimilar) _similarSection(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Dos filas que se recorren como una sola en orden de lectura: DERECHA en el
  /// último botón de la primera sigue por la segunda.
  Widget _tvRow({
    required FocusNode node,
    required List<Widget> children,
    VoidCallback? onLeft,
    VoidCallback? onRight,
    required LogicalKeyboardKey acrossKey,
    required VoidCallback across,
  }) => SizedBox(
    width: _actionsWidth,
    child: CallbackShortcuts(
      bindings: {SingleActivator(acrossKey): across},
      child: DetailKeys(
        node: node,
        trapVertical: false,
        onLeft: onLeft,
        onRight: onRight,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          child: Row(
            children: [
              for (final (i, w) in children.indexed) ...[
                if (i > 0) const SizedBox(width: 8),
                w,
              ],
            ],
          ),
        ),
      ),
    ),
  );

  void _focusFirst(FocusNode row) {
    final nodes = row.traversalDescendants;
    if (nodes.isNotEmpty) focusExplicitly(nodes.first);
  }

  void _focusLast(FocusNode row) {
    final nodes = row.traversalDescendants;
    if (nodes.isNotEmpty) focusExplicitly(nodes.last);
  }

  Widget _tvPlayRow() {
    final progress = _progress(
      width: 100,
      tight: MediaQuery.textScalerOf(context).scale(10) > 11,
    );
    return _tvRow(
      node: _playRow,
      onRight: () => _focusFirst(_actionRow),
      acrossKey: LogicalKeyboardKey.arrowDown,
      across: () => _focusFirst(_actionRow),
      children: [
        _primaryButton(),
        if (_watch.canResume)
          RensiButton(
            key: const ValueKey('f:ficha:inicio'),
            label: context.loc.fic_from_start,
            onPressed: () => _play(fromStart: true),
          ),
        if (progress != null)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 8),
            child: progress,
          ),
      ],
    );
  }

  Widget _tvActionRow() {
    final loc = context.loc;
    final download = downloadAction(
      widget.contentItem,
      _download,
      onChanged: _loadDownload,
    );
    return _tvRow(
      node: _actionRow,
      onLeft: () => _focusLast(_playRow),
      acrossKey: LogicalKeyboardKey.arrowUp,
      across: () => focusExplicitly(_primary),
      children: [
        RensiButton(
          key: const ValueKey('f:ficha:mi-lista'),
          icon: favorite ? RensiIcons.myListOn : RensiIcons.myList,
          label: favorite ? loc.fic_in_my_list : loc.fic_my_list,
          selected: favorite,
          onPressed: toggleFavorite,
        ),
        RensiButton(
            key: const ValueKey('f:ficha:trailer'),
            icon: RensiIcons.trailer,
            label: loc.trailer,
            onPressed: openTrailer,
          ),
        RensiButton(
          key: const ValueKey('f:ficha:vista'),
          icon: _watch.isWatched ? RensiIcons.watchedOn : RensiIcons.watched,
          label: _watch.isWatched ? loc.fic_watched : loc.fic_mark_watched,
          selected: _watch.isWatched,
          onPressed: _toggleWatched,
        ),
        if (!DriveLink.isDrive(widget.contentItem.url))
          RensiButton(
            key: const ValueKey('f:ficha:descargar'),
            icon: download.icon,
            label: _downloadStatus() ?? download.label,
            selected: download.active,
            onPressed: download.run,
          ),
        if (canHandoff(widget.contentItem))
          RensiButton(
            key: const ValueKey('f:ficha:enviar-aparato'),
            icon: RensiIcons.cast,
            label: loc.env_send_short,
            onPressed: _sendToDevice,
          ),
        RensiButton(
          key: const ValueKey('f:ficha:mas'),
          icon: RensiIcons.more,
          label: loc.fic_more,
          onPressed: _openMore,
        ),
      ],
    );
  }

  /// «Enviar a…»: otro aparato con la app abre esta película con SU lista, por
  /// donde se dejó aquí.
  Future<void> _sendToDevice() => sendFromDetail(
        context,
        widget.contentItem,
        posMs: _watch.canResume ? _watch.position.inMilliseconds : 0,
      );

  // --- Teléfono y tableta -------------------------------------------------

  Widget _buildTouch(BuildContext context) {
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final m = RensiMetrics.of(context);
    final loc = context.loc;
    final progress = _progress();
    final download = downloadAction(
      widget.contentItem,
      _download,
      onChanged: _loadDownload,
    );

    return DetailTouchScaffold(
      title: _movie.title,
      backdrop: _movie.backdrop,
      poster: _movie.poster,
      scroll: _scroll,
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (progress != null) ...[progress, const SizedBox(height: 10)],
          Row(
            children: [
              Expanded(child: _primaryButton(expand: true)),
              if (_watch.canResume) ...[
                const SizedBox(width: 8),
                Tooltip(
                  message: loc.fic_from_start,
                  child: RensiFocusable(
                    key: const ValueKey('f:ficha:inicio'),
                    fill: c.surface2,
                    semanticLabel: loc.fic_from_start,
                    onPressed: () => _play(fromStart: true),
                    child: SizedBox.square(
                      dimension: m.buttonHeight,
                      child: const Icon(RensiIcons.restart),
                    ),
                  ),
                ),
              ],
              if (canCastFrom(context)) ...[
                const SizedBox(width: 8),
                DetailCastButton(onPressed: _sendToTv),
              ],
            ],
          ),
          DetailAlmaLine(
            _alma,
            onReturn: _staleAlma,
            center: true,
            padding: const EdgeInsets.only(top: 6),
          ),
        ],
      ),
      header: [
        Text(
          loc.fic_movie_kicker.toUpperCase(),
          style: t.caption.weight(700).copyWith(color: c.accentText),
        ),
        const SizedBox(height: 4),
        Text(
          _movie.title,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: t.display,
        ),
        const SizedBox(height: 10),
        _meta(),
      ],
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: m.marginH),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    DetailTouchAction(
                      key: const ValueKey('f:ficha:mi-lista'),
                      icon: favorite ? RensiIcons.myListOn : RensiIcons.myList,
                      label: favorite ? loc.fic_in_my_list : loc.fic_my_list,
                      selected: favorite,
                      onPressed: toggleFavorite,
                    ),
                    DetailTouchAction(
                        key: const ValueKey('f:ficha:trailer'),
                        icon: RensiIcons.trailer,
                        label: loc.trailer,
                        onPressed: openTrailer,
                      ),
                    DetailTouchAction(
                      key: const ValueKey('f:ficha:vista'),
                      icon: _watch.isWatched
                          ? RensiIcons.watchedOn
                          : RensiIcons.watched,
                      label: _watch.isWatched
                          ? loc.fic_watched
                          : loc.fic_mark_watched,
                      selected: _watch.isWatched,
                      onPressed: _toggleWatched,
                    ),
                    if (!DriveLink.isDrive(widget.contentItem.url))
                      DetailTouchAction(
                        key: const ValueKey('f:ficha:descargar'),
                        icon: download.icon,
                        label: _downloadStatus() ?? download.label,
                        selected: download.active,
                        onPressed: download.run,
                      ),
                    DetailTouchAction(
                      key: const ValueKey('f:ficha:mas'),
                      icon: RensiIcons.more,
                      label: loc.fic_more,
                      onPressed: _openMore,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                DetailSynopsis(
                  text: _movie.plot,
                  maxLines: 4,
                  style: t.bodyLarge,
                  loading: _loading,
                  onOpen: _openInfo,
                ),
                const SizedBox(height: 8),
                _credits(maxLines: 3),
                SizedBox(height: m.sectionGap),
              ],
            ),
          ),
        ),
        if (_versions.isNotEmpty)
          SliverToBoxAdapter(child: _versionsSection()),
        if (_movie.credits.isNotEmpty)
          SliverToBoxAdapter(child: _castSection()),
        if (_hasSimilar) SliverToBoxAdapter(child: _similarSection()),
      ],
    );
  }
}
