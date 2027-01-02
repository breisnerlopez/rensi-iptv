import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/widgets/groups/group_shelf.dart';
import 'package:rensi_iptv/design/design.dart' as ds show RensiColors;
import 'package:rensi_iptv/design/design.dart' hide RensiColors;
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/category_view_model.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/navigation/home/home_layout.dart';
import 'package:rensi_iptv/navigation/home/home_rows.dart';
import 'package:rensi_iptv/navigation/home/home_shelves.dart';
import 'package:rensi_iptv/navigation/home/home_tv.dart';
import 'package:rensi_iptv/navigation/home/popular_controller.dart';
import 'package:rensi_iptv/navigation/my_list.dart';
import 'package:rensi_iptv/navigation/title_menu.dart';
import 'package:rensi_iptv/redesign/home_redesign.dart';
import 'package:rensi_iptv/redesign/rensi_widgets.dart';
import 'package:rensi_iptv/services/discovery/discovery_service.dart';
import 'package:rensi_iptv/services/tmdb_service.dart';
import 'package:rensi_iptv/widgets/discovery/discovery_rails.dart';
import 'package:rensi_iptv/widgets/save_to_list_button.dart';

/// Inicio al tacto (teléfono y tableta): un destacado contenido, «Seguir
/// viendo» entero en la primera pantalla y los carriles.
class HomeTouch extends StatelessWidget {
  const HomeTouch({
    super.key,
    this.notices = const SizedBox.shrink(),
    required this.continueWatching,
    required this.episodes,
    required this.categories,
    required this.popular,
    required this.shelves,
    this.group,
    this.onOpenGroupList,
    required this.discovery,
    this.layout = const HomeLayout(),
    this.hello,
    required this.onCustomize,
    required this.onOpenMine,
    required this.onResume,
    required this.onMenu,
    required this.onOpen,
    required this.onPlay,
    this.onSearch,
    this.onSeeAll,
    this.onSeeAllContinue,
  });

  /// Avisos de la app, antes que nada. Vacío no ocupa sitio.
  final Widget notices;
  final List<WatchHistory> continueWatching;
  final Map<String, EpisodeLabel> episodes;
  final List<CategoryViewModel> categories;
  final PopularController popular;
  final HomeShelves shelves;

  /// «De tu grupo». Null o sin grupo: la fila no existe.
  final GroupShelf? group;
  final VoidCallback? onOpenGroupList;
  final DiscoveryService discovery;
  final HomeLayout layout;

  /// De quién puede hablar el saludo del destacado ([homeHello]). Solo lo
  /// escucha el destacado.
  final HomeHelloNotifier? hello;
  final VoidCallback onCustomize;
  final void Function(MyListCard) onOpenMine;
  final void Function(WatchHistory) onResume;

  /// «Más opciones» de «Seguir viendo».
  final void Function(BuildContext tile, WatchHistory) onMenu;
  final void Function(ContentItem) onOpen, onPlay;
  final VoidCallback? onSearch;
  final void Function(CategoryViewModel)? onSeeAll;
  final VoidCallback? onSeeAllContinue;

