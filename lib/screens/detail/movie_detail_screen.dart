import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:rensi_iptv/database/database.dart' show Download;
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/category_type.dart';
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
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';

/// Ficha de película para TV, teléfono y tableta.
///
/// Se pinta al instante con lo que trae la tarjeta y se completa por capas:
/// historial, `get_vod_info` y TMDb. Los botones funcionan desde el primer
/// fotograma y no se mueven al llegar los datos.
class MovieDetailScreen extends StatefulWidget {
  const MovieDetailScreen({super.key, required this.contentItem});

  final ContentItem contentItem;

  @override
  State<MovieDetailScreen> createState() => _MovieDetailScreenState();
}

class _MovieDetailScreenState extends State<MovieDetailScreen>
    with DetailActions {
  final _primary = FocusNode(debugLabel: 'ficha:principal');
  final _scroll = ScrollController();

  late MovieDetail _movie = MovieDetail.from(widget.contentItem);
  Map<String, dynamic>? _info;
  WatchHistory? _history;
  Download? _download;
  List<ContentItem> _similar = const [];
  String? _category;
  bool _loading = true;
  bool _started = false;
  StreamSubscription<dynamic>? _historySub;
  Timer? _downloadPoll;

  @override
  ContentItem get detailItem => widget.contentItem;
  @override
  String get detailTitle => _movie.title;

  String get _historyKey => DetailPlayerPage.historyKeyOf(widget.contentItem);
  WatchState get _watch => WatchState.of(_history);

  @override
  void initState() {
    super.initState();
    initDetailActions();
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
    _primary.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    try {
      final h = await DetailServices.instance.history(_historyKey);
      if (mounted) setState(() => _history = h);
    } catch (_) {
      /* sin historial: se ofrece reproducir */
    }
  }

  Future<void> _loadDetails(Locale locale) async {
    final services = DetailServices.instance;
    final item = widget.contentItem;
    try {
      _info = await services.vodInfo(item);
    } catch (_) {
      /* la ficha se queda con lo de la tarjeta */
    }
    if (!mounted) return;
    setState(() => _movie = MovieDetail.from(item, vodInfo: _info));
    unawaited(updateTrailer(_movie.trailerKey));
    unawaited(_loadSimilar());

    final panelId = _movie.tmdbId;
    if (panelId != null && item.vodStream?.tmdbId != panelId) {
      unawaited(services.persistMovieTmdbId(item, panelId));
    }

    TmdbDetailResult? tmdb;
    try {
      tmdb = await services.tmdb(
        title: item.name,
        type: TmdbMediaType.movie,
        locale: locale,
        year: _movie.year,
        tmdbId: panelId,
      );
    } catch (_) {
      /* sin TMDb */
    }
    if (!mounted) return;
    setState(() {
      if (tmdb != null) {
        _movie = MovieDetail.from(item, vodInfo: _info, tmdb: tmdb);
      }
      _loading = false;
    });
    unawaited(updateTrailer(_movie.trailerKey));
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
        _category = category;
      });
    }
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
    await openDetailPlayer(
      context,
      item: widget.contentItem,
      queue: [widget.contentItem],
      fromStart: fromStart,
    );
    if (!mounted) return;
    await _loadHistory();
    if (mounted) focusExplicitly(_primary);
  }

  Future<void> _toggleWatched() async {
    final loc = context.loc;
    final previous = _history;
    final restore = HistoryUndo(
      restore: [if (previous != null) previous],
      delete: [if (previous == null) _historyKey],
    );
    if (_watch.isWatched) {
      await changeHistory(
        delete: [_historyKey],
        undoTo: restore,
        message: loc.fic_done_unwatched(1),
      );
    } else {
      final total = _watch.total > Duration.zero
          ? _watch.total
          : _movie.duration ?? const Duration(hours: 1);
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
    final d = downloadAction(
      widget.contentItem,
      _download,
      onChanged: _loadDownload,
    );
    showDetailMenu(
      context,
      title: _movie.title,
      subtitle: _downloadStatus(),
      items: [
        DetailMenuItem(
          id: 'info',
          icon: Icons.info_outline_rounded,
          label: loc.fic_more_info,
          onSelected: _openInfo,
        ),
        if (undo != null)
          DetailMenuItem(
            id: 'deshacer',
            icon: Icons.undo_rounded,
            label: loc.fic_undo,
            onSelected: undoLast,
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
            icon: Icons.open_in_new_rounded,
            label: loc.open_external_player,
            onSelected: () => openExternal(widget.contentItem, _movie.title),
          ),
        if (_history != null)
          DetailMenuItem(
            id: 'historial',
            icon: Icons.history_toggle_off_rounded,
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
    if (_movie.genre != null) _movie.genre!,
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
      return loc.fic_resume_from(formatClock(_watch.position));
    }
    return _watch.isWatched ? loc.fic_watch_again : loc.fic_play;
  }

  Widget _primaryButton({bool expand = false}) => RensiButton(
    key: const ValueKey('f:ficha:reproducir'),
    icon: _watch.isWatched ? Icons.replay_rounded : Icons.play_arrow_rounded,
    label: _primaryLabel,
    style: RensiButtonStyle.primary,
    expand: expand,
    autofocus: true,
    focusNode: _primary,
    onPressed: _play,
  );

  Widget? _progress() {
    if (!_watch.canResume || _watch.total <= Duration.zero) return null;
    return DetailProgress(
      key: const ValueKey('ficha:progreso'),
      fraction: _watch.fraction,
      label: context.loc.fic_time_left(
        formatRuntime(context.loc, _watch.remaining!),
      ),
    );
  }

  Widget _castSection() =>
      DetailCastSection(credits: _movie.credits, onActor: openActor);

  Widget _similarSection() => DetailSimilarSection(
    ownerId: widget.contentItem.id,
    title: _category == null
        ? context.loc.fic_similar
        : '${context.loc.fic_similar} · $_category',
    items: _similar,
    onOpen: openSimilar,
  );

  @override
  Widget build(BuildContext context) => RensiScreen(
    child: Builder(
      builder: (context) => RensiFormFactor.of(context).isTv
          ? _buildTv(context)
          : _buildTouch(context),
    ),
  );

  // --- TV -----------------------------------------------------------------

  Widget _buildTv(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final m = RensiMetrics.of(context);
    final loc = context.loc;
    final progress = _progress();

    final hero = RensiFocusSection(
      // Al volver a los botones, la ficha entera desde arriba.
      reveal: const RensiReveal.anchorTop(0),
      child: Padding(
        padding: EdgeInsets.only(top: m.marginV, bottom: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: m.marginH),
              child: SizedBox(
                width: 520,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      loc.fic_movie_kicker.toUpperCase(),
                      style: t.badge.copyWith(color: c.accentText),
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
                    const SizedBox(height: 12),
                    // ABAJO va siempre a la acción principal: por geometría caería
                    // en el botón que quede bajo el centro del texto.
                    CallbackShortcuts(
                      bindings: {
                        const SingleActivator(
                          LogicalKeyboardKey.arrowDown,
                        ): () =>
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
                  ],
                ),
              ),
            ),
            const SizedBox(height: 18),
            DetailKeys(
              trapVertical: false,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                clipBehavior: Clip.none,
                padding: EdgeInsets.symmetric(horizontal: m.marginH),
                child: Row(
                  children: [
                    _primaryButton(),
                    for (final b in [
                      if (_watch.canResume)
                        RensiButton(
                          // Sin icono: con él, los seis botones no caben de una vez.
                          key: const ValueKey('f:ficha:inicio'),
                          label: loc.fic_from_start,
                          onPressed: () => _play(fromStart: true),
                        ),
                      RensiButton(
                        key: const ValueKey('f:ficha:mi-lista'),
                        icon: favorite
                            ? Icons.bookmark_rounded
                            : Icons.bookmark_border_rounded,
                        label: favorite ? loc.fic_in_my_list : loc.fic_my_list,
                        selected: favorite,
                        onPressed: toggleFavorite,
                      ),
                      if (trailerAvailable)
                        RensiButton(
                          key: const ValueKey('f:ficha:trailer'),
                          icon: Icons.movie_outlined,
                          label: loc.trailer,
                          onPressed: openTrailer,
                        ),
                      RensiButton(
                        key: const ValueKey('f:ficha:vista'),
                        icon: _watch.isWatched
                            ? Icons.check_circle_rounded
                            : Icons.check_circle_outline_rounded,
                        label: _watch.isWatched
                            ? loc.fic_watched
                            : loc.fic_mark_watched,
                        selected: _watch.isWatched,
                        onPressed: _toggleWatched,
                      ),
                      RensiButton(
                        key: const ValueKey('f:ficha:mas'),
                        icon: Icons.more_horiz_rounded,
                        label: loc.fic_more,
                        onPressed: _openMore,
                      ),
                    ]) ...[const SizedBox(width: 8), b],
                  ],
                ),
              ),
            ),
            // Alto fijo: el progreso aparece tras reproducir sin mover nada.
            Padding(
              padding: EdgeInsets.only(
                left: m.marginH,
                right: m.marginH,
                top: 8,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: linesHeight(context, t.label, 1),
                ),
                child: progress,
              ),
            ),
          ],
        ),
      ),
    );

    return SingleChildScrollView(
      controller: _scroll,
      padding: EdgeInsets.only(bottom: m.marginV),
      child: Stack(
        children: [
          // Fondo si lo hay; si no, el póster nítido a la derecha. Nunca un
          // póster estirado y desenfocado a pantalla completa.
          if (_movie.backdrop != null)
            PositionedDirectional(
              end: 0,
              top: 0,
              width: 640,
              height: 360,
              child: DetailBackdrop(url: _movie.backdrop),
            )
          else
            PositionedDirectional(
              end: 64,
              top: m.marginV,
              child: DetailImage(
                url: _movie.poster,
                width: 130,
                height: 195,
                fallbackTitle: _movie.title,
                radius: RensiRadius.control,
              ),
            ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              hero,
              if (_movie.credits.isNotEmpty) _castSection(),
              if (_similar.isNotEmpty) _similarSection(),
            ],
          ),
        ],
      ),
    );
  }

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
                      child: const Icon(Icons.replay_rounded),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
      header: [
        Text(
          loc.fic_movie_kicker.toUpperCase(),
          style: t.badge.copyWith(color: c.accentText),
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
                  children: [
                    DetailTouchAction(
                      key: const ValueKey('f:ficha:mi-lista'),
                      icon: favorite
                          ? Icons.bookmark_rounded
                          : Icons.bookmark_border_rounded,
                      label: favorite ? loc.fic_in_my_list : loc.fic_my_list,
                      selected: favorite,
                      onPressed: toggleFavorite,
                    ),
                    if (trailerAvailable)
                      DetailTouchAction(
                        key: const ValueKey('f:ficha:trailer'),
                        icon: Icons.movie_outlined,
                        label: loc.trailer,
                        onPressed: openTrailer,
                      ),
                    DetailTouchAction(
                      key: const ValueKey('f:ficha:vista'),
                      icon: _watch.isWatched
                          ? Icons.check_circle_rounded
                          : Icons.check_circle_outline_rounded,
                      label: _watch.isWatched
                          ? loc.fic_watched
                          : loc.fic_mark_watched,
                      selected: _watch.isWatched,
                      onPressed: _toggleWatched,
                    ),
                    DetailTouchAction(
                      key: const ValueKey('f:ficha:descargar'),
                      icon: download.icon,
                      label: _downloadStatus() ?? download.label,
                      selected: download.active,
                      onPressed: download.run,
                    ),
                    DetailTouchAction(
                      key: const ValueKey('f:ficha:mas'),
                      icon: Icons.more_horiz_rounded,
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
                if (_movie.director != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    '${loc.director}: ${_movie.director}',
                    style: t.label.copyWith(color: c.text2),
                  ),
                ],
                SizedBox(height: m.sectionGap),
              ],
            ),
          ),
        ),
        if (_movie.credits.isNotEmpty)
          SliverToBoxAdapter(child: _castSection()),
        if (_similar.isNotEmpty) SliverToBoxAdapter(child: _similarSection()),
      ],
    );
  }
}
