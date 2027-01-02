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
  late final IndexAhead _ahead;
  final _info = FocusNode(
    debugLabel: 'ficha:info',
    canRequestFocus: false,
    skipTraversal: true,
  );
  final _side = FocusNode(
    debugLabel: 'ficha:lado',
    canRequestFocus: false,
    skipTraversal: true,
  );
  final _seasonsKey = GlobalKey<_FocusListState>();
  final Map<int, GlobalKey<_FocusListState>> _episodeKeys = {};

  /// Último episodio enfocado de cada temporada.
  final Map<int, String> _remembered = {};
  int _seenLoad = 0, _landedLoad = 0;
  Timer? _seasonDelay;

  _SeriesDetailScreenState get host => widget.host;
  List<SeasonView> get _seasons => host.detail?.seasons ?? const [];
  bool get _hasSeasonColumn => _seasons.length > 1;

  @override
  void initState() {
    super.initState();
    ContentItem? next() {
      final episode = host.upNext?.episode;
      return episode == null
          ? null
          : episodeItem(context.loc, '', host.view(episode));
    }

    _ahead = IndexAhead(_primary, () => next()?.url, item: next);
    // La hora de la frase se refresca cuando el botón recupera el foco.
    _primary.addListener(() {
      if (mounted && _primary.hasFocus) host.refreshAlma();
    });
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
    _ahead.dispose();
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
    // Una carga nueva es «Reintentar»: su botón acaba de desaparecer y el foco
    // ha caído en cualquier sitio, así que no cuenta como «ya se movió».
    final retry = host.loads != _seenLoad && host.loads > 1;
    _seenLoad = host.loads;
    if (host.loading) {
      if ((retry || !_info.hasFocus) && _isTop) _primary.requestFocus();
      return;
    }
    if (_landedLoad == host.loads || !_isTop) return;
    final moved = !retry && _info.hasFocus && !_primary.hasPrimaryFocus;
    _landedLoad = host.loads;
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
    return Stack(
      children: [
        if (host.backdrop != null)
          Positioned.fill(
            child: DetailBackdrop(
              url: host.backdrop,
              dim: 0.86,
            ),
          ),
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: m.marginH,
            vertical: m.marginV,
          ),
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
        if (host.notice case final notice?)
          PositionedDirectional(
            start: m.marginH - 8,
            top: m.marginV - 8,
            width: 320,
            child: _Notice(text: notice.text, error: notice.error),
          ),
      ],
    );
  }

  /// DERECHA en un episodio pasa a la temporada siguiente, en el que toque.
  void _nextSeason() {
    final i = _seasons.indexWhere((s) => s.number == host.season);
    if (i < 0 || i + 1 >= _seasons.length) return;
    final next = _seasons[i + 1];
    if (next.episodes.isNotEmpty) focusEpisode(next.episodes[_targetIn(next)]);
  }

  Widget _sideArea(BuildContext context) {
    final loc = context.loc;
    if (host.loading) return const _SeriesSkeleton();
    if (host.failed || host.episodes.isEmpty) {
      return DetailKeys(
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
    final alma = host.alma;
    return DetailKeys(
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
          Text(
            loc.fic_series_kicker.toUpperCase(),
            style: t.caption.weight(700).copyWith(color: c.accentText),
          ),
          const SizedBox(height: 6),
          Semantics(
            header: true,
            child: Text(
              host.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: t.display,
            ),
          ),
          const SizedBox(height: 8),
          DetailMetaLine(rating: host.rating, texts: host.metaTexts()),
          const SizedBox(height: 10),
          // La sinopsis se queda con lo que sobre: los botones no se mueven
          // aunque cambien el título, los datos o el tamaño de letra.
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) {
                final lines = (box.maxHeight / linesHeight(context, t.body, 1))
                    .floor();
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
              },
            ),
          ),
          const SizedBox(height: 12),
          detailAlmaHint(
            alma,
            RensiButton.primary(
              key: const ValueKey('f:ficha:reproducir'),
              icon: RensiIcons.play,
              label: host.primaryLabel,
              loading: host.loading,
              expand: true,
              focusNode: _primary,
              onPressed: host.loading || canPlay ? host.playUpNext : null,
            ),
          ),
          // La columna es estrecha: dos líneas, reservadas.
          DetailAlmaLine(
            alma,
            onReturn: host.refreshAlma,
            padding: const EdgeInsets.only(top: 8),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: linesHeight(context, t.label, 1),
              ),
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
          const SizedBox(height: 8),
          _pair(
            host.showGoto
                ? RensiButton(
                    key: const ValueKey('f:ficha:ir'),
                    label: loc.fic_goto_episode,
                    expand: true,
                    onPressed: host.openGoto,
                  )
                : null,
            RensiButton(
              key: const ValueKey('f:ficha:trailer'),
              icon: RensiIcons.trailer,
              label: loc.trailer,
              expand: true,
              onPressed: host.openTrailer,
            ),
            // «Ir al episodio…» necesita más sitio que «Tráiler».
            flex: 3,
          ),
        ],
      ),
    );
  }

  /// Dos botones a medias, o uno a todo el ancho si el otro no procede.
  Widget _pair(Widget? a, Widget? b, {int flex = 2}) => Row(
    children: [
      if (a != null) Expanded(flex: flex, child: a),
      if (a != null && b != null) const SizedBox(width: 8),
      if (b != null) Expanded(flex: 2, child: b),
    ],
  );

  Widget _seasonList(BuildContext context) {
    final m = RensiMetrics.of(context);
    final seasons = _seasons;
    return _FocusList(
      key: _seasonsKey,
      itemCount: seasons.length,
      itemExtent:
          math.max(
            m.rowHeight,
            linesHeight(context, RensiType.of(context).body, 1) + 16,
          ) +
          2,
      initialIndex: math.max(
        0,
        seasons.indexWhere((s) => s.number == host.season),
      ),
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
              ? Icon(
                  RensiIcons.watchedOn,
                  size: 16,
                  semanticLabel: context.loc.fic_watched,
                )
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
    final i = _seasons.indexOf(s);
    final next = i + 1 < _seasons.length ? _seasons[i + 1] : null;
    final style = t.label.copyWith(color: c.text2);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '${host.seasonName(s.number)}  ·  '
                  '${context.loc.fic_episodes_count(s.episodes.length)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
              ),
              // Lo que hace DERECHA desde la lista.
              if (next != null) ...[
                const SizedBox(width: 12),
                Text(
                  host.seasonName(next.number),
                  key: const ValueKey('ficha:siguiente-temporada'),
                  style: style,
                ),
                Icon(RensiIcons.chevronEnd, size: 18, color: c.text2),
              ],
            ],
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
            onRight: _nextSeason,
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

