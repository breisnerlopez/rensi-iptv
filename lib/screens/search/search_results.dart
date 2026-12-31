import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/global_search_result.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/screens/search/search_cards.dart';
import 'package:rensi_iptv/screens/search/search_model.dart';

/// Lo que la pantalla hace con cada resultado.
abstract interface class SearchActions {
  void openLocal(LocalContentMatch match);
  void openResult(GlobalSearchResult result);
  void openDrill(SearchDrill drill, Key origin);
  void closeDrill();
  void toggleSaved(GlobalSearchResult result);
  void useRecent(String query);
  void clearQuery();
  void forgetAll();
  void openSettings();
  void showFilter(SearchFilter filter);

  /// «Ver todo» de una sección: ATRÁS vuelve a todas.
  void showAllOf(SearchFilter filter);

  /// El elemento enfocado, para la línea de datos. Null al salir.
  void focusItem(Object? item, bool focused);
}

/// El cuerpo de Buscar: carriles por tipo, rejilla de un solo tipo, sugerencias
/// o estado vacío. El mismo en TV, tableta y teléfono; cambian las medidas.
class SearchResultsView extends StatelessWidget {
  const SearchResultsView({
    super.key,
    required this.model,
    required this.actions,
    required this.focused,
    required this.focusedDuration,
    required this.width,
    this.scroll,
  });

  final SearchModel model;
  final SearchActions actions;

  /// Elemento enfocado y su duración, si se conoce.
  final ValueNotifier<Object?> focused;
  final ValueNotifier<Duration?> focusedDuration;

  /// Ancho del panel, margen final incluido.
  final double width;
  final ScrollController? scroll;

  /// Aire entre el borde del panel y la primera tarjeta. En TV deja sitio al
  /// anillo del foco.
  static const double _tvLeading = 8;

