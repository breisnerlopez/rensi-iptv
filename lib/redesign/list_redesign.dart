import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/navigation/home/home_rows.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/global_search_result.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/navigation/focus_grid.dart';
import 'package:rensi_iptv/navigation/my_list.dart';
import 'package:rensi_iptv/navigation/reorder_list.dart';
import 'package:rensi_iptv/navigation/title_menu.dart';
import 'package:rensi_iptv/redesign/rensi_widgets.dart' show RensiEmptyState;
import 'package:rensi_iptv/redesign/search_detail_sheet.dart';
import 'package:rensi_iptv/repositories/favorites_repository.dart';
import 'package:rensi_iptv/screens/downloads_screen.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/global_search_service.dart';
import 'package:rensi_iptv/services/tmdb_wishlist_service.dart';
import 'package:rensi_iptv/services/trakt/trakt_service.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/playlist_states.dart';

/// «Mi lista»: los favoritos de TODAS las listas y los títulos de TMDb
/// guardados, en una rejilla que se filtra y se ordena.
class ListRedesign extends StatefulWidget {
  const ListRedesign({super.key, required this.onOpen, this.onBrowse});

  /// Abre la tarjeta. Termina al cerrar lo que abrió: un favorito de otra lista
  /// cambia de credenciales mientras tanto (ver [MyList.open]).
  final Future<void> Function(ContentItem) onOpen;

  /// Adónde lleva el botón de la lista vacía.
  final VoidCallback? onBrowse;

  @override
  State<ListRedesign> createState() => _ListRedesignState();
}

class _ListRedesignState extends State<ListRedesign> {
  final _service = GlobalSearchService();
  final _trakt = TraktService.instance;
  late Future<MyListData> _future = MyList.load();
  late final List<StreamSubscription<dynamic>> _subs;

  /// El usuario ya ha pulsado algo aquí: el foco es suyo.
  bool _touched = false;
  bool _hasFocus = false;

  bool _onKey(KeyEvent event) {
    if (event is KeyDownEvent && _hasFocus) _touched = true;
    return false;
  }

  /// Lo que se enseña; null = todo.
  ContentType? _filter;