/// Aviso breve sobre la columna de información. No admite foco.
class _Notice extends StatelessWidget {
  const _Notice({required this.text, required this.error});
  final String text;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    return Semantics(
      liveRegion: true,
      child: Container(
        key: const ValueKey('ficha:aviso'),
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: c.surface3,
          borderRadius: RensiRadius.controlAll,
          border: Border.all(color: c.hairline2),
        ),
        child: Row(
          children: [
            Icon(
              error ? RensiIcons.error : RensiIcons.watched,
              size: 20,
              color: error ? c.errorText : c.accentText,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: RensiType.of(context).body.copyWith(color: c.text),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

typedef _FocusItemBuilder =
    Widget Function(BuildContext context, int index, FocusNode node);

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
        math.max(0, widget.initialIndex - 1) * widget.itemExtent,
  );
  final Map<int, FocusNode> _nodes = {};
  int _current = 0;

  /// Fila a la que se va. Al cerrarse un panel, la que abrió recupera el foco un
  /// instante: sin esto, la lista volvería atrás y se perdería el destino.
  int? _target;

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
    _target = i;
    final node = _node(i);
    // `context` sobrevive a salir de la lista; `parent` no.
    if (node.parent != null) {
      node.requestFocus();
      return;
    }
    _reveal(i, jump: true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _node(i).requestFocus();
      // Si la fila no llegó a montarse, no se bloquea el foco siguiente.
      if (_node(i).parent == null) _target = null;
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
      math.max(0.0, (p.viewportDimension - widget.itemExtent) / 2),
    );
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
  Widget build(BuildContext context) => RemoteActionScope(
    onlyWithFocus: true,
    actions: {
      RensiAction.listStart: (_) => _remoteGo(0),
      RensiAction.listEnd: (_) => _remoteGo(widget.itemCount - 1),
    },
    child: _list(context),
  );

  bool _remoteGo(int index) {
    focusIndex(index);
    return true;
  }

  Widget _list(BuildContext context) => Focus(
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
          if (!focused || (_target != null && _target != i)) return;
          _target = null;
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

  /// En TV, el suelo de lectura a 3 m; `caption` es para ayudas.
  static TextStyle _plotStyle(BuildContext context) {
    final t = RensiType.of(context);
    return RensiFormFactor.of(context).isTv ? t.label : t.caption;
  }

  static double heightOf(BuildContext context) {
    final t = RensiType.of(context);
    final text =
        linesHeight(context, t.bodyStrong, 1) +
        linesHeight(context, t.caption, 1) +
        linesHeight(context, _plotStyle(context), _plotLines(context));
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
    final rest = left == null ? null : formatRemaining(loc, left);
    final facts = [
      if (s.canResume && rest != null)
        loc.fic_time_left(rest.n, rest.time)
      else if (s.isWatched)
        loc.fic_ep_watched,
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
          child: Row(
            children: [
              SizedBox(
                width: 112,
                height: 63,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Opacity(
                      opacity: s.isWatched ? 0.55 : 1,
                      child: RensiArtwork(
                        // Sin fotograma, el fondo de la serie da un lienzo 16:9.
                        url: e.image ?? host.backdrop ?? host.poster,
                        title: host.name,
                      ),
                    ),
                    if (s.isWatched)
                      Center(
                        child: Icon(
                          RensiIcons.watchedOn,
                          color: RensiColors.dark().text,
                          size: 24,
                        ),
                      ),
                    if (s.canResume)
                      Positioned(
                        left: 4,
                        right: 4,
                        bottom: 4,
                        child: RensiProgressBar(
                          value: s.fraction,
                          onImage: true,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ExcludeSemantics(
                  child: Builder(
                    builder: (context) {
                      final tone = RensiTone.of(context);
                      return Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: RensiMarquee(
                                  title,
                                  active: tone.focused && tv,
                                  style: t.bodyStrong.copyWith(
                                    color: tone.primary,
                                  ),
                                ),
                              ),
                              if (fresh) ...[
                                const SizedBox(width: 8),
                                RensiBadge.accent(loc.fic_new.toUpperCase()),
                              ],
                            ],
                          ),
                          if (facts.isNotEmpty)
                            Text(
                              facts.join('  ·  '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: t.caption.copyWith(
                                color: s.canResume
                                    ? tone.accent
                                    : tone.secondary,
                              ),
                            ),
                          if (e.plot != null)
                            Text(
                              e.plot!,
                              maxLines: _plotLines(context),
                              overflow: TextOverflow.ellipsis,
                              style: _plotStyle(context).copyWith(color: tone.secondary),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (tv) return row;
    return Row(
      children: [
        Expanded(child: row),
        IconButton(
          key: ValueKey('f:ficha:episodio-mas:${e.id}'),
          tooltip: loc.fic_ep_actions,
          icon: const Icon(DetailIcons.moreVertical),
          color: RensiColors.of(context).text2,
          onPressed: () => host.openEpisodeMenu(episode),
        ),
      ],
    );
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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < 4; i++)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 6),
                        child: RensiSkeletonBox(
                          height: 40,
                          radius: RensiRadius.control,
                        ),
                      ),
                  ],
                ),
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
  Widget build(BuildContext context) => Column(
    children: [
      for (var i = 0; i < 6; i++)
        const Padding(
          padding: EdgeInsets.fromLTRB(8, 4, 8, 5),
          child: Row(
            children: [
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
            ],
          ),
        ),
    ],
  );
}
