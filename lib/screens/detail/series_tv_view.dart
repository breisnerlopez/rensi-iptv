part of 'series_detail_screen.dart';

// Ficha de serie en TV, 960×540: información (32–336) · temporadas (352–500) ·
// episodios (516–928). La cruceta entre columnas es explícita: por geometría,
// IZQUIERDA desde un episodio caería en la temporada que esté a su altura, y
// enfocar una temporada cambia los episodios.

class _SeriesTvView extends StatefulWidget {
  const _SeriesTvView({super.key, required this.host});
  final _SeriesDetailScreenState host;

  @override
  State<_SeriesTvView> createState() => _SeriesTvViewState();
}

class _SeriesTvViewState extends State<_SeriesTvView> {
  static const _page = 6;

  final _primary = FocusNode(debugLabel: 'ficha:principal');
  final _info = FocusNode(
      debugLabel: 'ficha:info', canRequestFocus: false, skipTraversal: true);
  final _side = FocusNode(
      debugLabel: 'ficha:lado', canRequestFocus: false, skipTraversal: true);
  final _seasonsKey = GlobalKey<_FocusListState>();
  final Map<int, GlobalKey<_FocusListState>> _episodeKeys = {};

  /// Último episodio enfocado de cada temporada.
  final Map<int, String> _remembered = {};
  bool _landed = false;
  Timer? _seasonDelay;

  _SeriesDetailScreenState get host => widget.host;
  List<SeasonView> get _seasons => host.detail?.seasons ?? const [];
  bool get _hasSeasonColumn => _seasons.length > 1;

  @override
  void initState() {
    super.initState();
    _afterFrame(_land);
  }

  @override
  void didUpdateWidget(_SeriesTvView old) {
    super.didUpdateWidget(old);
    _afterFrame(_land);
  }

  @override
  void dispose() {
    _seasonDelay?.cancel();
    _primary.dispose();
    _info.dispose();
    _side.dispose();
    super.dispose();
  }