  /// Hasta cinco títulos recientes con carátula, para el destacado.
  List<ContentItem> get _featured {
    final out = <ContentItem>[];
    final seen = <String>{};
    for (final c in categories) {
      for (final it in c.contentItems) {
        if (it.imagePath.isEmpty) continue;
        if (!seen.add('${it.contentType.name}:${it.id}')) continue;
        out.add(it);
        if (out.length == 5) return out;
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final m = RensiMetrics.of(context);
    final loc = context.loc;
    final featured = _featured;
    final cats = HomeCategoryRows.of(categories, layout,
        movies: shelves.movies, series: shelves.series);
    final rows = <(String, Widget Function(BuildContext))>[
      ('notices', (_) => notices),
      if (continueWatching.isNotEmpty || featured.isNotEmpty)
        (
          'hero',
          (_) => _Hero(
                resume: continueWatching.firstOrNull,
                episode: episodes[continueWatching.firstOrNull?.streamId],
                hello: hello,
                items: featured,
                onResume: onResume,
                onOpen: onOpen,
                onPlay: onPlay,
              ),
        ),
      for (final block in layout.visible)
        ...switch (block) {
          HomeBlock.continueWatching => [
              if (continueWatching.isNotEmpty)
                (
                  'continue',
                  (_) => _section(
                        context,
                        title: loc.continue_watching,
                        onSeeAll: onSeeAllContinue,
                        child: _continueRail(m),
                      ),
                ),
            ],
          HomeBlock.fromPhone => const [], // solo la TV recibe
          HomeBlock.upNext => [
              if (discovery.upNext.isNotEmpty)
                (
                  'up_next',
                  (_) => UpNextRail(
                      service: discovery,
                      besideContinueWatching:
                          !layout.hidden.contains(HomeBlock.continueWatching)),
                ),
            ],
          HomeBlock.newEpisodes => [
              if (discovery.newEpisodes.isNotEmpty)
                ('new_episodes', (_) => NewEpisodesRail(service: discovery)),
            ],
          HomeBlock.because => [
              if (discovery.because.isNotEmpty)
                ('because', (_) => BecauseRails(service: discovery)),
            ],
          HomeBlock.myList => [
              if (shelves.myList.isNotEmpty)
                ('mylist', (_) => _mine(context, m)),
            ],
          HomeBlock.group => [
              if ((group?.visible ?? false) && onOpenGroupList != null)
                ('group', (_) => _group(context, m, group!)),
            ],
          HomeBlock.recentMovies => [
              if (shelves.movies.isNotEmpty)
                (
                  'recent_movies',
                  (_) => _posters(
                      context, m, block, shelves.movies, cats.allMovies),
                ),
            ],
          HomeBlock.recentSeries => [
              if (shelves.series.isNotEmpty)
                (
                  'recent_series',
                  (_) => _posters(
                      context, m, block, shelves.series, cats.allSeries),
                ),
            ],
          HomeBlock.popular => [
              if (popular.results.isNotEmpty)
                ('popular', (_) => _popular(context, m)),
            ],
          HomeBlock.categories => [
              for (final c in cats.shown)
                (
                  'c:${c.category.type.name}:${c.category.categoryId}',
                  (_) => _category(context, c, cats.shown, m),
                ),
            ],
        },
      // Una sola sección y nada a medias: la pantalla quedaría casi vacía.
      if (categories.length <= 1 && continueWatching.isEmpty)
        ('hint', (_) => _hint(context)),
      (
        'customize',
        (_) => Center(
              child: TextButton.icon(
                onPressed: onCustomize,
                icon: const Icon(RensiIcons.edit, size: 18),
                label: Text(loc.nav_home_customize),
              ),
            ),
      ),
    ];
    return Material(
      color: ds.RensiColors.of(context).bg,
      child: SafeArea(
        bottom: false,
        child: ListView.builder(
          key: const PageStorageKey('home_touch'),
          padding: const EdgeInsets.only(top: 4, bottom: 18),
          itemCount: rows.length,
          findChildIndexCallback: (key) {
            final i = rows
                .indexWhere((r) => r.$1 == (key as ValueKey<String>).value);
            return i < 0 ? null : i;
          },
          itemBuilder: (context, i) => KeyedSubtree(
            key: ValueKey(rows[i].$1),
            child: rows[i].$2(context),
          ),
        ),
      ),
    );
  }

  Widget _section(BuildContext context,
      {required String title, VoidCallback? onSeeAll, required Widget child}) {
    final m = RensiMetrics.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: m.sectionGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: title,
            sidePad: m.marginH,
            actionLabel: onSeeAll == null ? null : context.loc.see_all,
            onAction: onSeeAll,
          ),
          child,
        ],
      ),
    );
  }

  Widget _continueRail(RensiMetrics m) => SizedBox(
        height: m.landscapeHeight + 48,
        child: ListView.separated(
          key: const PageStorageKey('home_continue'),
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.symmetric(horizontal: m.marginH),
          itemCount: continueWatching.length,
          separatorBuilder: (_, __) => SizedBox(width: m.cardGap),
          itemBuilder: (context, i) {
            final h = continueWatching[i];
            final e = episodes[h.streamId];
            final title = watchTitle(h, e);
            final caption = watchCaption(context, h, e);
            return Align(
              key: ValueKey(h.streamId),
              alignment: Alignment.topCenter,
              child: RensiFocusable(
                kind: RensiFocusKind.ring,
                onPressed: () => onResume(h),
                onLongPress: () => onMenu(context, h),
                semanticLabel: caption.isEmpty ? title : '$title, $caption',
                footer: ExcludeSemantics(
                  child: WatchLabel(
                      width: m.landscapeWidth - 5,
                      title: title,
                      caption: caption),
                ),
                child: ExcludeSemantics(
                  child: WatchThumbnail(
                      entry: h,
                      wideArt: e?.art,
                      width: m.landscapeWidth,
                      height: m.landscapeHeight),
                ),
              ),
            );
          },
        ),
      );

  Widget _mine(BuildContext context, RensiMetrics m) => _section(
        context,
        title: context.loc.nav_my_list,
        child: RensiRail(
          sidePadding: m.marginH,
          posterWidth: m.posterWidth,
          children: [
            for (final c in shelves.myList)
              _LongPress(
                key: ValueKey('mine:${c.key}'),
                onLongPress: (tile) => TitleMenu.show(tile, c.content,
                    origin: c.origin, favoriteIds: c.favIds),
                child: RensiPoster(
                  item: c.content,
                  width: m.posterWidth,
                  badge: c.fromActivePlaylist ? null : c.origin.name,
                  badgeTone: RensiBadgeTone.neutral,
                  onTap: () => onOpenMine(c),
                ),
              ),
          ],
        ),
      );

  /// «De tu grupo»: lo recomendado que está en MI proveedor y, al final, la
  /// tarjeta que abre la lista («No está en tu proveedor (3)»).
  Widget _group(BuildContext context, RensiMetrics m, GroupShelf shelf) =>
      _section(
        context,
        title: context.loc.grp_fila_title,
        onSeeAll: shelf.cards.isEmpty ? null : onOpenGroupList,
        child: RensiRail(
          sidePadding: m.marginH,
          posterWidth: m.posterWidth,
          children: [
            for (final c in shelf.cards)
              RensiPoster(
                key: ValueKey('group:${c.key}'),
                item: c.content,
                width: m.posterWidth,
                badge: c.by.isEmpty ? null : context.loc.grp_fila_by(c.by),
                badgeTone: RensiBadgeTone.neutral,
                onTap: () => shelf.open(context, c, onOpen),
              ),
            GroupShelfTile(
              width: m.posterWidth,
              height: m.posterHeight,
              label: shelf.tileLabel(context),
              onTap: onOpenGroupList!,
            ),
          ],
        ),
      );

  Widget _posters(BuildContext context, RensiMetrics m, HomeBlock block,
          List<ContentItem> items, CategoryViewModel? all) =>
      _section(
        context,
        title: block.title(context),
        onSeeAll:
            all == null || onSeeAll == null ? null : () => onSeeAll!(all),
        child: RensiRail(
          sidePadding: m.marginH,
          posterWidth: m.posterWidth,
          children: [
            for (final it in items.take(12))
              _LongPress(
                onLongPress: (tile) => TitleMenu.show(tile, it),
                child: RensiPoster(
                    item: it, width: m.posterWidth, onTap: () => onOpen(it)),
              ),
          ],
        ),
      );

  Widget _category(BuildContext context, CategoryViewModel c,
      List<CategoryViewModel> all, RensiMetrics m) {
    RedesignHome.debugRailBuilds++;
    final items = c.contentItems.take(12).toList();
    final more = onSeeAll != null && c.contentItems.length > items.length;
    return _section(
      context,
      title: homeRowTitle(context, c, all),
      onSeeAll: more ? () => onSeeAll!(c) : null,
      child: RensiRail(
        sidePadding: m.marginH,
        posterWidth: m.posterWidth,
        children: [
          for (final it in items)
            _LongPress(
              onLongPress: (tile) => TitleMenu.show(tile, it),
              child: RensiPoster(
                  item: it, width: m.posterWidth, onTap: () => onOpen(it)),
            ),
        ],
      ),
    );
  }

  Widget _popular(BuildContext context, RensiMetrics m) {
    return Padding(
      padding: EdgeInsets.only(bottom: m.sectionGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
              title: context.loc.popular_section_title, sidePad: m.marginH),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.fromLTRB(m.marginH, 0, m.marginH, 12),
            child: Row(children: [
              for (final w in PopularWindow.values)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 8),
                  child: RensiChip(
                    label: PopularController.windowLabel(context, w),
                    active: popular.window == w,
                    onTap: () => popular.select(w),
                  ),
                ),
            ]),
          ),
          RensiRail(
            sidePadding: m.marginH,
            posterWidth: m.posterWidth,
            children: [
              for (final r in popular.results)
                _LongPress(
                  key: ValueKey('pop:${r.tmdb.id}|${r.tmdb.mediaType.name}'),
                  onLongPress: (tile) => popular.menu(tile, r),
                  child: RensiPoster(
                    item: PopularController.itemOf(r),
                    width: m.posterWidth,
                    badge: PopularController.owned(r)
                        ? null
                        : context.loc.search_not_in_lists,
                    badgeTone: RensiBadgeTone.neutral,
                    onTap: () => popular.open(context, r, onOpen),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _hint(BuildContext context) {
    final c = ds.RensiColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(40, 30, 40, 40),
      child: Column(children: [
        Icon(RensiIcons.empty, size: 40, color: c.text3),
        const SizedBox(height: 12),
        Text(context.loc.home_empty_hint,
            textAlign: TextAlign.center,
            style: RensiType.of(context).body.copyWith(color: c.text2)),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: onSearch,
          icon: const Icon(RensiIcons.search, size: 18),
          label: Text(context.loc.search),
        ),
      ]),
    );
  }
}

/// Toque largo sobre un póster: «Más opciones».
class _LongPress extends StatelessWidget {
  const _LongPress({super.key, required this.onLongPress, required this.child});
  final void Function(BuildContext tile) onLongPress;
  final Widget child;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onLongPress: () => onLongPress(context),
        child: child,
      );
}