  /// Los chips de filtro. Siempre están: en el puesto queda el foco cuando
  /// «Vaciar esta lista» desaparece con lo que ha vaciado.
  final Map<ContentType?, FocusNode> _filterNodes = {
    for (final type in [null, ...ContentType.values])
      type: FocusNode(debugLabel: 'mi lista:${type?.name}'),
  };

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
    // La sección sigue montada al cambiar a otra: se rehace cuando cambia algo.
    _subs = [
      for (final e in const ['favorites_changed', 'tmdb_wishlist_changed'])
        EventBus().on<dynamic>(e).listen((_) => _reload()),
    ];
  }

  @override
  void dispose() {
    for (final n in _filterNodes.values) {
      n.dispose();
    }
    HardwareKeyboard.instance.removeHandler(_onKey);
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _future = MyList.load();
    });
  }

  Future<void> _reorder(List<MyListCard> cards) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => ReorderPage(
          title: context.loc.reorder,
          list: (context, padding) => ReorderList<MyListCard>(
            padding: padding,
            items: cards,
            idOf: (c) => c.key,
            titleOf: (_, c) => c.content.name,
            subtitleOf: (c) => c.fromActivePlaylist ? null : c.origin.name,
            onChanged: _saveOrder,
          ),
        ),
      ),
    );
    EventBus().emit('favorites_changed', null);
  }

  Future<void> _saveOrder(List<MyListCard> cards) =>
      FavoritesRepository().setSortOrders({
        for (final (i, c) in cards.indexed)
          for (final id in c.favIds) id: i,
      });

  Future<void> _moveFirst(List<MyListCard> cards, MyListCard card) async {
    await _saveOrder([
      card,
      for (final c in cards)
        if (c.key != card.key) c,
    ]);
    EventBus().emit('favorites_changed', null);
  }

  /// Lo que el filtro deja a la vista.
  (List<MyListCard>, List<TmdbSearchResult>) _visible(MyListData data) {
    final type = _filter;
    return (
      [
        for (final f in data.favorites)
          if (type == null || f.content.contentType == type) f,
      ],
      [
        for (final w in data.wishlist)
          if (type == null || MyList.typeOf(w) == type) w,
      ],
    );
  }

  /// Vacía lo que se está viendo, y solo eso.
  Future<void> _clear(MyListData data) async {
    final loc = context.loc;
    final (mine, wishes) = _visible(data);
    final ok = await showRensiDialog<bool>(
      context,
      title: loc.nav_list_clear,
      message: loc.nav_list_clear_confirm(mine.length + wishes.length),
      actions: [
        RensiDialogAction(label: loc.cancel, value: false, autofocus: true),
        RensiDialogAction(
          label: loc.remove,
          value: true,
          style: RensiButtonStyle.destructive,
        ),
      ],
    );
    if (ok != true || !mounted) return;
    _filterNodes[_filter]!.requestFocus();
    try {
      await FavoritesRepository().removeFavorites([
        for (final f in mine) ...f.favIds,
      ]);
      for (final w in wishes) {
        await TmdbWishlistService.remove(w);
      }
    } catch (_) {
      if (mounted) {
        RensiToast.show(context, loc.cat_toast_failed, isError: true);
      }
    }
  }

  void _openTmdb(TmdbSearchResult t) => SearchDetailSheet.show(
    context,
    result: GlobalSearchResult(
      tmdb: t,
      localMatches: const [],
      isWishlisted: true,
    ),
    service: _service,
    onPlayLocal: (m) {
      _service.openLocalMatch(m);
      widget.onOpen(m.content);
    },
    onToggleWishlist: () => TmdbWishlistService.toggle(t),
  );

  @override
  Widget build(BuildContext context) => RensiScreen(
    child: Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (f) => _hasFocus = f,
      child: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          // Encender o apagar Trakt y cada sincronización cambian las marcas.
          listenable: _trakt,
          builder: (context, _) => FutureBuilder<MyListData>(
            future: _future,
            builder: (context, snap) {
              final data = snap.data ?? const MyListData([], []);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _header(context, data),
                  _chips(context, data),
                  Expanded(
                    // Al releer, la rejilla se queda: cambiarla por un círculo
                    // perdía el foco.
                    child: !snap.hasData && !snap.hasError
                        ? const Center(child: CircularProgressIndicator())
                        : snap.hasError
                        // Un fallo no es una lista vacía.
                        ? PlaylistErrorState(
                            error: snap.error.toString(),
                            onRetry: _reload,
                          )
                        : data.isEmpty
                        ? _empty(context)
                        : _grid(context, data),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    ),
  );

  /// Dentro del armazón, a la izquierda ya está el raíl y basta con 16.
  static double _start(BuildContext context) =>
      ResponsiveHelper.useNavigationRail(context)
      ? 16
      : RensiMetrics.of(context).marginH;

  Widget _header(BuildContext context, MyListData data) {
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final m = RensiMetrics.of(context);
    return Padding(
      padding: EdgeInsetsDirectional.only(
        start: _start(context),
        end: m.marginH,
        top: m.isTv ? m.marginV : 10,
        bottom: 4,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    context.loc.nav_my_list,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.title.copyWith(color: c.text),
                  ),
                ),
                Text(
                  context.loc.nav_saved_titles(
                    _visible(data).$1.length + _visible(data).$2.length,
                  ),
                  style: t.label.copyWith(color: c.text2),
                ),
                if (_traktNote(context) case final note?)
                  Text(
                    note,
                    key: const ValueKey('mi_lista:trakt'),
                    style: t.label.copyWith(color: c.text2),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String? _traktNote(BuildContext context) => switch (_trakt.listMode) {
    TraktListMode.none => null,
    TraktListMode.receive => context.loc.trk_list_receive,
    TraktListMode.both => context.loc.trk_list_both,
  };

  /// La marca de una tarjeta: de qué lista es, si no es de la activa, y si está
  /// en la lista de seguimiento de Trakt.
  String? _badge(
    BuildContext context,
    MyListCard? own,
    TmdbSearchResult? wish,
  ) {
    final onTrakt = _trakt.onTraktList(
      own?.wishKey ??
          (wish == null ? null : '${wish.id}|${wish.mediaType.name}'),
    );
    if (own == null) return onTrakt ? 'Trakt' : context.loc.search_saved;
    final parts = [
      if (!own.fromActivePlaylist) own.origin.name,
      if (onTrakt) 'Trakt',
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  Widget _chips(BuildContext context, MyListData data) {
    final loc = context.loc;
    Widget filter(String id, String label, ContentType? type) => _chip(
      context,
      id,
      label,
      () => setState(() => _filter = type),
      selected: _filter == type,
      focusNode: _filterNodes[type],
    );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsetsDirectional.only(
        start: _start(context),
        end: RensiMetrics.of(context).marginH,
        top: 6,
        bottom: 6,
      ),
      child: Row(
        children: [
          filter('all', loc.nav_list_all, null),
          filter('movies', loc.nav_movies, ContentType.vod),
          filter('series', loc.nav_series, ContentType.series),
          filter('channels', loc.nav_list_channels, ContentType.liveStream),
          // Con los demás y no arriba: era lo primero que recibía el foco.
          if (data.favorites.length > 1)
            _chip(
              context,
              'reorder',
              loc.reorder,
              () => _reorder(data.favorites),
              icon: RensiIcons.sort,
            ),
          _chip(
            context,
            'downloads',
            downloadsEntryTitle(context),
            () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const DownloadsScreen()),
            ),
            icon: RensiIcons.download,
          ),
          if (_visible(data) case (final mine, final wishes)
              when mine.isNotEmpty || wishes.isNotEmpty)
            _chip(
              context,
              'clear',
              loc.nav_list_clear,
              () => unawaited(_clear(data)),
              icon: RensiIcons.delete,
            ),
        ],
      ),
    );
  }

  Widget _chip(
    BuildContext context,
    String id,
    String label,
    VoidCallback onTap, {
    IconData? icon,
    bool selected = false,
    FocusNode? focusNode,
  }) {
    final m = RensiMetrics.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: RensiSpace.s2),
      child: RensiFocusable(
        key: ValueKey('f:list:chip:$id'),
        focusNode: focusNode,
        selected: selected,
        fill: RensiColors.of(context).surface2,
        onPressed: onTap,
        child: Container(
          constraints: BoxConstraints(minHeight: m.isTv ? m.chipHeight : 44),
          padding: const EdgeInsets.symmetric(horizontal: RensiSpace.s4),
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 18),
                const SizedBox(width: RensiSpace.s2),
              ],
              Text(label, style: RensiType.of(context).label),
            ],
          ),
        ),
      ),
    );
  }

  Widget _grid(BuildContext context, MyListData data) {
    final (mine, wishes) = _visible(data);
    final m = RensiMetrics.of(context);
    if (mine.isEmpty && wishes.isEmpty) {
      return Center(
        child: Text(
          context.loc.nav_list_none,
          style: RensiType.of(
            context,
          ).bodyLarge.copyWith(color: RensiColors.of(context).text2),
        ),
      );
    }
    final ring = RensiFocusSpec.reserveOf(context);
    final start = _start(context) - ring, end = m.marginH - ring;
    return LayoutBuilder(
      builder: (context, box) {
        // Entre dos imágenes: el hueco del diseño, que ya incluye los anillos.
        final gap = m.cardGap - 2 * ring;
        final width = box.maxWidth - start - end;
        final cell = m.posterWidth + 2 * ring + gap;
        final columns = ((width + gap) / cell).floor().clamp(2, 12);
        final poster = width / columns - gap - 2 * ring;
        return FocusGrid(
          padding: EdgeInsetsDirectional.only(
            start: start,
            end: end,
            top: 6,
            bottom: m.marginV,
          ).resolve(Directionality.of(context)),
          columns: columns,
          claimsFocus: () => !_touched,
          rowExtent: RensiPosterCard.sizeOf(context, width: poster).height + 8,
          keys: [
            for (final f in mine) 'fav:${f.key}',
            for (final w in wishes) 'wish:${w.mediaType.name}:${w.id}',
          ],
          itemBuilder: (context, i, node) {
            final own = i < mine.length ? mine[i] : null;
            final wish = own == null ? wishes[i - mine.length] : null;
            final image = own?.content.imagePath ?? wish!.posterUrl;
            return Align(
              alignment: AlignmentDirectional.topStart,
              child: RensiPosterCard(
                key: ValueKey('f:list:${own?.key ?? 'tmdb:${wish!.id}'}'),
                focusNode: node,
                width: poster,
                title: own == null ? wish!.title : displayName(own.content),
                logo: own?.content.contentType == ContentType.liveStream,
                imageUrl: image.isEmpty ? null : image,
                badge: _badge(context, own, wish),
                onPressed: () => own == null
                    ? _openTmdb(wish!)
                    : unawaited(MyList.open(own, widget.onOpen)),
                onLongPress: () => unawaited(
                  own == null
                      ? TitleMenu.showWish(node.context ?? context, wish!)
                      : TitleMenu.show(
                          node.context ?? context,
                          own.content,
                          origin: own.origin,
                          favoriteIds: own.favIds,
                          onMoveFirst: i == 0
                              ? null
                              : () => _moveFirst(data.favorites, own),
                        ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _empty(BuildContext context) => RensiEmptyState(
    icon: RensiIcons.myList,
    title: context.loc.empty_list_title,
    body: context.loc.empty_list_body,
    actionLabel: context.loc.action_browse_catalogue,
    onAction: widget.onBrowse ?? () {},
  );
}