  @override
  Widget build(BuildContext context) {
    final m = RensiMetrics.of(context);
    final layout = _Layout(
      context,
      width: width,
      leading: m.isTv ? _tvLeading : m.marginH,
      trailing: m.marginH,
    );
    return CustomScrollView(
      controller: scroll,
      cacheExtent: 320,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        ..._slivers(context, layout),
        SliverToBoxAdapter(child: SizedBox(height: m.marginV)),
      ],
    );
  }

  List<Widget> _slivers(BuildContext context, _Layout layout) {
    final l = context.loc;
    if (model.drill != null) return _drill(context, layout, model.drill!);

    switch (model.filter) {
      case SearchFilter.genre:
        if (model.genres.isEmpty) {
          return [
            _message(context, layout, RensiIcons.letter, l.search_filter_genre,
                l.search_genre_hint),
          ];
        }
        return [
          _tiles(layout, [
            for (final g in model.genres)
              (
                ValueKey('genre:$g'),
                g,
                RensiIcons.filter,
                SearchDrill.genre(g),
              ),
          ]),
        ];
      case SearchFilter.wishlist:
        final listing = model.listing;
        if (listing == null) return [_skeleton(layout)];
        if (listing.isEmpty) {
          return [
            _message(context, layout, RensiIcons.myList,
                l.search_filter_wishlist, l.search_wishlist_empty,
                action: l.action_browse_catalogue,
                onAction: () => actions.showFilter(SearchFilter.all)),
          ];
        }
        return _listing(context, layout, listing,
            remoteTitle: l.search_filter_wishlist);
      case SearchFilter.people:
      case SearchFilter.studio:
        return _picker(context, layout);
      case SearchFilter.all:
      case SearchFilter.movies:
      case SearchFilter.tv:
      case SearchFilter.live:
        break;
    }

    if (model.query.trim().isEmpty) return _idle(context, layout);
    if (model.failed) {
      return [
        _message(context, layout, RensiIcons.error, l.dis_error_title,
            l.bus_error,
            action: l.dis_retry, onAction: model.retry),
      ];
    }
    // Aún no hay respuesta y tampoco nada anterior que dejar a la vista.
    if (model.answeredQuery.isEmpty && !model.localSettled) {
      return [_skeleton(layout)];
    }

    final only = model.onlyType;
    final slivers = <Widget>[
      if (model.preparing) _note(context, layout, l.bus_preparing),
    ];
    for (final type in SearchModel.types) {
      final section = model.section(type);
      if (section.items.isEmpty) continue;
      final title = _titleOf(context, type);
      final total = section.total ??
          (section.hasMore ? null : section.items.length);
      slivers.add(only == null && layout.isTv
          ? _ownedRail(layout, type, title, section, total)
          : _ownedGrid(context, layout, type, title, section, total,
              preview: only == null));
    }
    if (!model.hasLocal && model.localSettled) {
      slivers.add(_noResults(context, layout));
    }
    if (model.otherTitles.isNotEmpty) {
      slivers.add(_resultRow(
          context, layout, 'otros', l.bus_row_other, model.otherTitles));
    }
    if (model.people.isNotEmpty) {
      slivers.add(_peopleRail(context, layout, l.bus_row_people));
    }
    if (model.discover.isNotEmpty) {
      slivers.add(_resultRow(
          context, layout, 'fuera', l.bus_row_discover, model.discover));
    } else if (model.remotePending && only == null && model.hasLocal) {
      // La fila que falta reserva su sitio solo si ya hay algo encima; si no,
      // «Sin resultados» con un esqueleto debajo parecería una contradicción.
      slivers.add(_skeleton(layout));
    }
    final failure = model.remoteFailure;
    // Bajo una rejilla a medio cargar, el aviso sería lo siguiente que pisar.
    final loading = only != null && model.section(only).hasMore;
    if (failure != null && !loading) slivers.add(_failure(context, layout, failure));
    return slivers;
  }

  // --- Lo propio -------------------------------------------------------------

  String _titleOf(BuildContext context, ContentType type) => switch (type) {
        ContentType.vod => context.loc.bus_row_movies,
        ContentType.series => context.loc.bus_filter_series,
        ContentType.liveStream => context.loc.bus_row_channels,
      };

  SearchFilter _filterOf(ContentType type) => switch (type) {
        ContentType.vod => SearchFilter.movies,
        ContentType.series => SearchFilter.tv,
        ContentType.liveStream => SearchFilter.live,
      };

  Widget _owned(LocalContentMatch match, double width, {String? prefix}) =>
      SearchOwnedCard(
        match: match,
        width: width,
        prefix: prefix ?? 'own',
        onPressed: () => actions.openLocal(match),
        onFocused: (f) => actions.focusItem(match, f),
      );

  Widget _ownedRail(_Layout layout, ContentType type, String title,
      SearchSection section, int? total) {
    final id = 'buscar:${type.name}:${model.answeredQuery}';
    final items = section.items;
    final live = type == ContentType.liveStream;
    Widget item(BuildContext context, int i) {
      if (i >= items.length - 6) _soon(() => model.loadMore(type));
      return _owned(items[i], live ? layout.wideWidth : layout.posterWidth);
    }

    return _row(
      title: title,
      trailing: total == null ? null : '$total',
      layout: layout,
      contains: (o) => o is LocalContentMatch &&
          o.content.contentType == type &&
          items.contains(o),
      child: live
          ? RensiCarousel.landscape(
              key: ValueKey(id),
              id: id,
              reveal: const RensiReveal.none(),
              leading: layout.leading,
              itemWidth: layout.wideWidth,
              itemCount: items.length,
              itemId: (i) => items[i].dedupKey,
              itemBuilder: item,
            )
          : RensiCarousel.posters(
              key: ValueKey(id),
              id: id,
              reveal: const RensiReveal.none(),
              leading: layout.leading,
              itemWidth: layout.posterWidth,
              itemCount: items.length,
              itemId: (i) => items[i].dedupKey,
              itemBuilder: item,
            ),
    );
  }

  /// Rejilla de un tipo. Con [preview] (teléfono, filtro «Todo») enseña dos
  /// filas y «Ver todo»; sin él, todas y por páginas.
  Widget _ownedGrid(BuildContext context, _Layout layout, ContentType type,
      String title, SearchSection section, int? total,
      {required bool preview}) {
    final live = type == ContentType.liveStream;
    final columns = live ? layout.wideColumns : layout.columns;
    final items =
        preview ? section.items.take(columns * 2).toList() : section.items;
    final more = section.hasMore || items.length < section.items.length;
    return SliverMainAxisGroup(slivers: [
      SliverToBoxAdapter(
        child: RensiSectionTitle(
          title: title,
          trailing: total == null ? null : '$total',
          leading: layout.leading,
          onAction: preview && more
              ? () => actions.showAllOf(_filterOf(type))
              : null,
        ),
      ),
      layout.grid(
        count: items.length,
        wide: live,
        keyOf: (i) => ValueKey('grid:${items[i].dedupKey}'),
        builder: (context, i) {
          if (!preview && i >= items.length - columns * 4) {
            _soon(() => model.loadMore(type));
          }
          return _owned(items[i], live ? layout.wideWidth : layout.posterWidth);
        },
      ),
      SliverToBoxAdapter(child: SizedBox(height: layout.sectionGap)),
    ]);
  }

  /// Pedir más desde un `build` obliga a esperar al final del fotograma.
  void _soon(VoidCallback action) =>
      WidgetsBinding.instance.addPostFrameCallback((_) => action());

  // --- Filas -----------------------------------------------------------------

  /// Cabecera + carril + línea de datos, que entran en pantalla como una unidad.
  Widget _row({
    required String title,
    required _Layout layout,
    required Widget child,
    String? trailing,
    bool Function(Object item)? contains,
  }) =>
      SliverToBoxAdapter(
        child: RensiFocusSection(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              RensiSectionTitle(
                  title: title, trailing: trailing, leading: layout.leading),
              const SizedBox(height: RensiSpace.s1),
              child,
              if (contains != null && layout.isTv)
                Padding(
                  padding: EdgeInsetsDirectional.only(
                      start: layout.leading, end: layout.trailing),
                  child: ListenableBuilder(
                    listenable: Listenable.merge([focused, focusedDuration]),
                    builder: (context, _) {
                      final item = focused.value;
                      final mine = item != null && contains(item);
                      return SearchDataLine(
                        focused: mine ? item : null,
                        duration: mine ? focusedDuration.value : null,
                      );
                    },
                  ),
                ),
              SizedBox(height: layout.sectionGap - RensiSpace.s2),
            ],
          ),
        ),
      );

  Widget _result(GlobalSearchResult r, double width) => r.localMatches.isEmpty
      ? SearchTmdbCard(
          result: r,
          width: width,
          onPressed: () => actions.openResult(r),
          onToggleSaved: () => actions.toggleSaved(r),
          onFocused: (f) => actions.focusItem(r, f),
        )
      : SearchOwnedCard(
          prefix: 'wl:${r.tmdb.id}|${r.tmdb.mediaType.name}',
          match: r.localMatches.first,
          width: width,
          saved: r.isWishlisted,
          onPressed: () => actions.openResult(r),
          onFocused: (f) => actions.focusItem(r, f),
        );

  Widget _resultRow(BuildContext context, _Layout layout, String name,
      String title, List<GlobalSearchResult> items) {
    final id = 'buscar:$name:${model.answeredQuery}';
    return _row(
      title: title,
      layout: layout,
      contains: (o) => o is GlobalSearchResult && items.contains(o),
      child: RensiCarousel.posters(
        key: ValueKey(id),
        id: id,
        reveal: const RensiReveal.none(),
        leading: layout.leading,
        itemWidth: layout.posterWidth,
        itemCount: items.length,
        itemId: (i) => items[i].tmdb.id,
        itemBuilder: (_, i) => _result(items[i], layout.posterWidth),
      ),
    );
  }

  Widget _peopleRail(BuildContext context, _Layout layout, String title) {
    const diameter = 84.0;
    final people = model.people;
    return _row(
      title: title,
      layout: layout,
      child: RensiCarousel(
        id: 'buscar:personas:${model.answeredQuery}',
        itemSize: SearchPersonCard.sizeOf(context, diameter),
        reveal: const RensiReveal.none(),
        leading: layout.leading,
        itemCount: people.length,
        itemId: (i) => people[i].id,
        itemBuilder: (_, i) => SearchPersonCard(
          person: people[i],
          diameter: diameter,
          onPressed: () => actions.openDrill(
              SearchDrill.person(people[i]), ValueKey('person:${people[i].id}')),
        ),
      ),
    );
  }

  // --- Personas, estudios y géneros -------------------------------------------

  List<Widget> _picker(BuildContext context, _Layout layout) {
    final l = context.loc;
    final studios = model.filter == SearchFilter.studio;
    final empty = studios ? model.companies.isEmpty : model.people.isEmpty;
    final icon = studios ? RensiIcons.movies : RensiIcons.person;
    if (empty) {
      if (model.remotePending) return [_skeleton(layout)];
      final failure = model.remoteFailure;
      if (failure != null) return [_failure(context, layout, failure)];
      final q = model.query.trim();
      return [
        _message(
          context,
          layout,
          icon,
          q.length < 3
              ? (studios ? l.search_filter_studios : l.bus_row_people)
              : l.no_results_for(q),
          studios ? l.search_studio_hint : l.search_person_hint,
        ),
      ];
    }
    if (studios) {
      return [
        _tiles(layout, [
          for (final c in model.companies)
            (
              ValueKey('company:${c.isNetwork ? 'n' : 'c'}:${c.id}'),
              c.name,
              icon,
              SearchDrill.company(c),
            ),
        ]),
      ];
    }
    final diameter = layout.posterWidth - RensiSpace.s4;
    return [
      SliverPadding(
        padding: layout.gridPadding,
        sliver: SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: layout.columns,
            mainAxisExtent: SearchPersonCard.sizeOf(context, diameter).height,
            mainAxisSpacing: layout.gap,
          ),
          itemCount: model.people.length,
          itemBuilder: (_, i) {
            final p = model.people[i];
            return Align(
              alignment: AlignmentDirectional.topStart,
              child: SearchPersonCard(
                person: p,
                diameter: diameter,
                onPressed: () => actions.openDrill(
                    SearchDrill.person(p), ValueKey('person:${p.id}')),
              ),
            );
          },
        ),
      ),
    ];
  }

  Widget _tiles(
    _Layout layout,
    List<(ValueKey<String>, String, IconData, SearchDrill)> items,
  ) =>
      SliverPadding(
        padding: layout.plainPadding,
        sliver: SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: layout.wideColumns,
            mainAxisExtent: SearchNameTile.height,
            mainAxisSpacing: RensiSpace.s2,
            crossAxisSpacing: RensiSpace.s2,
          ),
          itemCount: items.length,
          itemBuilder: (_, i) {
            final (key, label, icon, drill) = items[i];
            return SearchNameTile(
              key: key,
              label: label,
              icon: icon,
              onPressed: () => actions.openDrill(drill, key),
            );
          },
        ),
      );

  List<Widget> _drill(BuildContext context, _Layout layout, SearchDrill drill) {
    final l = context.loc;
    final (back, icon, empty) = drill.person != null
        ? (l.search_back_to_actors, RensiIcons.person, l.search_person_no_results)
        : drill.company != null
            ? (
                l.search_back_to_studios,
                RensiIcons.movies,
                l.search_studio_no_results
              )
            : (
                l.search_back_to_genres,
                RensiIcons.filter,
                l.search_genre_no_results
              );
    final listing = model.listing;
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsetsDirectional.only(
              start: layout.leading, end: layout.trailing, bottom: RensiSpace.s2),
          child: Row(
            children: [
              // En el teléfono ya está la flecha de la cabecera.
              if (layout.isTv) ...[
                RensiIconButton(
                  key: const ValueKey('f:buscar:volver'),
                  icon: RensiIcons.back,
                  label: back,
                  size: 40,
                  onPressed: actions.closeDrill,
                ),
                const SizedBox(width: RensiSpace.s3),
              ],
              Expanded(
                child: Text(
                  drill.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: RensiType.of(context)
                      .title
                      .copyWith(color: RensiColors.of(context).text),
                ),
              ),
            ],
          ),
        ),
      ),
      if (listing == null)
        _skeleton(layout)
      else if (listing.isEmpty && listing.tmdbFailure != null)
        _failure(context, layout, listing.tmdbFailure!,
            retry: () => model.openDrill(drill))
      else if (listing.isEmpty)
        _message(context, layout, icon, drill.title, empty,
            action: back, onAction: actions.closeDrill)
      else
        ..._listing(context, layout, listing, remoteTitle: l.bus_row_discover),
    ];
  }

  /// Un conjunto cerrado de resultados: lo que se tiene y lo que no.
  List<Widget> _listing(
      BuildContext context, _Layout layout, UnifiedSearchResults r,
      {required String remoteTitle}) {
    Widget grid(String? title, int count, IndexedWidgetBuilder builder) =>
        SliverMainAxisGroup(slivers: [
          if (title != null)
            SliverToBoxAdapter(
              child: RensiSectionTitle(title: title, leading: layout.leading),
            ),
          layout.grid(count: count, builder: builder),
          SliverToBoxAdapter(child: SizedBox(height: layout.sectionGap)),
        ]);
    final genre = model.drill?.genre != null;
    return [
      if (r.withLocal.isNotEmpty)
        grid(context.loc.search_in_your_library, r.withLocal.length,
            (_, i) => _result(r.withLocal[i], layout.posterWidth)),
      if (r.localOnly.isNotEmpty)
        grid(genre ? null : context.loc.search_from_your_iptv,
            r.localOnly.length, (_, i) {
          if (genre && i >= r.localOnly.length - layout.columns * 2) {
            _soon(model.loadMoreListing);
          }
          return _owned(r.localOnly[i], layout.posterWidth);
        }),
      if (r.tmdbOnly.isNotEmpty)
        grid(remoteTitle, r.tmdbOnly.length,
            (_, i) => _result(r.tmdbOnly[i], layout.posterWidth)),
    ];
  }

  // --- Sin escribir ----------------------------------------------------------

  List<Widget> _idle(BuildContext context, _Layout layout) {
    final l = context.loc;
    final recent = model.recent.take(layout.isTv ? 6 : 10).toList();
    return [
      if (model.preparing) _note(context, layout, l.bus_preparing),
      if (recent.isEmpty && model.trending.isEmpty)
        _message(context, layout, RensiIcons.search, l.search_catalog_hint,
            l.bus_idle_body),
      if (recent.isNotEmpty) ...[
        SliverToBoxAdapter(
          child: RensiSectionTitle(
            title: l.search_recent,
            leading: layout.leading,
            actionLabel: l.bus_recent_clear,
            onAction: actions.forgetAll,
          ),
        ),
        SliverPadding(
          padding: layout.plainPadding,
          sliver: SliverList.builder(
            itemCount: recent.length,
            itemBuilder: (_, i) => _RecentRow(
              key: ValueKey('recent:${recent[i]}'),
              query: recent[i],
              onPressed: () => actions.useRecent(recent[i]),
              onRemove: () => model.forget(recent[i]),
            ),
          ),
        ),
        SliverToBoxAdapter(child: SizedBox(height: layout.sectionGap)),
      ],
      if (model.trending.isNotEmpty)
        _resultRow(
            context, layout, 'tendencias', l.search_trending, model.trending),
    ];
  }

  // --- Estados ---------------------------------------------------------------

  Widget _noResults(BuildContext context, _Layout layout) {
    final l = context.loc;
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final similar = model.similar;
    return SliverMainAxisGroup(slivers: [
      SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsetsDirectional.only(
              start: layout.leading,
              end: layout.trailing,
              top: RensiSpace.s2,
              bottom: RensiSpace.s5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l.no_results_for(model.answeredQuery),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: t.title.copyWith(color: c.text)),
              const SizedBox(height: RensiSpace.s1),
              Text(l.bus_no_results_body,
                  style: t.body.copyWith(color: c.text2)),
              const SizedBox(height: RensiSpace.s4),
              RensiButton(
                key: const ValueKey('f:buscar:borrar'),
                label: l.bus_clear_query,
                icon: RensiIcons.close,
                onPressed: actions.clearQuery,
              ),
            ],
          ),
        ),
      ),
      if (similar.isNotEmpty)
        _row(
          title: l.bus_row_similar,
          layout: layout,
          contains: (o) => o is LocalContentMatch && similar.contains(o),
          child: RensiCarousel.posters(
            id: 'buscar:parecidos:${model.answeredQuery}',
            reveal: const RensiReveal.none(),
            leading: layout.leading,
            itemWidth: layout.posterWidth,
            itemCount: similar.length,
            itemId: (i) => similar[i].dedupKey,
            itemBuilder: (_, i) => _owned(similar[i], layout.posterWidth),
          ),
        ),
    ]);
  }

  Widget _message(BuildContext context, _Layout layout, IconData icon,
      String title, String body,
      {String? action, VoidCallback? onAction}) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    return SliverFillRemaining(
      hasScrollBody: false,
      child: Center(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: layout.trailing),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 48, color: c.text3),
                const SizedBox(height: RensiSpace.s4),
                Text(title,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: t.title.copyWith(color: c.text)),
                const SizedBox(height: RensiSpace.s2),
                Text(body,
                    textAlign: TextAlign.center,
                    style: t.body.copyWith(color: c.text2)),
                if (action != null) ...[
                  const SizedBox(height: RensiSpace.s5),
                  RensiButton.primary(label: action, onPressed: onAction),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _note(BuildContext context, _Layout layout, String text) =>
      SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsetsDirectional.only(
              start: layout.leading,
              end: layout.trailing,
              bottom: RensiSpace.s3),
          child: Text(text,
              style: RensiType.of(context)
                  .label
                  .copyWith(color: RensiColors.of(context).text2)),
        ),
      );

  /// Por qué falta la parte de TMDb. Va al final: lo propio ya está arriba.
  Widget _failure(BuildContext context, _Layout layout, TmdbFailure failure,
      {VoidCallback? retry}) {
    final l = context.loc;
    final (text, action, onAction) = switch (failure) {
      TmdbFailure.noKey => (
          l.search_global_disabled,
          l.search_enable_global,
          actions.openSettings
        ),
      TmdbFailure.rejected => (
          l.search_key_rejected,
          l.nav_settings,
          actions.openSettings
        ),
      TmdbFailure.rateLimited => (
          l.search_tmdb_rate_limited,
          l.dis_retry,
          retry ?? model.retry
        ),
      TmdbFailure.httpError || TmdbFailure.network => (
          l.search_tmdb_error,
          l.dis_retry,
          retry ?? model.retry
        ),
    };
    final c = RensiColors.of(context);
    return SliverToBoxAdapter(
      child: Padding(
        padding: EdgeInsetsDirectional.only(
            start: layout.leading, end: layout.trailing, top: RensiSpace.s1),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(text,
                style: RensiType.of(context).body.copyWith(color: c.text2)),
            const SizedBox(height: RensiSpace.s2),
            RensiButton(
              key: const ValueKey('f:buscar:tmdb'),
              label: action,
              compact: true,
              onPressed: onAction,
            ),
          ],
        ),
      ),
    );
  }

  Widget _skeleton(_Layout layout) => SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.only(top: RensiSpace.s6),
          child: RensiSkeletonRail(leading: layout.leading),
        ),
      );
}

