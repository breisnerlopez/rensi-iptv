import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/widgets/groups/group_shelf.dart';
import 'package:rensi_iptv/utils/provider_title.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/category_view_model.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/home/home_layout.dart';
import 'package:rensi_iptv/navigation/home/home_rows.dart';
import 'package:rensi_iptv/navigation/home/home_shelves.dart';
import 'package:rensi_iptv/navigation/home/popular_controller.dart';
import 'package:rensi_iptv/navigation/home/staged_card.dart';
import 'package:rensi_iptv/navigation/my_list.dart';
import 'package:rensi_iptv/navigation/title_menu.dart';
import 'package:rensi_iptv/navigation/resume_point.dart';
import 'package:rensi_iptv/redesign/home_redesign.dart';
import 'package:rensi_iptv/screens/catalog/catalog_labels.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/discovery/discovery_labels.dart';
import 'package:rensi_iptv/services/discovery/discovery_service.dart';
import 'package:rensi_iptv/widgets/cast/cast_history_replay.dart';
import 'package:rensi_iptv/widgets/discovery/discovery_rails.dart';
import 'package:rensi_iptv/widgets/live/remote_list.dart';
import 'package:rensi_iptv/services/tmdb_service.dart' show PopularWindow;

/// Una fila del Inicio de TV. Todas tienen alto conocido, así que la página se
/// ancla por cálculo y no midiendo widgets que aún no existen.
class _HomeRow {
  const _HomeRow({
    required this.id,
    this.title,
    required this.cards,
    required this.keys,
    required this.build,
    required this.spotlight,
    this.greets,
    this.lead = 0,
    this.gap = true,
  });

  /// Estable: al aparecer o irse «Seguir viendo», las demás filas conservan su
  /// estado (posición, foco, carátulas ya pintadas).
  final String id;
  final String? title;

  /// Alto de las tarjetas, anillo y rótulo incluidos.
  final double cards;

  /// Identidad de cada tarjeta, sin repetidos: el foco sigue al título aunque
  /// la fila se reordene.
  final List<String> keys;
  int get count => keys.length;
  final Widget Function(BuildContext context, FocusNode node, int index) build;

  /// De quién puede hablar la línea que va junto al título (el saludo de
  /// «Seguir viendo»). No cambia el alto de la fila.
  final WatchHistory? greets;
  final HomeSpotlight? Function(int index) spotlight;

  /// Lo que queda a la vista por encima al anclarla (los chips de Populares).
  final double lead;
  final bool gap;

  static const double header = 27;

  double get height => (title == null ? 0 : header) + cards + (gap ? 15 : 0);
}

/// Inicio de TV: franja de contexto fija que sigue al foco y, debajo, carriles.
/// El carril enfocado queda siempre en el mismo sitio, entero, y asoma el
/// siguiente. Sin portada gigante: lo primero que se ve es lo que estabas
/// viendo.
class HomeTv extends StatefulWidget {
  const HomeTv({
    super.key,
    this.notices = const SizedBox.shrink(),
    required this.continueWatching,
    required this.episodes,
    required this.categories,
    required this.popular,
    required this.shelves,
    this.group,
    this.onOpenGroupList,
    required this.sent,
    required this.discovery,
    this.layout = const HomeLayout(),
    this.filling = false,
    this.playlistId = '',
    this.hello,
    required this.onCustomize,
    required this.onOpenMine,
    required this.onResume,
    required this.onRemove,
    required this.onMenu,
    required this.onOpen,
    this.onSeeAll,
    this.onSeeAllContinue,
  });

  final List<WatchHistory> continueWatching;
  final Map<String, EpisodeLabel> episodes;
  final List<CategoryViewModel> categories;
  final PopularController popular;
  final HomeShelves shelves;

  /// «De tu grupo». Null o sin grupo: la fila no existe.
  final GroupShelf? group;
  final VoidCallback? onOpenGroupList;
  final CastHistoryStore sent;
  final DiscoveryService discovery;
  final HomeLayout layout;

  /// Siguen llegando filas de categorías: lo que va debajo espera a la última.
  final bool filling;
  final String playlistId;

  /// De quién puede hablar el saludo de «Seguir viendo» ([homeHello]). Solo
  /// lo escuchan la cabecera de esa fila y la franja.
  final HomeHelloNotifier? hello;
  final VoidCallback onCustomize;
  final void Function(MyListCard) onOpenMine;
  final void Function(WatchHistory) onResume;

  /// Ya con confirmación.
  final void Function(WatchHistory) onRemove;

  /// «Más opciones» de «Seguir viendo».
  final void Function(BuildContext tile, WatchHistory) onMenu;
  final void Function(ContentItem) onOpen;
  final void Function(CategoryViewModel)? onSeeAll;
  final VoidCallback? onSeeAllContinue;

  /// Avisos de la app. Ocupan el sitio de la franja mientras se está en la
  /// primera fila; vacíos, no se nota.
  final Widget notices;

  /// Borde superior de la cabecera del carril enfocado.
  static const double anchor = 172;

  @override
  State<HomeTv> createState() => _HomeTvState();
}

class _HomeTvState extends State<HomeTv> {
  /// Sin franja queda una línea de 20 dp. Con un aviso, lo que él mida.
  double get _top => math.max(widget.layout.strip ? 160 : 52,
      _noticeHeight == 0 ? 0 : 24 + _noticeHeight + 8);
  static const double _pad = HomeTv.anchor - 160;
  static const double _ring = RensiFocusSpec.ringReserve;

  /// Título y «quedan…» bajo la tarjeta de Seguir viendo.
  static const double _caption = 46;

  /// 16 desde el raíl hasta la IMAGEN; 32 de zona segura a la derecha.
  static const EdgeInsets _sides =
      EdgeInsets.only(left: 16 - _ring, right: 32 - _ring);

  /// Sin guardar el desplazamiento: los carriles lo leerían como suyo.
  final ScrollController _scroll = ScrollController(keepScrollOffset: false);
  final Map<String, RemoteListController> _rails = {};
  /// Tarjeta recordada en cada fila.
  final Map<String, String> _remembered = {};
  final ValueNotifier<HomeSpotlight?> _spotlight = ValueNotifier(null);
  Timer? _spotTimer;

  List<_HomeRow> _rows = const [];
  String? _focusedRow;

  double _noticeHeight = 0;
  final FocusNode _notice = FocusNode(
      debugLabel: 'inicio:aviso', canRequestFocus: false, skipTraversal: true);