/// Destacado 16:9, nunca más del 40 % del alto. Con algo a medias, lo reanuda;
/// sin historial, rota cada 8 s entre cinco títulos recientes.
class _Hero extends StatefulWidget {
  const _Hero({
    required this.resume,
    required this.episode,
    this.hello,
    required this.items,
    required this.onResume,
    required this.onOpen,
    required this.onPlay,
  });

  final WatchHistory? resume;
  final EpisodeLabel? episode;

  /// De quién puede hablar el saludo ([homeHello]).
  final HomeHelloNotifier? hello;
  final List<ContentItem> items;
  final void Function(WatchHistory) onResume;
  final void Function(ContentItem) onOpen, onPlay;

  @override
  State<_Hero> createState() => _HeroState();
}

class _HeroState extends State<_Hero> {
  static const Duration _every = Duration(seconds: 8);
  Timer? _timer;
  int _index = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _schedule();
  }

  @override
  void didUpdateWidget(_Hero old) {
    super.didUpdateWidget(old);
    _schedule();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _schedule() {
    final rotate = widget.resume == null &&
        widget.items.length > 1 &&
        !RensiMotion.reduced(context) &&
        // Otra sección o una pantalla encima: que no trabaje a escondidas.
        TickerMode.of(context) &&
        (ModalRoute.of(context)?.isCurrent ?? true);
    if (!rotate) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    _timer ??= Timer.periodic(_every, (_) {
      if (mounted) setState(() => _index++);
    });
  }

  @override
  Widget build(BuildContext context) {
    final m = RensiMetrics.of(context);
    final size = MediaQuery.sizeOf(context);
    final resume = widget.resume;
    final item =
        resume != null ? null : widget.items[_index % widget.items.length];
    return LayoutBuilder(builder: (context, box) {
      final width = box.maxWidth - 2 * m.marginH;
      final height =
          math.max(190.0, math.min(width * 9 / 16, size.height * 0.4));
      return Padding(
        padding: EdgeInsets.fromLTRB(m.marginH, 0, m.marginH, m.sectionGap),
        child: ClipRRect(
          borderRadius: RensiRadius.controlAll,
          child: SizedBox(
            key: const ValueKey('home_hero'),
            height: height,
            child: GestureDetector(
              onTap: () => resume != null
                  ? widget.onResume(resume)
                  : widget.onOpen(item!),
              child: AnimatedSwitcher(
                duration: RensiMotion.resolve(
                    context, const Duration(milliseconds: 400)),
                // El veredicto del saludo y el paso del reloj solo rehacen
                // el destacado, no Inicio.
                child: resume == null || widget.hello == null
                    ? _slide(context, resume, item)
                    : ValueListenableBuilder(
                        key: ValueKey(resume.streamId),
                        valueListenable: widget.hello!,
                        builder: (context, verdict, _) =>
                            _slide(context, resume, item, verdict),
                      ),
              ),
            ),
          ),
        ),
      );
    });
  }

  Widget _slide(BuildContext context, WatchHistory? resume, ContentItem? item,
      [HomeHello? verdict]) {
    final t = RensiType.of(context);
    // Sobre una imagen mandan siempre los tonos oscuros, también en tema claro.
    final d = ds.RensiColors.dark();
    final loc = context.loc;
    final info = item == null ? null : HomeSpotlight.item(item);
    final title =
        resume != null ? watchTitle(resume, widget.episode) : displayName(item!);
    // Lo de «alma» se calcula aquí, al construir la portada: sin reloj propio.
    final alma = resume == null ? null : Alma.of(context);
    final ends = resume == null ? null : watchEnds(alma!, resume);
    // Sin título: es el que va justo debajo, y así cabe entero.
    final hello = resume == null
        ? null
        : homeHello(alma!, resume, widget.episode, verdict, named: false);
    final caption = resume != null
        ? [
            watchCaption(context, resume, widget.episode),
            if (ends != null) ends,
          ].where((s) => s.isNotEmpty).join(' · ')
        : [if (info!.rating != null) '★ ${info.rating}', ...info.meta]
            .join(' · ');
    return Stack(
      key: ValueKey(resume?.streamId ?? item!.id),
      fit: StackFit.expand,
      children: [
        if (item != null)
          _HeroArt(item: item)
        else
          RensiArtwork(
            url: widget.episode?.art ?? resume!.imagePath,
            title: title,
            radius: 0,
            framed: true,
            compactFallback: true,
          ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [
                for (final a in const [0.96, 0.6, 0.0]) d.bg.withValues(alpha: a),
              ],
              stops: const [0.0, 0.45, 0.9],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              // Encima del título: lo de debajo no se mueve al llegar.
              if (hello != null)
                AlmaDetalle(
                  builder: (_) => Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(hello,
                        key: const ValueKey('home_hello'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: t.label.copyWith(color: d.text2)),
                  ),
                ),
              Flexible(
                child: Text(title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: t.title.copyWith(color: d.text)),
              ),
              if (caption.isNotEmpty)
                Text(caption,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.label.copyWith(color: d.text2)),
              const SizedBox(height: 8),
              Row(children: [
                Flexible(
                  child: FilledButton.icon(
                    onPressed: () => resume != null
                        ? widget.onResume(resume)
                        : widget.onPlay(item!),
                    style: FilledButton.styleFrom(
                      backgroundColor: d.focus,
                      foregroundColor: d.onFocus,
                      minimumSize: const Size(0, 48),
                    ),
                    icon: const Icon(RensiIcons.play),
                    label: Text(
                      resume != null ? loc.nav_resume : loc.start_watching,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                if (item != null) ...[
                  const SizedBox(width: 4),
                  IconButton(
                    icon: const Icon(RensiIcons.info),
                    color: d.text,
                    tooltip: loc.info,
                    onPressed: () => widget.onOpen(item),
                  ),
                  SaveToListButton(item: item, overArtwork: true),
                ],
              ]),
            ],
          ),
        ),
      ],
    );
  }
}

/// Fondo 16:9 de la película destacada, de TMDb y solo si hay identificador:
/// buscarlo por título acertaría a veces con OTRA película. Mientras llega, o
/// si no hay, la carátula.
class _HeroArt extends StatefulWidget {
  const _HeroArt({required this.item});
  final ContentItem item;

  @override
  State<_HeroArt> createState() => _HeroArtState();
}

class _HeroArtState extends State<_HeroArt> {
  String? _backdrop;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  Future<void> _resolve() async {
    final id = widget.item.tmdbId;
    if (widget.item.contentType != ContentType.vod || id == null || id <= 0) {
      return;
    }
    try {
      final d = await TmdbService().detail(id, TmdbMediaType.movie);
      if (!mounted || (d.backdropPath ?? '').isEmpty) return;
      setState(() => _backdrop = d.backdropUrl);
    } catch (_) {
      // Opcional: se queda la carátula.
    }
  }

  @override
  Widget build(BuildContext context) => RensiKeyArt.raw(
        seed: widget.item.id,
        title: widget.item.name,
        imagePath: widget.item.imagePath,
        backdrop: _backdrop != null
            ? [_backdrop!]
            : widget.item.seriesStream?.backdropPath,
        preferBackdrop: true,
        titleScale: 0,
      );
}