/// Medidas del panel de resultados, resueltas una vez por `build`.
class _Layout {
  factory _Layout(
    BuildContext context, {
    required double width,
    required double leading,
    required double trailing,
  }) {
    final m = RensiMetrics.of(context);
    final inner = width - leading - trailing;
    int fit(double target, int min) {
      final n = ((inner + m.cardGap) / (target + m.cardGap)).floor();
      return n < min ? min : n;
    }

    double cell(int n) => (inner - m.cardGap * (n - 1)) / n;
    final columns = m.isTv ? 5 : fit(m.posterWidth, 3);
    final wide = m.isTv ? 3 : fit(m.landscapeWidth - 60, 2);
    final posterWidth = cell(columns).floorToDouble();
    final wideWidth = cell(wide).floorToDouble();
    return _Layout._(
      isTv: m.isTv,
      leading: leading,
      trailing: trailing,
      gap: m.cardGap,
      sectionGap: m.sectionGap,
      reserve: RensiFocusSpec.reserveOf(context),
      columns: columns,
      wideColumns: wide,
      posterWidth: posterWidth,
      wideWidth: wideWidth,
      posterHeight: RensiPosterCard.sizeOf(context, width: posterWidth).height,
      wideHeight: RensiLandscapeCard.sizeOf(context, width: wideWidth).height,
    );
  }