  /// En la primera fila, o en el aviso que tiene encima.
  final ValueNotifier<bool> _atTop = ValueNotifier(true);
  bool _hasFocus = false;

  /// El usuario ya ha pulsado algo: el foco es suyo y no se le mueve.
  bool _touched = false;

  /// Fila y tarjeta en las que se estaba cuando Android cerró la app.
  late List<String>? _resume =
      ResumePoint.takeFocus(widget.playlistId, AppSection.home)?.split('\n');

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
    _sent.addListener(_onSent);
    widget.hello?.addListener(_onClock);
    _minute = _clockMinute();
  }

  /// Ha corrido el reloj (o llegó el veredicto del saludo): la hora de fin de
  /// la franja, a la de ahora. No repinta nada más.
  void _onClock() {
    if (mounted) _refreshSpotlight();
  }

  /// Minuto en que se miró el reloj por última vez.
  int _minute = 0;
  static int _clockMinute() {
    final now = clock.now();
    return now.hour * 60 + now.minute;
  }

  late final CastHistoryStore _sent = widget.sent;
  void _onSent() => setState(_update);

  /// Fila a la que llevar el foco cuando se quite lo que hay encima (un aviso,
  /// un menú): mientras tanto el foco es suyo.
  int? _focusOnReturn;
  bool _routeCurrent = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = ModalRoute.isCurrentOf(context) ?? true;
    final back = current && !_routeCurrent;
    _routeCurrent = current;
    _update();
    final row = _focusOnReturn;
    if (!back || row == null) return;
    _focusOnReturn = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Si el foco ya ha vuelto a una tarjeta que sigue ahí, es la suya.
      if (mounted && _routeCurrent && !_hasFocus && _rows.isNotEmpty) {
        _focusRow(row.clamp(0, _rows.length - 1));
      }
    });
  }

  @override
  void didUpdateWidget(HomeTv old) {
    super.didUpdateWidget(old);
    if (old.hello != widget.hello) {
      old.hello?.removeListener(_onClock);
      widget.hello?.addListener(_onClock);
    }
    _update();
    if (!listEquals(old.continueWatching, widget.continueWatching)) {
      _sent.load(); // quizá se acaba de quitar uno
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _sent.removeListener(_onSent);
    widget.hello?.removeListener(_onClock);
    _spotTimer?.cancel();
    _scroll.dispose();
    _spotlight.dispose();
    _notice.dispose();
    _atTop.dispose();
    super.dispose();
  }

  void _update() {
    final before = [for (final r in _rows) r.id];
    _rows = _buildRows();
    if (_rows.isEmpty) return;
    final top = _focusedRow == null || _focusedRow == _rows.first.id;
    if (top != _atTop.value) {
      // Entró o se fue una fila por encima. Se está construyendo: después.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _atTop.value = _focusedRow == null || _focusedRow == _rows.first.id;
        }
      });
    }
    _spotlight.value ??= _rows.first.spotlight(0);
    _refreshSpotlight();
    if (_restore()) return;
    if (before.isEmpty) return;
    final focused = _focusedRow;
    if (focused == null) {
      if (_rows.first.id != before.first) {
        _spotlight.value = _rows.first.spotlight(0);
      }
      return;
    }
    final now = _rows.indexWhere((r) => r.id == focused);
    final was = before.indexOf(focused);
    if (now == was && _rows.first.id == before.first) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (now < 0) {
        // Se fue la fila en la que estaba (último «Seguir viendo» retirado).
        final i = was.clamp(0, _rows.length - 1);
        if (!_hasFocus && !_touched) {
          _anchor(i, jump: true);
        } else if (_routeCurrent) {
          _focusRow(i);
        } else {
          // Con un aviso encima, pedir el foco se lo quitaría: sus botones
          // dejarían de alcanzarse con la cruceta.
          _focusOnReturn = i;
          _anchor(i, jump: true);
        }
      } else if (!_touched && _hasFocus) {
        // «Seguir viendo» llegó después que el catálogo, y nadie ha tocado el
        // mando: el foco inicial le corresponde.
        _focusRow(0);
      } else {
        // Entró una fila por encima: que lo que se mira no se mueva.
        _anchor(now, jump: true);
      }
    });
  }

  /// Vuelve a la tarjeta de la sesión anterior en cuanto aparece su fila.
  bool _restore() {
    final saved = _resume;
    if (saved == null || saved.length != 2 || _touched) return false;
    final row = _rows.indexWhere((r) => r.id == saved.first);
    if (row < 0) return false;
    final card = _rows[row].keys.indexOf(saved.last);
    _resume = null;
    if (card < 0) return false;
    _remembered[saved.first] = saved.last;
    _touched = true;
    // Dos fotogramas: el `autofocus` de la primera fila va antes.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _hasFocus ? _focusRow(row, card: card) : _anchor(row, jump: true);
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    });
    return true;
  }

  /// Lo que se ve arriba es de la tarjeta enfocada, también si acaba de cambiar
  /// lo que le queda por ver.
  void _refreshSpotlight() {
    final row = _rows.where((r) => r.id == _focusedRow).firstOrNull;
    if (row == null) return;
    final i = row.keys.indexOf(_remembered[row.id] ?? '');
    final next = i < 0 ? null : row.spotlight(i);
    final shown = _spotlight.value;
    if (next == null ||
        shown?.id == next.id &&
            shown?.title == next.title &&
            shown?.ends == next.ends &&
            listEquals(shown?.meta, next.meta)) {
      return;
    }
    _spotlight.value = next;
  }

  // --- Filas ----------------------------------------------------------------

  static const String _more = 'more';

  /// Alto de una fila de carátulas con su rótulo. Se mide una vez por tanda de
  /// filas: puede haber cientos.
  double _posterRow = 0;

  static List<E> _unique<E>(Iterable<E> items, String Function(E) keyOf) {
    final seen = <String>{};
    return [
      for (final e in items)
        if (seen.add(keyOf(e))) e,
    ];
  }

  static String _itemKey(ContentItem it) => '${it.contentType.name}:${it.id}';

  /// Una serie es la misma tarjeta aunque se pase al episodio siguiente.
  static String _watchKey(WatchHistory h) => h.seriesId == null
      ? '${h.contentType.name}:${h.streamId}'
      : 'series:${h.seriesId}';

  VoidCallback? _seeAll(CategoryViewModel? c) =>
      c == null || widget.onSeeAll == null ? null : () => widget.onSeeAll!(c);

  List<_HomeRow> _buildRows() {
    final rows = HomeCategoryRows.of(widget.categories, widget.layout,
        movies: widget.shelves.movies, series: widget.shelves.series);
    _posterRow =
        RensiPosterCard.sizeOf(context, width: RensiMetrics.tv.posterWidth)
            .height;
    // Una fila que entra por encima de la enfocada se la lleva de lo construido,
    // y el foco con ella.
    final blocks = widget.layout.visible.toList();
    final last = blocks.indexOf(HomeBlock.categories);
    final shown = [
        for (final block in widget.filling && last >= 0
            ? blocks.take(last + 1)
            : blocks)
          ...switch (block) {
            HomeBlock.continueWatching => _continueRow(),
            HomeBlock.fromPhone => _sentRow(),
            HomeBlock.upNext => _upNextRow(),
            HomeBlock.newEpisodes => _newEpisodesRow(),
            HomeBlock.because => _becauseRows(),
            HomeBlock.myList => _myListRow(),
            HomeBlock.group => _groupRow(),
            HomeBlock.recentMovies => _itemsRow('recent_movies',
                block.title(context), widget.shelves.movies,
                onMore: _seeAll(rows.allMovies)),
            HomeBlock.recentSeries => _itemsRow('recent_series',
                block.title(context), widget.shelves.series,
                onMore: _seeAll(rows.allSeries)),
            HomeBlock.popular => _popularRows(),
            HomeBlock.categories => [
                for (final c in rows.shown)
                  ..._itemsRow(
                    'c:${c.category.type.name}:${c.category.categoryId}',
                    homeRowTitle(context, c, rows.shown),
                    c.contentItems,
                    onMore: _seeAll(c),
                  ),
              ],
          },
    ];
    return [
        ...shown,
        if (!widget.filling || shown.isEmpty) _HomeRow(
          id: 'customize',
          cards: 56,
          keys: const ['customize'],
          gap: false,
          spotlight: (_) => null,
          build: (context, node, _) => _WindowChip(
            key: const ValueKey('f:home:customize'),
            node: node,
            width: 224,
            label: context.loc.nav_home_customize,
            active: false,
            onTap: widget.onCustomize,
          ),
        ),
    ];
  }

  List<_HomeRow> _continueRow() {
    const m = RensiMetrics.tv;
    final cw = _unique(widget.continueWatching, _watchKey);
    if (cw.isEmpty) return const [];
    final alma = Alma.of(context);
    return [
      _HomeRow(
        id: 'continue',
        title: context.loc.continue_watching,
        greets: cw.first,
        cards: m.landscapeHeight + 2 * _ring + _caption,
        keys: [
          for (final h in cw) _watchKey(h),
          if (widget.onSeeAllContinue != null) _more,
        ],
        spotlight: (i) => i >= cw.length ? null : _continueSpotlight(cw[i]),
        build: (context, node, i) => i >= cw.length
            ? _SeeAllCard(
                node: node,
                width: m.landscapeWidth,
                height: m.landscapeHeight,
                onTap: widget.onSeeAllContinue!,
              )
            : _ContinueCard(
                node: node,
                entry: cw[i],
                episode: widget.episodes[cw[i].streamId],
                ends: watchEnds(alma, cw[i]),
                onTap: () => widget.onResume(cw[i]),
                onMenu: (tile) => widget.onMenu(tile, cw[i]),
              ),
      ),
    ];
  }

  /// Lo que enviaron los teléfonos de una fuente que esta TV no tiene.
  List<_HomeRow> _sentRow() {
    const m = RensiMetrics.tv;
    final sent = _unique(_sent.items, _sentKey);
    if (sent.isEmpty) return const [];
    return [
      _HomeRow(
        id: 'from_phone',
        title: context.loc.cst_sent_row,
        cards: m.landscapeHeight + 2 * _ring + _caption,
        keys: [for (final h in sent) _sentKey(h)],
        spotlight: (i) => _continueSpotlight(sent[i]),
        build: (context, node, i) => _ContinueCard(
          node: node,
          entry: sent[i],
          episode: null,
          onTap: () => CastHistoryReplay.play(context, sent[i]),
          onMenu: (_) => widget.onRemove(sent[i]),
        ),
      ),
    ];
  }

  static String _sentKey(WatchHistory h) => '${h.playlistId} ${_watchKey(h)}';

  double get _landscapeRow => RensiLandscapeCard.sizeOf(context,
          width: RensiMetrics.tv.landscapeWidth)
      .height;

  List<_HomeRow> _upNextRow() {
    final items = _unique(
        widget.discovery.upNextRow(
            besideContinueWatching:
                !widget.layout.hidden.contains(HomeBlock.continueWatching)),
        (i) => i.id);
    if (items.isEmpty) return const [];
    return [
      _HomeRow(
        id: 'up_next',
        title: context.loc.dsc_up_next,
        cards: _landscapeRow,
        keys: [for (final i in items) i.id],
        spotlight: (n) => HomeSpotlight(
          id: 'dsc:${items[n].id}',
          title: catalogTitle(items[n].version.name, items[n].title),
          meta: DiscoveryLabels.details(context.loc, items[n],
              source: !items[n].isFrom(AppState.currentPlaylist)),
          synopsis: items[n].episode?.title,
          backdrop: items[n].version.backdrop,
        ),
        build: (context, node, n) => UpNextCard(
          key: ValueKey('f:home:up_next:${items[n].id}'),
          item: items[n],
          focusNode: node,
          width: RensiMetrics.tv.landscapeWidth,
          reveal: const RensiReveal.none(),
        ),
      ),
    ];
  }

  List<_HomeRow> _newEpisodesRow() {
    final items = _unique(widget.discovery.newEpisodes, (i) => i.id);
    if (items.isEmpty) return const [];
    return [
      _HomeRow(
        id: 'new_episodes',
        title: context.loc.dsc_new_episodes,
        cards: _landscapeRow,
        keys: [for (final i in items) i.id],
        spotlight: (n) => HomeSpotlight(
          id: 'dsc:${items[n].id}',
          title: catalogTitle(items[n].version.name, items[n].title),
          meta: [DiscoveryLabels.newEpisodes(context.loc, items[n])],
          backdrop: items[n].version.backdrop,
        ),
        build: (context, node, n) => NewEpisodesCard(
          key: ValueKey('f:home:new_episodes:${items[n].id}'),
          item: items[n],
          focusNode: node,
          width: RensiMetrics.tv.landscapeWidth,
          reveal: const RensiReveal.none(),
        ),
      ),
    ];
  }

  List<_HomeRow> _becauseRows() => [
        for (final row in widget.discovery.because)
          _HomeRow(
            id: 'because:${row.id}',
            title: context.loc.dsc_because(cleanProviderTitle(row.seed)),
            cards: _posterRow,
            keys: [for (final e in row.items) e.key],
            spotlight: (n) => HomeSpotlight.entry(
              row.items[n],
              series: row.id.startsWith('s:'),
              tmdbId: row.tmdb[row.items[n].key],
              resolve: () => widget.discovery.resolve(row.items[n],
                  series: row.id.startsWith('s:')),
            ),
            build: (context, node, n) => DiscoveryPosterCard(
              key: ValueKey('f:home:because:${row.items[n].key}'),
              entry: row.items[n],
              series: row.id.startsWith('s:'),
              focusNode: node,
              width: RensiMetrics.tv.posterWidth,
              reveal: const RensiReveal.none(),
            ),
          ),
      ];

  List<_HomeRow> _myListRow() {
    final mine = _unique(widget.shelves.myList, (c) => c.key);
    if (mine.isEmpty) return const [];
    return [
      _HomeRow(
        id: 'mylist',
        title: context.loc.nav_my_list,
        cards: _posterRow,
        keys: [for (final c in mine) c.key],
        spotlight: (i) => _itemSpotlight(mine[i].content, mine[i].origin.id),
        build: (context, node, i) => _PosterCard(
          node: node,
          item: mine[i].content,
          badge: mine[i].fromActivePlaylist ? null : mine[i].origin.name,
          onTap: () => widget.onOpenMine(mine[i]),
          onMenu: (tile) => TitleMenu.show(tile, mine[i].content,
              origin: mine[i].origin, favoriteIds: mine[i].favIds),
        ),
      ),
    ];
  }

  /// «De tu grupo»: lo recomendado que está en MI proveedor y, al final, la
  /// tarjeta que abre la lista («No está en tu proveedor (3)»).
  List<_HomeRow> _groupRow() {
    final shelf = widget.group;
    final openList = widget.onOpenGroupList;
    if (shelf == null || !shelf.visible || openList == null) return const [];
    final cards = _unique(shelf.cards, (c) => c.key);
    return [
      _HomeRow(
        id: 'group',
        title: context.loc.grp_fila_title,
        cards: _posterRow,
        keys: [for (final c in cards) c.key, 'grupo:lista'],
        spotlight: (i) => i >= cards.length
            ? null
            : _itemSpotlight(cards[i].content, cards[i].target.playlistId),
        build: (context, node, i) => i >= cards.length
            ? GroupShelfTile(
                node: node,
                width: RensiMetrics.tv.posterWidth,
                height: RensiMetrics.tv.posterHeight,
                reveal: const RensiReveal.none(),
                label: shelf.tileLabel(context),
                onTap: openList,
              )
            : _PosterCard(
                node: node,
                item: cards[i].content,
                badge: cards[i].by.isEmpty
                    ? null
                    : context.loc.grp_fila_by(cards[i].by),
                onTap: () => shelf.open(context, cards[i], widget.onOpen),
                onMenu: (_) => openList(),
              ),
      ),
    ];
  }

  List<_HomeRow> _popularRows() {
    final popular = _unique(widget.popular.results,
        (r) => '${r.tmdb.mediaType.name}:${r.tmdb.id}');
    if (popular.isEmpty) return const [];
    return [
      _HomeRow(
        id: 'popular_window',
        title: context.loc.popular_section_title,
        cards: 44,
        keys: [for (final w in PopularWindow.values) w.name],
        gap: false,
        spotlight: (_) =>
            PopularController.spotlightOf(popular.first),
        build: (context, node, i) {
          final w = PopularWindow.values[i];
          return _WindowChip(
            node: node,
            label: PopularController.windowLabel(context, w),
            active: widget.popular.window == w,
            onTap: () {
              _remembered.remove('popular');
              widget.popular.select(w);
            },
          );
        },
      ),
      _HomeRow(
        id: 'popular',
        cards: _posterRow,
        lead: _HomeRow.header + 44,
        keys: [
          for (final r in popular) '${r.tmdb.mediaType.name}:${r.tmdb.id}',
        ],
        spotlight: (i) =>
            PopularController.spotlightOf(popular[i]),
        build: (context, node, i) => _PosterCard(
          node: node,
          item: PopularController.itemOf(popular[i]),
          badge: PopularController.owned(popular[i])
              ? null
              : context.loc.search_not_in_lists,
          onTap: () => widget.popular.open(context, popular[i], widget.onOpen),
          onMenu: (tile) => widget.popular.menu(tile, popular[i]),
        ),
      ),
    ];
  }

  List<_HomeRow> _itemsRow(String id, String title, List<ContentItem> source,
      {VoidCallback? onMore}) {
    // El controlador carga 13 por categoría: 12 a la vista y uno que delata que
    // hay más.
    final all = _unique(source, _itemKey);
    if (all.isEmpty) return const [];
    final more = onMore != null && all.length > 12;
    final items = all.take(12).toList();
    return [
      _HomeRow(
        id: id,
        title: title,
        cards: _posterRow,
        keys: [for (final it in items) _itemKey(it), if (more) _more],
        spotlight: (i) =>
            i >= items.length ? null : _itemSpotlight(items[i], widget.playlistId),
        build: (context, node, i) => i >= items.length
            ? _SeeAllCard(
                node: node,
                width: RensiMetrics.tv.posterWidth,
                height: RensiMetrics.tv.posterHeight,
                onTap: onMore!,
              )
            : _PosterCard(
                node: node,
                item: items[i],
                onTap: () => widget.onOpen(items[i]),
                onMenu: (tile) => TitleMenu.show(tile, items[i]),
              ),
      ),
    ];
  }

  HomeSpotlight _itemSpotlight(ContentItem item, String playlistId) =>
      HomeSpotlight.item(item,
          ask: widget.shelves.filter?.isPublicItem(playlistId, item) ?? false);

  HomeSpotlight _continueSpotlight(WatchHistory h) {
    final e = widget.episodes[h.streamId];
    final caption = watchCaption(context, h, e);
    Future<HomeSpotlight?>? found;
    return HomeSpotlight(
      id: 'h:${h.streamId}',
      title: watchTitle(h, e),
      meta: [
        if (caption.isNotEmpty) caption,
        // El título del episodio; la sinopsis es la de la serie.
        if (e != null && h.title != e.series) h.title,
      ],
      ends: watchEnds(Alma.of(context), h),
      series: h.contentType == ContentType.series,
      lookup: () => found ??=
          spotlightOfWatched(h).catchError((Object _) => null),
    );
  }

  static double _extent(_HomeRow r) => switch (r.id) {
        'continue' ||
        'from_phone' ||
        'up_next' ||
        'new_episodes' =>
          RensiMetrics.tv.landscapeWidth + RensiMetrics.tv.cardGap,
        'popular_window' => 140,
        'customize' => 240,
        _ => RensiMetrics.tv.posterWidth + RensiMetrics.tv.cardGap,
      };

  // --- Foco y desplazamiento ------------------------------------------------

  RemoteListController _rail(String id) =>
      _rails.putIfAbsent(id, RemoteListController.new);

  double _offsetOf(int row) {
    var y = 0.0;
    for (var i = 0; i < row; i++) {
      y += _rows[i].height;
    }
    return y - _rows[row].lead;
  }

  void _anchor(int row, {bool jump = false}) {
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    final to = _offsetOf(row).clamp(p.minScrollExtent, p.maxScrollExtent);
    if ((to - p.pixels).abs() < 0.5) return;
    final d = jump || RensiKeyRepeat.active
        ? Duration.zero
        : RensiMotion.resolve(context, RensiMotion.scroll);
    d == Duration.zero
        ? p.jumpTo(to)
        : p.animateTo(to, duration: d, curve: RensiMotion.enter);
  }

  void _focusRow(int row, {int? card}) {
    if (row < 0 || row >= _rows.length) return;
    final id = _rows[row].id;
    _anchor(row);
    if (_rail(id).isAttached) {
      card == null ? _rail(id).focus() : _rail(id).focusIndex(card);
    } else {
      _anchor(row, jump: true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _rail(id).focus();
      });
    }
  }

  void _cross(String from, int direction) {
    final i = _rows.indexWhere((r) => r.id == from);
    if (i == 0 && direction < 0) {
      _notice.traversalDescendants.firstOrNull?.requestFocus();
    } else if (i >= 0) {
      _focusRow(i + direction);
    }
  }

  /// ABAJO sale del aviso a la primera fila, si no le quedan más botones.
  KeyEventResult _onNoticeKey(FocusNode node, KeyEvent event) {
    final from = FocusManager.instance.primaryFocus;
    if (event is KeyUpEvent ||
        event.logicalKey != LogicalKeyboardKey.arrowDown ||
        from == null ||
        node.traversalDescendants.any((n) => n.rect.top >= from.rect.bottom)) {
      return KeyEventResult.ignored;
    }
    _focusRow(0);
    return KeyEventResult.handled;
  }

  void _onNoticeSize(double height) {
    if (!mounted || height == _noticeHeight) return;
    setState(() => _noticeHeight = height);
    // Se fue con el mando dentro (la última cuenta quedó conectada).
    if (height == 0 &&
        TickerMode.of(context) &&
        (ModalRoute.of(context)?.isCurrent ?? true) &&
        FocusManager.instance.primaryFocus is FocusScopeNode) {
      _focusRow(0);
    }
  }

  void _onCardFocus(String row, int index) {
    final focused = _rows.where((r) => r.id == row).firstOrNull;
    if (focused == null || index >= focused.count) return;
    _remembered[row] = focused.keys[index];
    // Sin temporizador: el reloj se mira al mover el foco, y si cambió el
    // minuto se rehacen el saludo y la hora de fin (o callan).
    final minute = _clockMinute();
    if (minute != _minute) {
      _minute = minute;
      if (Alma.permite(AlmaPieza.hora)) widget.hello?.tick();
    }
    ResumePoint.rememberFocus(
        widget.playlistId, AppSection.home, '$row\n${focused.keys[index]}');
    if (_focusedRow != row) {
      _focusedRow = row;
      _atTop.value = _rows.first.id == row;
      final i = _rows.indexWhere((r) => r.id == row);
      if (i >= 0) _anchor(i);
    }
    _spotTimer?.cancel();
    _spotTimer = Timer(RensiMotion.backdropDelay, () {
      if (!mounted) return;
      final r = _rows.where((r) => r.id == row).firstOrNull;
      if (r == null || index >= r.count) return;
      final next = r.spotlight(index);
      if (next != null) _spotlight.value = next;
    });
  }

  /// Escucha al teclado y no a un `Focus`: el carril consume las flechas y
  /// aquí no llegarían. No consume nada.
  bool _onKey(KeyEvent event) {
    if (event is KeyDownEvent && _hasFocus) _touched = true;
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return RensiScreen(
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (f) => _hasFocus = f,
        child: LayoutBuilder(builder: (context, box) {
          final last = _rows.isEmpty ? 0.0 : _rows.last.height;
          return Stack(children: [
            PositionedDirectional(
              end: 0,
              top: 0,
              width: math.min(512, box.maxWidth),
              height: 288,
              child: widget.layout.strip
                  ? _Backdrop(spotlight: _spotlight)
                  : const SizedBox.shrink(),
            ),
            PositionedDirectional(
              start: 16,
              end: 32,
              top: 24,
              height: widget.layout.strip ? _ContextStrip.height : 24,
              child: ValueListenableBuilder(
                valueListenable: _atTop,
                builder: (context, atTop, _) => atTop && _noticeHeight > 0
                    ? const SizedBox.shrink()
                    : widget.layout.strip
                        ? _ContextStrip(spotlight: _spotlight)
                        : _ContextLine(spotlight: _spotlight),
              ),
            ),
            PositionedDirectional(
              start: 16,
              end: 32,
              top: 24,
              child: ValueListenableBuilder(
                valueListenable: _atTop,
                builder: (context, atTop, child) => Offstage(
                  offstage: !atTop,
                  child: ExcludeFocus(excluding: !atTop, child: child!),
                ),
                child: Focus(
                  focusNode: _notice,
                  onKeyEvent: _onNoticeKey,
                  child: _Measured(
                      onHeight: _onNoticeSize, child: widget.notices),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: _top,
              bottom: 0,
              child: ListView.builder(
                key: const ValueKey('home_rows'),
                controller: _scroll,
                // Sitio para anclar también el último carril.
                padding: EdgeInsets.only(
                  top: _pad,
                  bottom:
                      math.max(24, box.maxHeight - _top - _pad - last),
                ),
                cacheExtent: 420,
                itemCount: _rows.length,
                // Altos exactos: al entrar una fila por encima, una lista sin
                // ellos conserva posiciones viejas y el ancla se descoloca.
                itemExtentBuilder: (i, _) =>
                    i < _rows.length ? _rows[i].height : null,
                findChildIndexCallback: (key) {
                  final i = _rows.indexWhere(
                      (r) => r.id == (key as ValueKey<String>).value);
                  return i < 0 ? null : i;
                },
                itemBuilder: (context, i) => _rowWidget(context, i),
              ),
            ),
          ]);
        }),
      ),
    );
  }

  static Widget _rowTitle(String title, RensiType t, RensiColors c) =>
      Semantics(
        header: true,
        child: Text(title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.heading.copyWith(color: c.text)),
      );

  /// El título de «Seguir viendo» con el saludo en la misma línea, si hay algo
  /// que decir ahora. La frase se hace aquí: cuando llega el veredicto o corre
  /// el reloj ([HomeHelloNotifier]), no en cada fotograma.
  Widget _greetedTitle(BuildContext context, _HomeRow r, HomeHello? hello,
      RensiType t, RensiColors c) {
    final first = r.greets!;
    final note = homeHello(
        Alma.of(context), first, widget.episodes[first.streamId], hello);
    if (note == null) return _rowTitle(r.title!, t, c);
    // Se lee con el título, no suelto.
    return MergeSemantics(
      child: Semantics(
        header: true,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(r.title!,
                maxLines: 1, style: t.heading.copyWith(color: c.text)),
            const SizedBox(width: RensiSpace.s3),
            Expanded(
              child: AlmaDetalle(
                builder: (_) => Text(note,
                    key: const ValueKey('home_hello'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.body.copyWith(color: c.text2)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// El sitio de una carátula que aún no se ha montado.
  static Widget _block(_HomeRow r, RensiColors c) => Padding(
        padding: const EdgeInsets.all(_ring),
        child: SizedBox(
          width: _extent(r) - RensiMetrics.tv.cardGap,
          height: _extent(r) > 150
              ? RensiMetrics.tv.landscapeHeight
              : RensiMetrics.tv.posterHeight,
          child: DecoratedBox(
            decoration: BoxDecoration(
                color: c.surface2, borderRadius: RensiRadius.imageAll),
          ),
        ),
      );

  Widget _rowWidget(BuildContext context, int i) {
    final r = _rows[i];
    if (r.id.startsWith('c:')) RedesignHome.debugRailBuilds++;
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    return SizedBox(
      key: ValueKey(r.id),
      height: r.height,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (r.title != null)
            SizedBox(
              height: _HomeRow.header,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: r.greets == null || widget.hello == null
                    ? _rowTitle(r.title!, t, c)
                    : ValueListenableBuilder(
                        valueListenable: widget.hello!,
                        builder: (context, hello, _) =>
                            _greetedTitle(context, r, hello, t, c),
                      ),
              ),
            ),
          SizedBox(
            height: r.cards,
            child: RemoteList(
              axis: Axis.horizontal,
              controller: _rail(r.id),
              itemKey: (index) => r.keys[index],
              initialKey: _remembered[r.id],
              onMoved: (index) => _remembered[r.id] = r.keys[index],
              autofocus: i == 0,
              itemCount: r.count,
              itemExtent: _extent(r),
              padding: Directionality.of(context) == TextDirection.rtl
                  ? _sides.flipped
                  : _sides,
              onFocusIndex: (index) => _onCardFocus(r.id, index),
              onCross: (d) => _cross(r.id, d),
              ahead: 1,
              itemBuilder: (context, index, node) => Align(
                alignment: AlignmentDirectional.topStart,
                child: StagedCard(
                  waiting: _block(r, c),
                  // Hasta que se pulsa algo no hay fila que entre: todo de una.
                  now: !_touched ||
                      r.cards < 100 || // chips: no cuestan nada
                      r.id == _focusedRow ||
                      r.keys[index] == (_remembered[r.id] ?? r.keys.first),
                  builder: (context) => r.build(context, node, index),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Dice lo que mide su hijo, tras cada cambio.
class _Measured extends SingleChildRenderObjectWidget {
  const _Measured({required this.onHeight, super.child});
  final ValueChanged<double> onHeight;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMeasured(onHeight);

  @override
  void updateRenderObject(BuildContext context, _RenderMeasured render) =>
      render.onHeight = onHeight;
}

class _RenderMeasured extends RenderProxyBox {
  _RenderMeasured(this.onHeight);
  ValueChanged<double> onHeight;
  double _last = 0;

  @override
  void performLayout() {
    super.performLayout();
    final height = size.height;
    if (height == _last) return;
    _last = height;
    WidgetsBinding.instance.addPostFrameCallback((_) => onHeight(height));
  }
}

// ---------------------------------------------------------------------------
// Franja de contexto y fondo
// ---------------------------------------------------------------------------

class _ContextStrip extends StatelessWidget {
  const _ContextStrip({required this.spotlight});
  final ValueNotifier<HomeSpotlight?> spotlight;

  static const double height = 132;

  @override
  Widget build(BuildContext context) {
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    return _SpotlightDetail(
      spotlight: spotlight,
      builder: (context, s) {
        if (s == null) return const SizedBox.shrink();
        // Solo se mide al cambiar de título, no en cada cuadro.
        final scaler = MediaQuery.textScalerOf(context);
        double line(TextStyle style) =>
            scaler.scale(style.fontSize!) * (style.height ?? 1.2);
        final short = _fits(context, s.title, t.display, scaler);
        final title = short ? t.display : t.title;
        final titleLines =
            short || _fits(context, s.title, title, scaler) ? 1 : 2;
        final meta = math.max(22.0, line(t.body));
        final room = height -
            titleLines * line(title) -
            RensiSpace.s1 -
            meta;
        final lines = (room / line(t.body) + 0.01).floor().clamp(0, 3);
        return ExcludeSemantics(
          // La tarjeta enfocada ya lo dice todo: leerlo aquí sería repetir.
          child: Column(
            key: const ValueKey('home_context'),
            crossAxisAlignment: CrossAxisAlignment.start,
            // Desde arriba: la sinopsis llega después y no debe mover el título.
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: _titleWidth),
                child: Text(s.title,
                    maxLines: titleLines,
                    overflow: TextOverflow.ellipsis,
                    style: title.copyWith(color: c.text)),
              ),
              const SizedBox(height: RensiSpace.s1),
              SizedBox(
                height: meta,
                child: Row(children: [
                  if (s.rating != null) ...[
                    Icon(RensiIcons.favoriteOn, size: 16, color: c.gold),
                    const SizedBox(width: 4),
                    Text(
                        switch (double.tryParse(s.rating!)) {
                          final r? =>
                            CatalogLabels(context, series: false).rating(r),
                          null => s.rating!,
                        },
                        style: t.body.copyWith(color: c.text)),
                    const SizedBox(width: RensiSpace.s3),
                  ],
                  Flexible(
                    child: Text(s.facts.join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.body.copyWith(color: c.text2)),
                  ),
                ]),
              ),
              if (lines > 0 && s.synopsis != null)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Text(s.synopsis!,
                      key: const ValueKey('home_synopsis'),
                      maxLines: lines,
                      overflow: TextOverflow.ellipsis,
                      style: t.body.copyWith(color: c.text2)),
                ),
            ],
          ),
        );
      },
    );
  }

  static const double _titleWidth = 620;

  static bool _fits(BuildContext context, String text, TextStyle style,
      TextScaler scaler) {
    final p = TextPainter(
      text: TextSpan(text: text, style: style),
      maxLines: 1,
      textScaler: scaler,
      textDirection: Directionality.of(context),
    )..layout(maxWidth: _titleWidth);
    final fits = !p.didExceedMaxLines;
    p.dispose();
    return fits;
  }
}

/// Sin franja: una línea con el título y sus datos.
class _ContextLine extends StatelessWidget {
  const _ContextLine({required this.spotlight});
  final ValueNotifier<HomeSpotlight?> spotlight;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: spotlight,
        builder: (context, s, _) => ExcludeSemantics(
          child: Text(
            [if (s != null) s.title, ...?s?.facts].join(' · '),
            key: const ValueKey('home_context'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: RensiType.of(context)
                .body
                .copyWith(color: RensiColors.of(context).text2),
          ),
        ),
      );
}

class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.spotlight});
  final ValueNotifier<HomeSpotlight?> spotlight;

  @override
  Widget build(BuildContext context) {
    final bg = RensiColors.of(context).bg;
    final clear = bg.withValues(alpha: 0);
    return ExcludeSemantics(
      child: IgnorePointer(
        child: Stack(fit: StackFit.expand, children: [
          _SpotlightDetail(
            spotlight: spotlight,
            builder: (context, s) {
              final url = s?.backdrop;
              return AnimatedSwitcher(
                duration: RensiMotion.resolve(context, RensiMotion.backdrop),
                // Los degradados, solo con imagen: son media pantalla de
                // mezcla en cada cuadro.
                layoutBuilder: (current, previous) => Stack(
                  fit: StackFit.expand,
                  children: [
                    ...previous,
                    if (current != null) current,
                    if (url != null || previous.isNotEmpty) ...[
                      _fade(
                        begin: AlignmentDirectional.centerStart,
                        end: AlignmentDirectional.centerEnd,
                        colors: [bg, bg.withValues(alpha: 0.35), clear],
                        stops: const [0, 0.5, 1],
                      ),
                      _fade(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [bg, bg.withValues(alpha: 0.6), clear],
                        stops: const [0, 0.45, 1],
                      ),
                    ],
                  ],
                ),
                child: url == null
                    ? const SizedBox.expand(key: ValueKey('none'))
                    : CachedNetworkImage(
                        key: ValueKey(url),
                        imageUrl: url,
                        fit: BoxFit.cover,
                        width: double.infinity,
                        height: double.infinity,
                        memCacheWidth: 960,
                        // Ya lo funde el AnimatedSwitcher.
                        fadeInDuration: Duration.zero,
                        errorWidget: (_, __, ___) => const SizedBox.expand(),
                      ),
              );
            },
          ),
        ]),
      ),
    );
  }

  static Widget _fade({
    required AlignmentGeometry begin,
    required AlignmentGeometry end,
    required List<Color> colors,
    required List<double> stops,
  }) =>
      DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
              begin: begin, end: end, colors: colors, stops: stops),
        ),
      );
}

/// Completa el título enfocado con lo guardado ([HomeSpotlight.lookup]) y, si
/// falta sinopsis o fondo, con [MovieDetail].
class _SpotlightDetail extends StatefulWidget {
  const _SpotlightDetail({required this.spotlight, required this.builder});
  final ValueNotifier<HomeSpotlight?> spotlight;
  final Widget Function(BuildContext, HomeSpotlight?) builder;

  @override
  State<_SpotlightDetail> createState() => _SpotlightDetailState();
}

class _SpotlightDetailState extends State<_SpotlightDetail> {
  HomeSpotlight? _shown;
  Timer? _panelTimer;

  @override
  void initState() {
    super.initState();
    widget.spotlight.addListener(_changed);
    _shown = widget.spotlight.value;
    WidgetsBinding.instance.addPostFrameCallback((_) => _complete());
  }

  @override
  void dispose() {
    _panelTimer?.cancel();
    widget.spotlight.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    void apply() {
      if (!mounted) return;
      final next = widget.spotlight.value, was = _shown;
      // Solo ha corrido el reloj: lo ya completado (sinopsis, fondo) vale, y
      // lo que se esté completando sigue su curso. La hora se lee al pintar.
      if (was != null &&
          next != null &&
          next.ends != was.ends &&
          next.id == was.id &&
          next.title == was.title &&
          listEquals(next.meta, was.meta)) {
        setState(() {});
        return;
      }
      setState(() => _shown = next);
      _complete();
    }

    // Puede cambiar desde didUpdateWidget del padre, en plena construcción.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => apply());
    } else {
      apply();
    }
  }

  Future<void> _complete() async {
    _panelTimer?.cancel();
    var s = _shown;
    if (!mounted || s == null || _isComplete(s)) return;
    if (s.lookup case final lookup?) {
      final found = await lookup();
      // Mientras tanto pudo cambiar de título, o cerrarse.
      if (!mounted || !identical(_shown, s)) return;
      if (found != null) {
        s = s.completedBy(found);
        setState(() => _shown = s);
        if (_isComplete(s)) return;
      }
    }
    final known = MovieDetail.known(s);
    if (known == null) {
      final asked = s;
      _panelTimer = Timer(MovieDetail.panelDelay, () => _askPanel(asked));
    }
    // TMDb manda; el panel solo rellena.
    _add(s, await MovieDetail.fromTmdb(s, Localizations.localeOf(context)));
    _add(s, known);
  }

  /// Al proveedor, lo mínimo: solo si TMDb no ha bastado y se sigue aquí.
  Future<void> _askPanel(HomeSpotlight s) async {
    bool wanted() =>
        mounted && _shown?.id == s.id && !_isComplete(_shown!);
    if (wanted()) _add(s, await MovieDetail.fromPanel(s, wanted));
  }

  static bool _isComplete(HomeSpotlight s) =>
      s.synopsis != null && s.backdrop != null;

  void _add(HomeSpotlight s, MovieDetail? d) {
    if (!mounted || d == null || _shown?.id != s.id) return;
    setState(() => _shown =
        _shown!.withDetail(
            synopsis: d.synopsis, backdrop: d.backdrop, meta: d.meta));
  }

  @override
  Widget build(BuildContext context) {
    final s = _shown, live = widget.spotlight.value;
    // La hora de fin, la del último vistazo al reloj.
    return widget.builder(
        context,
        s != null && live != null && live.id == s.id && live.ends != s.ends
            ? s.withEnds(live.ends)
            : s);
  }
}

// ---------------------------------------------------------------------------
// Tarjetas
// ---------------------------------------------------------------------------

class _PosterCard extends StatelessWidget {
  const _PosterCard({
    required this.node,
    required this.item,
    required this.onTap,
    required this.onMenu,
    this.badge,
  });

  final FocusNode node;
  final ContentItem item;
  final VoidCallback onTap;

  /// OK mantenido o MENU: «Más opciones».
  final void Function(BuildContext tile) onMenu;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final live = item.contentType == ContentType.liveStream;
    final rating = double.tryParse(
        item.vodStream?.rating ?? item.seriesStream?.rating ?? '');
    return RensiPosterCard(
      key: ValueKey('f:home:${item.contentType.name}:${item.id}'),
      focusNode: node,
      width: RensiMetrics.tv.posterWidth,
      reveal: const RensiReveal.none(),
      title: displayName(item),
      logo: live,
      imageUrl: item.imagePath.isEmpty ? null : item.imagePath,
      rating: rating == null || rating <= 0
          ? null
          : CatalogLabels(context, series: false).rating(rating),
      badge: badge ?? (live ? null : cardBadge(item.name)),
      onPressed: onTap,
      onLongPress: () => onMenu(context),
    );
  }
}

class _ContinueCard extends StatelessWidget {
  const _ContinueCard({
    required this.node,
    required this.entry,
    required this.episode,
    required this.onTap,
    required this.onMenu,
    this.ends,
  });

  final FocusNode node;
  final WatchHistory entry;
  final EpisodeLabel? episode;

  /// «Termina a las 23:47»: a la vista va en la franja del enfocado; aquí, en
  /// lo que lee el lector de pantalla.
  final String? ends;
  final VoidCallback onTap;

  /// OK mantenido o MENU.
  final void Function(BuildContext tile) onMenu;

  @override
  Widget build(BuildContext context) {
    const m = RensiMetrics.tv;
    final title = watchTitle(entry, episode);
    final caption = watchCaption(context, entry, episode);
    return RensiFocusable(
      key: ValueKey(
          'f:home:continue:${entry.seriesId ?? entry.streamId}'),
      focusNode: node,
      kind: RensiFocusKind.ring,
      reveal: const RensiReveal.none(),
      onPressed: onTap,
      onLongPress: () => onMenu(context),
      semanticLabel: [
        title,
        if (caption.isNotEmpty) caption,
        if (ends != null) ends!,
      ].join(', '),
      footer: ExcludeSemantics(
        child: WatchLabel(
            width: m.landscapeWidth, title: title, caption: caption),
      ),
      child: ExcludeSemantics(
        child: WatchThumbnail(
          entry: entry,
          wideArt: episode?.art,
          width: m.landscapeWidth,
          height: m.landscapeHeight,
        ),
      ),
    );
  }
}

/// Miniatura 16:9 de algo a medias, con su barra de progreso.
class WatchThumbnail extends StatelessWidget {
  const WatchThumbnail(
      {super.key,
      required this.entry,
      required this.width,
      required this.height,
      this.wideArt});

  final WatchHistory entry;

  /// Imagen apaisada, si hay una mejor que la del historial.
  final String? wideArt;
  final double width, height;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    return ClipRRect(
      borderRadius: RensiRadius.imageAll,
      child: SizedBox(
        width: width,
        height: height,
        child: Stack(fit: StackFit.expand, children: [
          RensiArtwork(
            url: wideArt ?? entry.imagePath,
            title: cleanProviderTitle(entry.title),
            framed: true,
            // El nombre ya va debajo.
            compactFallback: true,
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: LinearProgressIndicator(
              value: watchProgress(entry),
              minHeight: 3,
              backgroundColor: RensiColors.dark().scrim,
              valueColor: AlwaysStoppedAnimation(c.accent),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Título y «T1 E3 · Quedan 34 min» bajo la miniatura.
class WatchLabel extends StatelessWidget {
  const WatchLabel(
      {super.key,
      required this.width,
      required this.title,
      required this.caption});

  final double width;
  final String title, caption;

  @override
  Widget build(BuildContext context) {
    final t = RensiType.of(context);
    final tone = RensiTone.of(context);
    return SizedBox(
      width: width + 5,
      child: Padding(
        padding: EdgeInsetsDirectional.only(
            start: RensiFocusSpec.reserveOf(context), top: 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.bodyStrong.copyWith(color: tone.primary)),
            Text(caption,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.label.copyWith(color: tone.secondary)),
          ],
        ),
      ),
    );
  }
}

class _SeeAllCard extends StatelessWidget {
  const _SeeAllCard({
    required this.node,
    required this.width,
    required this.height,
    required this.onTap,
  });

  final FocusNode node;
  final double width, height;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    return RensiFocusable(
      key: const ValueKey('f:home:more'),
      focusNode: node,
      kind: RensiFocusKind.ring,
      reveal: const RensiReveal.none(),
      onPressed: onTap,
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: c.surface2,
          borderRadius: RensiRadius.imageAll,
        ),
        padding: const EdgeInsets.all(RensiSpace.s2),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(RensiIcons.chevronEnd, size: 28, color: c.text2),
            const SizedBox(height: RensiSpace.s2),
            Text(context.loc.see_all,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: t.bodyStrong.copyWith(color: c.text)),
          ],
        ),
      ),
    );
  }
}

class _WindowChip extends StatelessWidget {
  const _WindowChip({
    super.key,
    required this.node,
    required this.label,
    required this.active,
    required this.onTap,
    this.width = 124,
  });

  final FocusNode node;
  final String label;
  final double width;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsetsDirectional.only(
            start: RensiFocusSpec.ringReserve, top: 4),
        child: RensiFocusable(
          focusNode: node,
          reveal: const RensiReveal.none(),
          selected: active,
          fill: RensiColors.of(context).surface2,
          onPressed: onTap,
          child: SizedBox(
            width: width,
            height: 32,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: RensiType.of(context).label),
              ),
            ),
          ),
        ),
      );
}