  void _afterFrame(VoidCallback body) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) body();
      });

  /// Al llegar los datos, el foco pasa una sola vez del botón principal al
  /// episodio que toca. Si ya se movió a otro sitio, no se le quita.
  void _land() {
    if (host.loading) {
      if (!_info.hasFocus && _isTop) _primary.requestFocus();
      return;
    }
    if (_landed || !_isTop) return;
    final moved = _info.hasFocus && !_primary.hasPrimaryFocus && _primary.canRequestFocus;
    _landed = !host.failed;
    if (moved) return;
    final next = host.upNext;
    if (next != null) {
      focusEpisode(next.episode);
    } else {
      _focusSide();
    }
  }

  bool get _isTop => ModalRoute.of(context)?.isCurrent ?? true;

  GlobalKey<_FocusListState> _episodesKey(int season) =>
      _episodeKeys.putIfAbsent(season, GlobalKey<_FocusListState>.new);

  int _targetIn(SeasonView s) {
    int at(bool Function(EpisodeView) test) => s.episodes.indexWhere(test);
    final remembered = _remembered[s.number];
    for (final i in [
      if (remembered != null) at((e) => e.id == remembered),
      at(host.isUpNext),
      at((e) => !host.stateOf(e).isWatched),
    ]) {
      if (i >= 0) return i;
    }
    return 0;
  }

  /// Lleva el foco a [e], cambiando de temporada si hace falta.
  void focusEpisode(EpisodeView e) {
    _remembered[e.season] = e.id;
    host.selectSeason(e.season);
    void go() {
      final s = host.seasonView(e.season);
      if (s == null) return;
      final i = s.episodes.indexWhere((x) => x.id == e.id);
      _episodeKeys[e.season]?.currentState?.focusIndex(i < 0 ? 0 : i);
    }

    if (_episodeKeys[e.season]?.currentState != null) {
      go();
    } else {
      _afterFrame(go);
    }
  }

  void _focusEpisodes() {
    _flushSeason();
    void go() {
      final s = host.seasonView(host.season);
      if (s == null || s.episodes.isEmpty) return;
      _episodeKeys[s.number]?.currentState?.focusIndex(_targetIn(s));
    }

    // Si la temporada acaba de cambiar, su lista se monta en este fotograma.
    if (_episodeKeys[host.season]?.currentState != null) {
      go();
    } else {
      _afterFrame(go);
    }
  }

  void _focusSeasons() {
    final i = _seasons.indexWhere((s) => s.number == host.season);
    _seasonsKey.currentState?.focusIndex(i < 0 ? 0 : i);
  }

  void _focusInfo() => _primary.canRequestFocus
      ? _primary.requestFocus()
      : _firstIn(_info)?.requestFocus();

  void _focusSide() => _firstIn(_side)?.requestFocus();

  FocusNode? _firstIn(FocusNode group) {
    final l = group.traversalDescendants;
    return l.isEmpty ? null : l.first;
  }

  // --- Temporadas ---------------------------------------------------------

  int? _pendingSeason;

  /// Enfocar una temporada muestra sus episodios. Con la tecla mantenida se
  /// espera a que pare, para no cargar miniaturas de todas las de en medio.
  void _onSeasonFocused(int number) {
    _seasonDelay?.cancel();
    if (!RensiKeyRepeat.active) {
      _pendingSeason = null;
      host.selectSeason(number);
      return;
    }
    _pendingSeason = number;
    _seasonDelay = Timer(const Duration(milliseconds: 160), _flushSeason);
  }

  void _flushSeason() {
    _seasonDelay?.cancel();
    final p = _pendingSeason;
    _pendingSeason = null;
    if (p != null && mounted) host.selectSeason(p);
  }

  // --- Pintado ------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final m = RensiMetrics.of(context);
    return Stack(children: [
      if (host.backdrop != null)
        Positioned.fill(
          child: DetailBackdrop(url: host.backdrop, fadeStart: false, dim: 0.8),
        ),
      Padding(
        padding:
            EdgeInsets.symmetric(horizontal: m.marginH, vertical: m.marginV),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: 304, child: _infoColumn(context)),
            const SizedBox(width: 16),
            Expanded(
              child: Focus(
                focusNode: _side,
                canRequestFocus: false,
                skipTraversal: true,
                child: _sideArea(context),
              ),
            ),
          ],
        ),
      ),
    ]);
  }

  Widget _sideArea(BuildContext context) {
    final loc = context.loc;
    if (host.loading) return const _SeriesSkeleton();
    if (host.failed || host.episodes.isEmpty) {
      return _ColumnKeys(
        node: null,
        onLeft: _focusInfo,
        child: host.failed
            ? RensiStateView.error(
                title: loc.fic_error_title,
                message: loc.fic_error_body,
                actionLabel: loc.fic_retry,
                onAction: host.load,
              )
            : RensiStateView.empty(
                title: loc.fic_empty_title,
                message: loc.fic_empty_body,
                actionLabel: loc.fic_retry,
                onAction: host.load,
              ),
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_hasSeasonColumn) ...[
          SizedBox(width: 148, child: _seasonList(context)),
          const SizedBox(width: 16),
        ],
        Expanded(child: _episodeList(context)),
      ],
    );
  }

  Widget _infoColumn(BuildContext context) {
    final loc = context.loc;
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final canPlay = host.upNext != null;
    return _ColumnKeys(
      node: _info,
      onRight: () {
        if (host.loading) return;
        if (host.episodes.isEmpty) {
          _focusSide();
        } else if (_hasSeasonColumn) {
          _focusSeasons();
        } else {
          _focusEpisodes();
        }
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(loc.fic_series_kicker.toUpperCase(),
              style: t.badge.copyWith(color: c.accentText)),
          const SizedBox(height: 6),
          Semantics(
            header: true,
            child: Text(host.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: t.display),
          ),
          const SizedBox(height: 8),
          DetailMetaLine(rating: host.rating, texts: host.metaTexts()),
          const SizedBox(height: 10),
          // La sinopsis se queda con lo que sobre: los botones no se mueven
          // aunque cambien el título, los datos o el tamaño de letra.
          Expanded(
            child: LayoutBuilder(builder: (context, box) {
              final lines =
                  (box.maxHeight / linesHeight(context, t.body, 1)).floor();
              if (lines < 1) return const SizedBox.shrink();
              return Align(
                alignment: AlignmentDirectional.topStart,
                child: DetailSynopsis(
                  text: host.plot,
                  maxLines: math.min(lines, 9),
                  style: t.body,
                  loading: host.loading || host.enriching,
                  onOpen: host.openInfo,
                ),
              );
            }),
          ),
          const SizedBox(height: 12),
          RensiButton.primary(
            key: const ValueKey('f:ficha:reproducir'),
            icon: RensiIcons.play,
            label: host.primaryLabel,
            loading: host.loading,
            expand: true,
            focusNode: _primary,
            onPressed: host.loading || canPlay ? host.playUpNext : null,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: ConstrainedBox(
              constraints:
                  BoxConstraints(minHeight: linesHeight(context, t.label, 1)),
              child: host.progress(),
            ),
          ),
          _pair(
            RensiButton(
              key: const ValueKey('f:ficha:mi-lista'),
              icon: host.favorite ? RensiIcons.myListOn : RensiIcons.myList,
              label: host.favorite ? loc.fic_in_my_list : loc.fic_my_list,
              selected: host.favorite,
              expand: true,
              onPressed: host.toggleFavorite,
            ),
            RensiButton(
              key: const ValueKey('f:ficha:mas'),
              icon: RensiIcons.more,
              label: loc.fic_more,
              expand: true,
              onPressed: host.openMore,
            ),
          ),
          if (host.trailerAvailable || host.showGoto) ...[
            const SizedBox(height: 8),
            _pair(
              host.showGoto
                  ? RensiButton(
                      key: const ValueKey('f:ficha:ir'),
                      icon: Icons.dialpad_rounded,
                      label: loc.fic_goto_episode,
                      expand: true,
                      onPressed: host.openGoto,
                    )
                  : null,
              host.trailerAvailable
                  ? RensiButton(
                      key: const ValueKey('f:ficha:trailer'),
                      icon: RensiIcons.trailer,
                      label: loc.trailer,
                      expand: true,
                      onPressed: host.openTrailer,
                    )
                  : null,
            ),
          ],
        ],
      ),
    );
  }

  /// Dos botones a medias, o uno a todo el ancho si el otro no procede.
  Widget _pair(Widget? a, Widget? b) => Row(children: [
        if (a != null) Expanded(child: a),
        if (a != null && b != null) const SizedBox(width: 8),
        if (b != null) Expanded(child: b),
      ]);

  Widget _seasonList(BuildContext context) {
    final m = RensiMetrics.of(context);
    final seasons = _seasons;
    return _FocusList(
      key: _seasonsKey,
      itemCount: seasons.length,
      itemExtent: math.max(
              m.rowHeight,
              linesHeight(context, RensiType.of(context).body, 1) + 16) +
          2,
      initialIndex:
          math.max(0, seasons.indexWhere((s) => s.number == host.season)),
      onFocused: (i) => _onSeasonFocused(seasons[i].number),
      onLeft: _focusInfo,
      onRight: _focusEpisodes,
      page: _page,
      itemBuilder: (context, i, node) {
        final s = seasons[i];
        return RensiListRow(
          key: ValueKey('f:ficha:temporada:${s.number}'),
          title: host.seasonName(s.number),
          focusNode: node,
          selected: s.number == host.season,
          reveal: const RensiReveal.none(),
          trailing: host.seasonWatched(s)
              ? Icon(RensiIcons.watchedOn,
                  size: 16, semanticLabel: context.loc.fic_watched)
              : null,
          onPressed: _focusEpisodes,
          onLongPress: () => host.openSeasonMenu(s),
        );
      },
    );
  }

  Widget _episodeList(BuildContext context) {
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final s = host.seasonView(host.season)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
          child: Text(
            '${host.seasonName(s.number)}  ·  '
            '${context.loc.fic_episodes_count(s.episodes.length)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.label.copyWith(color: c.text2),
          ),
        ),
        Expanded(
          child: _FocusList(
            key: _episodesKey(s.number),
            itemCount: s.episodes.length,
            itemExtent: _EpisodeTile.heightOf(context),
            initialIndex: _targetIn(s),
            onFocused: (i) => _remembered[s.number] = s.episodes[i].id,
            onLeft: _hasSeasonColumn ? _focusSeasons : _focusInfo,
            page: _page,
            onDigit: host.openGoto,
            itemBuilder: (context, i, node) {
              final e = s.episodes[i];
              return _EpisodeTile(
                key: ValueKey('f:ficha:episodio:${e.id}'),
                host: host,
                episode: e,
                focusNode: node,
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Cruceta dentro de una columna de botones: ARRIBA y ABAJO no se escapan a las
/// otras columnas, y salir por un lado es una acción explícita.
class _ColumnKeys extends StatefulWidget {
  const _ColumnKeys(
      {required this.node, required this.child, this.onLeft, this.onRight});
  final FocusNode? node;
  final Widget child;
  final VoidCallback? onLeft, onRight;

  @override
  State<_ColumnKeys> createState() => _ColumnKeysState();
}

class _ColumnKeysState extends State<_ColumnKeys> {
  late final FocusNode _own =
      FocusNode(canRequestFocus: false, skipTraversal: true);
  FocusNode get _node => widget.node ?? _own;

  @override
  void dispose() {
    _own.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    final (dx, dy) = switch (e.logicalKey) {
      LogicalKeyboardKey.arrowUp => (0, -1),
      LogicalKeyboardKey.arrowDown => (0, 1),
      LogicalKeyboardKey.arrowLeft => (-1, 0),
      LogicalKeyboardKey.arrowRight => (1, 0),
      _ => (0, 0),
    };
    if (dx == 0 && dy == 0) return KeyEventResult.ignored;
    if (e is KeyUpEvent) return KeyEventResult.handled;
    final current = FocusManager.instance.primaryFocus;
    if (current == null) return KeyEventResult.ignored;
    final from = current.rect;
    FocusNode? best;
    var bestCost = double.infinity;
    for (final n in _node.traversalDescendants) {
      if (identical(n, current)) continue;
      final r = n.rect;
      final double cost;
      if (dy != 0) {
        final gap = dy > 0 ? r.top - from.bottom : from.top - r.bottom;
        if (gap < -4) continue;
        cost = gap * 4 + (r.center.dx - from.center.dx).abs() / 4 +
            // A igual fila, el primero en sentido de lectura.
            (r.left - from.left).abs() / 100;
      } else {
        final gap = dx > 0 ? r.left - from.right : from.left - r.right;
        final overlaps = r.top < from.bottom && r.bottom > from.top;
        if (gap < -4 || !overlaps) continue;
        cost = gap;
      }
      if (cost < bestCost) {
        bestCost = cost;
        best = n;
      }
    }
    if (best != null) {
      best.requestFocus();
    } else if (dx != 0) {
      // «Salir» es hacia el resto de columnas: en árabe, el lado contrario.
      final rtl = Directionality.of(context) == TextDirection.rtl;
      ((dx > 0) != rtl ? widget.onRight : widget.onLeft)?.call();
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
        focusNode: _node,
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: widget.child,
      );
}

typedef _FocusItemBuilder = Widget Function(
    BuildContext context, int index, FocusNode node);

/// Lista vertical de alto fijo con foco por índice. Perezosa: puede saltar a
/// cualquier fila aunque no esté construida (series de cientos de capítulos).
class _FocusList extends StatefulWidget {
  const _FocusList({
    super.key,
    required this.itemCount,
    required this.itemExtent,
    required this.itemBuilder,
    required this.onFocused,
    required this.page,
    this.initialIndex = 0,
    this.onLeft,
    this.onRight,
    this.onDigit,
  });

  final int itemCount, initialIndex, page;
  final double itemExtent;
  final _FocusItemBuilder itemBuilder;
  final ValueChanged<int> onFocused;
  final VoidCallback? onLeft, onRight;
  final ValueChanged<int>? onDigit;

  @override
  State<_FocusList> createState() => _FocusListState();
}

class _FocusListState extends State<_FocusList> {
  late final ScrollController _scroll = ScrollController(
      initialScrollOffset:
          math.max(0, widget.initialIndex - 1) * widget.itemExtent);
  final Map<int, FocusNode> _nodes = {};
  int _current = 0;

  FocusNode _node(int i) =>
      _nodes.putIfAbsent(i, () => FocusNode(debugLabel: 'fila $i'));

  @override
  void dispose() {
    _scroll.dispose();
    for (final n in _nodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  void focusIndex(int index) {
    if (widget.itemCount == 0) return;
    final i = index.clamp(0, widget.itemCount - 1);
    final node = _node(i);
    if (node.context != null) {
      node.requestFocus();
      return;
    }
    _reveal(i, jump: true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _node(i).requestFocus();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// Deja la fila a la vista con una vecina asomando por cada lado.
  void _reveal(int i, {bool jump = false}) {
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    final top = i * widget.itemExtent, bottom = top + widget.itemExtent;
    final peek = math.min(
        widget.itemExtent * 0.5,
        math.max(0.0, (p.viewportDimension - widget.itemExtent) / 2));
    var to = p.pixels;
    if (top - peek < to) to = top - peek;
    if (bottom + peek > to + p.viewportDimension) {
      to = bottom + peek - p.viewportDimension;
    }
    to = to.clamp(p.minScrollExtent, p.maxScrollExtent);
    if ((to - p.pixels).abs() < 0.5) return;
    if (jump || RensiKeyRepeat.active || RensiMotion.reduced(context)) {
      p.jumpTo(to);
    } else {
      p.animateTo(to, duration: RensiMotion.scroll, curve: RensiMotion.enter);
    }
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    final k = e.logicalKey;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    VoidCallback? act;
    if (k == LogicalKeyboardKey.arrowUp) {
      act = () => _step(-1);
    } else if (k == LogicalKeyboardKey.arrowDown) {
      act = () => _step(1);
    } else if (k == LogicalKeyboardKey.channelUp ||
        k == LogicalKeyboardKey.pageUp) {
      act = () => _step(-widget.page);
    } else if (k == LogicalKeyboardKey.channelDown ||
        k == LogicalKeyboardKey.pageDown) {
      act = () => _step(widget.page);
    } else if (k == LogicalKeyboardKey.arrowLeft) {
      act = (rtl ? widget.onRight : widget.onLeft) ?? () {};
    } else if (k == LogicalKeyboardKey.arrowRight) {
      act = (rtl ? widget.onLeft : widget.onRight) ?? () {};
    } else if (widget.onDigit != null && digitOf(k) != null) {
      act = e is KeyDownEvent ? () => widget.onDigit!(digitOf(k)!) : () {};
    }
    if (act == null) return KeyEventResult.ignored;
    if (e is! KeyUpEvent) act();
    return KeyEventResult.handled;
  }

  void _step(int by) {
    final to = (_current + by).clamp(0, widget.itemCount - 1);
    if (to != _current) focusIndex(to);
  }

  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: ListView.builder(
          controller: _scroll,
          padding: EdgeInsets.zero,
          itemExtent: widget.itemExtent,
          itemCount: widget.itemCount,
          itemBuilder: (context, i) => Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onFocusChange: (focused) {
              if (!focused) return;
              _current = i;
              _reveal(i);
              widget.onFocused(i);
            },
            child: Align(
              alignment: Alignment.topCenter,
              child: widget.itemBuilder(context, i, _node(i)),
            ),
          ),
        ),
      );
}

/// Fila de episodio, en TV y en táctil: miniatura con avance o visto, número,
/// título, datos y sinopsis.
class _EpisodeTile extends StatelessWidget {
  const _EpisodeTile({
    super.key,
    required this.host,
    required this.episode,
    this.focusNode,
  });

  final _SeriesDetailScreenState host;
  final EpisodeView episode;
  final FocusNode? focusNode;

  static int _plotLines(BuildContext context) =>
      RensiFormFactor.of(context).isTv ? 1 : 2;

  static double heightOf(BuildContext context) {
    final t = RensiType.of(context);
    final text = linesHeight(context, t.bodyStrong, 1) +
        linesHeight(context, t.caption, 1 + _plotLines(context));
    return math.max(72, (text + 18).ceilToDouble());
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final tv = RensiFormFactor.of(context).isTv;
    final t = RensiType.of(context);
    final e = host.view(episode);
    final s = host.stateOf(e);
    final title = e.title == null
        ? host.episodeName(e)
        : '${e.number}. ${e.title}';
    final left = s.remaining;
    final facts = [
      if (s.canResume && left != null)
        loc.fic_time_left(formatRuntime(loc, left))
      else if (s.isWatched)
        loc.fic_watched,
      ...host.episodeFacts(e),
    ];
    final fresh = !s.isWatched && !s.isInProgress && e.isNewAt(DateTime.now());

    final row = RensiFocusable(
      focusNode: focusNode,
      selected: host.isUpNext(e),
      reveal: tv ? const RensiReveal.none() : const RensiReveal.minimal(),
      onPressed: () => host.play(episode),
      onLongPress: () => host.openEpisodeMenu(episode),
      semanticLabel: [title, if (fresh) loc.fic_new, ...facts].join(', '),
      child: SizedBox(
        height: heightOf(context) - 2,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 3, 8, 3),
          child: Row(children: [
            SizedBox(
              width: 112,
              height: 63,
              child: Stack(fit: StackFit.expand, children: [
                Opacity(
                  opacity: s.isWatched ? 0.55 : 1,
                  child: RensiArtwork(
                    // Sin fotograma, el fondo de la serie da un lienzo 16:9.
                    url: e.image ?? host.backdrop ?? host.poster,
                    title: host.name,
                  ),
                ),
                if (s.isWatched)
                  const Center(
                    child: Icon(RensiIcons.watchedOn,
                        color: Color(0xFFF3F1EE), size: 24),
                  ),
                if (s.isInProgress)
                  Positioned(
                    left: 4,
                    right: 4,
                    bottom: 4,
                    child: RensiProgressBar(value: s.fraction, onImage: true),
                  ),
              ]),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: ExcludeSemantics(
                child: Builder(builder: (context) {
                  final tone = RensiTone.of(context);
                  return Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Flexible(
                          child: RensiMarquee(
                            title,
                            active: tone.focused && tv,
                            style:
                                t.bodyStrong.copyWith(color: tone.primary),
                          ),
                        ),
                        if (fresh) ...[
                          const SizedBox(width: 8),
                          RensiBadge.accent(loc.fic_new.toUpperCase()),
                        ],
                      ]),
                      if (facts.isNotEmpty)
                        Text(facts.join('  ·  '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t.caption.copyWith(
                                color: s.canResume
                                    ? tone.accent
                                    : tone.secondary)),
                      if (e.plot != null)
                        Text(e.plot!,
                            maxLines: _plotLines(context),
                            overflow: TextOverflow.ellipsis,
                            style:
                                t.caption.copyWith(color: tone.secondary)),
                    ],
                  );
                }),
              ),
            ),
          ]),
        ),
      ),
    );
    if (tv) return row;
    return Row(children: [
      Expanded(child: row),
      IconButton(
        key: ValueKey('f:ficha:episodio-mas:${e.id}'),
        tooltip: loc.fic_ep_actions,
        icon: const Icon(Icons.more_vert_rounded),
        color: RensiColors.of(context).text2,
        onPressed: () => host.openEpisodeMenu(episode),
      ),
    ]);
  }
}

/// Columnas de temporadas y episodios mientras cargan.
class _SeriesSkeleton extends StatelessWidget {
  const _SeriesSkeleton();

  @override
  Widget build(BuildContext context) => RensiSkeleton(
        child: ClipRect(
          child: OverflowBox(
            alignment: Alignment.topCenter,
            maxHeight: double.infinity,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (RensiFormFactor.of(context).isTv) ...[
                  SizedBox(
                    width: 148,
                    child: Column(children: [
                      for (var i = 0; i < 4; i++)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 6),
                          child: RensiSkeletonBox(
                              height: 40, radius: RensiRadius.control),
                        ),
                    ]),
                  ),
                  const SizedBox(width: 16),
                ],
                const Expanded(child: _SkeletonEpisodes()),
              ],
            ),
          ),
        ),
      );
}

class _SkeletonEpisodes extends StatelessWidget {
  const _SkeletonEpisodes();

  @override
  Widget build(BuildContext context) => Column(children: [
        for (var i = 0; i < 6; i++)
          const Padding(
            padding: EdgeInsets.fromLTRB(8, 4, 8, 5),
            child: Row(children: [
              RensiSkeletonBox(width: 112, height: 63),
              SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    RensiSkeletonBox.line(width: 180),
                    SizedBox(height: 8),
                    RensiSkeletonBox.line(width: 90, lineHeight: 14),
                  ],
                ),
              ),
            ]),
          ),
      ]);
}