  const _Layout._({
    required this.isTv,
    required this.leading,
    required this.trailing,
    required this.gap,
    required this.sectionGap,
    required this.reserve,
    required this.columns,
    required this.wideColumns,
    required this.posterWidth,
    required this.wideWidth,
    required this.posterHeight,
    required this.wideHeight,
  });

  final bool isTv;
  final double leading, trailing, gap, sectionGap, reserve;
  final int columns, wideColumns;
  final double posterWidth, wideWidth, posterHeight, wideHeight;

  /// Las tarjetas traen su propia reserva de anillo: se descuenta del margen.
  EdgeInsetsDirectional get gridPadding => EdgeInsetsDirectional.only(
      start: leading - reserve, end: trailing - reserve);

  EdgeInsetsDirectional get plainPadding =>
      EdgeInsetsDirectional.only(start: leading, end: trailing);

  Widget grid({
    required int count,
    required IndexedWidgetBuilder builder,
    bool wide = false,
    ValueKey<String> Function(int index)? keyOf,
  }) =>
      SliverPadding(
        padding: gridPadding,
        sliver: SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: wide ? wideColumns : columns,
            mainAxisExtent: wide ? wideHeight : posterHeight,
            mainAxisSpacing: gap,
          ),
          itemCount: count,
          // Si la lista cambia debajo, cada tarjeta sigue siendo la misma y no
          // pierde el foco por haberse movido de sitio.
          findChildIndexCallback: keyOf == null
              ? null
              : (key) {
                  for (var i = 0; i < count; i++) {
                    if (keyOf(i) == key) return i;
                  }
                  return null;
                },
          itemBuilder: (context, i) => Align(
            key: keyOf?.call(i),
            alignment: AlignmentDirectional.topStart,
            child: builder(context, i),
          ),
        ),
      );
}

class _RecentRow extends StatelessWidget {
  const _RecentRow({
    super.key,
    required this.query,
    required this.onPressed,
    required this.onRemove,
  });

  final String query;
  final VoidCallback onPressed, onRemove;

  @override
  Widget build(BuildContext context) {
    final m = RensiMetrics.of(context);
    return Row(
      children: [
        Expanded(
          child: SearchResultMark(
            child: RensiListRow(
              icon: RensiIcons.history,
              title: query,
              onPressed: onPressed,
            ),
          ),
        ),
        const SizedBox(width: RensiSpace.s1),
        RensiIconButton(
          icon: RensiIcons.close,
          label: context.loc.bus_recent_remove(query),
          size: m.minTarget,
          iconSize: 18,
          filled: false,
          onPressed: onRemove,
        ),
      ],
    );
  }
}
