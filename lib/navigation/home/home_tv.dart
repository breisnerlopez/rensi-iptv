import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/category_view_model.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/navigation/home/home_rows.dart';
import 'package:rensi_iptv/navigation/home/popular_controller.dart';
import 'package:rensi_iptv/redesign/home_redesign.dart';
import 'package:rensi_iptv/redesign/rensi_widgets.dart' show RensiKeyArt;
import 'package:rensi_iptv/services/tmdb_service.dart';
import 'package:rensi_iptv/widgets/live/remote_list.dart';

/// Una fila del Inicio de TV. Todas tienen alto conocido, así que la página se
/// ancla por cálculo y no midiendo widgets que aún no existen.
class _HomeRow {
  const _HomeRow({
    required this.id,
    this.title,
    required this.cards,
    required this.count,
    required this.build,
    required this.spotlight,
    this.lead = 0,
    this.gap = true,
  });

  /// Estable: al aparecer o irse «Seguir viendo», las demás filas conservan su
  /// estado (posición, foco, carátulas ya pintadas).
  final String id;
  final String? title;

  /// Alto de las tarjetas, anillo y rótulo incluidos.
  final double cards;
  final int count;
  final Widget Function(BuildContext context, FocusNode node, int index) build;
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
    required this.continueWatching,
    required this.episodes,
    required this.categories,
    required this.popular,
    required this.onResume,
    required this.onRemove,
    required this.onOpen,
    this.onSeeAll,
    this.onSeeAllContinue,
  });

  final List<WatchHistory> continueWatching;
  final Map<String, EpisodeLabel> episodes;
  final List<CategoryViewModel> categories;
  final PopularController popular;
  final void Function(WatchHistory) onResume;

  /// Ya con confirmación.
  final void Function(WatchHistory) onRemove;
  final void Function(ContentItem) onOpen;
  final void Function(CategoryViewModel)? onSeeAll;
  final VoidCallback? onSeeAllContinue;

  /// Borde superior de la cabecera del carril enfocado.
  static const double anchor = 172;

  @override
  State<HomeTv> createState() => _HomeTvState();
}

class _HomeTvState extends State<HomeTv> {
  static const double _top = 160;
  static const double _pad = HomeTv.anchor - _top;
  static const double _ring = RensiFocusSpec.ringReserve;

  /// Título y «quedan…» bajo la tarjeta de Seguir viendo.
  static const double _caption = 46;

  /// 16 desde el raíl hasta la IMAGEN; 32 de zona segura a la derecha.
  static const EdgeInsets _sides =
      EdgeInsets.only(left: 16 - _ring, right: 32 - _ring);

  final ScrollController _scroll = ScrollController();
  final Map<String, RemoteListController> _rails = {};
  final Map<String, int> _remembered = {};
  final ValueNotifier<HomeSpotlight?> _spotlight = ValueNotifier(null);
  Timer? _spotTimer;

  List<_HomeRow> _rows = const [];
  String? _focusedRow;
  bool _hasFocus = false;

  /// El usuario ya ha pulsado algo: el foco es suyo y no se le mueve.
  bool _touched = false;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _update();
  }

  @override
  void didUpdateWidget(HomeTv old) {
    super.didUpdateWidget(old);
    _update();
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _spotTimer?.cancel();
    _scroll.dispose();
    _spotlight.dispose();
    super.dispose();
  }

  void _update() {
    final before = [for (final r in _rows) r.id];
    _rows = _buildRows();
    if (_rows.isEmpty) return;
    _spotlight.value ??= _rows.first.spotlight(0);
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
        _hasFocus || _touched ? _focusRow(i) : _anchor(i, jump: true);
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

  // --- Filas ----------------------------------------------------------------

  List<_HomeRow> _buildRows() {
    const m = RensiMetrics.tv;
    final poster = m.posterHeight + 2 * _ring;
    final loc = context.loc;
    final cw = widget.continueWatching;
    final popular = widget.popular.results;
    return [
      if (cw.isNotEmpty)
        _HomeRow(
          id: 'continue',
          title: loc.continue_watching,
          cards: m.landscapeHeight + 2 * _ring + _caption,
          count: cw.length + (widget.onSeeAllContinue == null ? 0 : 1),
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
                  onTap: () => widget.onResume(cw[i]),
                  onRemove: () => widget.onRemove(cw[i]),
                ),
        ),
      if (popular.isNotEmpty) ...[
        _HomeRow(
          id: 'popular_window',
          title: loc.popular_section_title,
          cards: 44,
          count: PopularWindow.values.length,
          gap: false,
          spotlight: (_) => HomeSpotlight.item(
              PopularController.itemOf(widget.popular.results.first)),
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
          cards: poster,
          lead: _HomeRow.header + 44,
          count: popular.length,
          spotlight: (i) =>
              HomeSpotlight.item(PopularController.itemOf(popular[i])),
          build: (context, node, i) => _PosterCard(
            node: node,
            item: PopularController.itemOf(popular[i]),
            badge: PopularController.owned(popular[i])
                ? null
                : loc.search_not_in_lists,
            onTap: () =>
                widget.popular.open(context, popular[i], widget.onOpen),
          ),
        ),
      ],
      for (final c in widget.categories) _categoryRow(c, poster),
    ];
  }

  _HomeRow _categoryRow(CategoryViewModel c, double cards) {
    // El controlador carga 13 por categoría: 12 a la vista y uno que delata que
    // hay más.
    final items = c.contentItems.take(12).toList();
    final more = widget.onSeeAll != null && c.contentItems.length > 12;
    return _HomeRow(
      id: 'c:${c.category.type.name}:${c.category.categoryId}',
      title: homeRowTitle(context, c),
      cards: cards,
      count: items.length + (more ? 1 : 0),
      spotlight: (i) =>
          i >= items.length ? null : HomeSpotlight.item(items[i]),
      build: (context, node, i) => i >= items.length
          ? _SeeAllCard(
              node: node,
              width: RensiMetrics.tv.posterWidth,
              height: RensiMetrics.tv.posterHeight,
              onTap: () => widget.onSeeAll!(c),
            )
          : _PosterCard(
              node: node,
              item: items[i],
              onTap: () => widget.onOpen(items[i]),
            ),
    );
  }

  HomeSpotlight _continueSpotlight(WatchHistory h) {
    final e = widget.episodes[h.streamId];
    return HomeSpotlight(
      id: 'h:${h.streamId}',
      title: watchTitle(h, e),
      meta: [watchCaption(context, h, e)],
      synopsis: e != null && h.title != e.series ? h.title : null,
    );
  }

  static double _extent(_HomeRow r) => switch (r.id) {
        'continue' => RensiMetrics.tv.landscapeWidth + RensiMetrics.tv.cardGap,
        'popular_window' => 140,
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

  void _focusRow(int row) {
    if (row < 0 || row >= _rows.length) return;
    final id = _rows[row].id;
    _anchor(row);
    if (_rail(id).isAttached) {
      _rail(id).focus();
    } else {
      _anchor(row, jump: true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _rail(id).focus();
      });
    }
  }

  void _cross(String from, int direction) {
    final i = _rows.indexWhere((r) => r.id == from);
    if (i >= 0) _focusRow(i + direction);
  }

  void _onCardFocus(String row, int index) {
    _remembered[row] = index;
    if (_focusedRow != row) {
      _focusedRow = row;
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
              child: _Backdrop(spotlight: _spotlight),
            ),
            PositionedDirectional(
              start: 16,
              end: 32,
              top: 24,
              height: 132,
              child: _ContextStrip(spotlight: _spotlight),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: _top,
              bottom: 0,
              child: ListView.builder(
                key: const PageStorageKey('home_rows'),
                controller: _scroll,
                // Sitio para anclar también el último carril.
                padding: EdgeInsets.only(
                  top: _pad,
                  bottom:
                      math.max(24, box.maxHeight - _top - _pad - last),
                ),
                cacheExtent: 420,
                itemCount: _rows.length,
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
                child: Semantics(
                  header: true,
                  child: Text(r.title!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.heading.copyWith(color: c.text)),
                ),
              ),
            ),
          SizedBox(
            height: r.cards,
            child: RemoteList(
              axis: Axis.horizontal,
              controller: _rail(r.id),
              initialIndex: (_remembered[r.id] ?? 0).clamp(0, r.count - 1),
              autofocus: i == 0,
              itemCount: r.count,
              itemExtent: _extent(r),
              padding: Directionality.of(context) == TextDirection.rtl
                  ? _sides.flipped
                  : _sides,
              onFocusIndex: (index) => _onCardFocus(r.id, index),
              onCross: (d) => _cross(r.id, d),
              itemBuilder: (context, index, node) => Align(
                alignment: AlignmentDirectional.topStart,
                child: r.build(context, node, index),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Franja de contexto y fondo
// ---------------------------------------------------------------------------

class _ContextStrip extends StatelessWidget {
  const _ContextStrip({required this.spotlight});
  final ValueNotifier<HomeSpotlight?> spotlight;

  @override
  Widget build(BuildContext context) {
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    return _SpotlightDetail(
      spotlight: spotlight,
      builder: (context, s) {
        if (s == null) return const SizedBox.shrink();
        return ExcludeSemantics(
          // La tarjeta enfocada ya lo dice todo: leerlo aquí sería repetir.
          child: Column(
            key: const ValueKey('home_context'),
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: Text(s.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.display.copyWith(color: c.text)),
              ),
              const SizedBox(height: RensiSpace.s1),
              SizedBox(
                height: 22,
                child: Row(children: [
                  if (s.rating != null) ...[
                    Icon(RensiIcons.favoriteOn, size: 16, color: c.gold),
                    const SizedBox(width: 4),
                    Text(s.rating!, style: t.body.copyWith(color: c.text)),
                    const SizedBox(width: RensiSpace.s3),
                  ],
                  Flexible(
                    child: Text(s.meta.join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.body.copyWith(color: c.text2)),
                  ),
                ]),
              ),
              SizedBox(
                height: 24,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Text(s.synopsis ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.body.copyWith(color: c.text2)),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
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
                child: url == null
                    ? const SizedBox.expand(key: ValueKey('none'))
                    : CachedNetworkImage(
                        key: ValueKey(url),
                        imageUrl: url,
                        fit: BoxFit.cover,
                        width: double.infinity,
                        height: double.infinity,
                        memCacheWidth: 960,
                        fadeInDuration: RensiMotion.backdrop,
                        errorWidget: (_, __, ___) => const SizedBox.expand(),
                      ),
              );
            },
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: AlignmentDirectional.centerStart
                    .resolve(Directionality.of(context)),
                end: AlignmentDirectional.centerEnd
                    .resolve(Directionality.of(context)),
                colors: [bg, bg.withValues(alpha: 0.35), clear],
                stops: const [0, 0.5, 1],
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: [bg, bg.withValues(alpha: 0.6), clear],
                stops: const [0, 0.45, 1],
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Completa la película enfocada con su sinopsis y fondo de TMDb. El servicio
/// guarda en caché cada ficha; sin clave o sin red se queda como estaba.
class _SpotlightDetail extends StatefulWidget {
  const _SpotlightDetail({required this.spotlight, required this.builder});
  final ValueNotifier<HomeSpotlight?> spotlight;
  final Widget Function(BuildContext, HomeSpotlight?) builder;

  @override
  State<_SpotlightDetail> createState() => _SpotlightDetailState();
}

class _SpotlightDetailState extends State<_SpotlightDetail> {
  HomeSpotlight? _shown;

  @override
  void initState() {
    super.initState();
    widget.spotlight.addListener(_changed);
    _shown = widget.spotlight.value;
    WidgetsBinding.instance.addPostFrameCallback((_) => _complete());
  }

  @override
  void dispose() {
    widget.spotlight.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    void apply() {
      if (!mounted) return;
      setState(() => _shown = widget.spotlight.value);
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
    final s = _shown;
    final id = s?.tmdbId;
    if (!mounted || s == null || id == null || id <= 0) return;
    if (s.synopsis != null && s.backdrop != null) return;
    try {
      final d = await TmdbService().detail(id, TmdbMediaType.movie,
          locale: Localizations.localeOf(context));
      if (!mounted || _shown?.id != s.id) return;
      final overview = d.overview?.trim() ?? '';
      setState(() => _shown = s.withDetail(
            synopsis: overview.isEmpty ? null : overview,
            backdrop:
                (d.backdropPath ?? '').isEmpty ? null : d.backdropUrl,
          ));
    } catch (_) {
      // Opcional: sin ficha no hay sinopsis, y no es un error que enseñar.
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _shown);
}

// ---------------------------------------------------------------------------
// Tarjetas
// ---------------------------------------------------------------------------

class _PosterCard extends StatelessWidget {
  const _PosterCard({
    required this.node,
    required this.item,
    required this.onTap,
    this.badge,
  });

  final FocusNode node;
  final ContentItem item;
  final VoidCallback onTap;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    const m = RensiMetrics.tv;
    final c = RensiColors.of(context);
    return RensiFocusable(
      key: ValueKey('f:home:${item.contentType.name}:${item.id}'),
      focusNode: node,
      kind: RensiFocusKind.ring,
      reveal: const RensiReveal.none(),
      onPressed: onTap,
      semanticLabel: badge == null ? item.name : '${item.name}, $badge',
      child: ExcludeSemantics(
        child: ClipRRect(
          borderRadius: RensiRadius.imageAll,
          child: SizedBox(
            width: m.posterWidth,
            height: m.posterHeight,
            child: Stack(fit: StackFit.expand, children: [
              RensiKeyArt(item: item),
              if (badge != null)
                PositionedDirectional(
                  start: 0,
                  end: 0,
                  bottom: 0,
                  child: Container(
                    color: c.surface3,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                    child: Text(badge!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: RensiType.of(context)
                            .caption
                            .copyWith(color: c.text2)),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _ContinueCard extends StatelessWidget {
  const _ContinueCard({
    required this.node,
    required this.entry,
    required this.episode,
    required this.onTap,
    required this.onRemove,
  });

  final FocusNode node;
  final WatchHistory entry;
  final EpisodeLabel? episode;
  final VoidCallback onTap, onRemove;

  @override
  Widget build(BuildContext context) {
    const m = RensiMetrics.tv;
    final title = watchTitle(entry, episode);
    final caption = watchCaption(context, entry, episode);
    return RensiFocusable(
      key: ValueKey('f:home:continue:${entry.streamId}'),
      focusNode: node,
      kind: RensiFocusKind.ring,
      reveal: const RensiReveal.none(),
      onPressed: onTap,
      onLongPress: onRemove,
      semanticLabel: '$title, $caption',
      footer: ExcludeSemantics(
        child: WatchLabel(
            width: m.landscapeWidth, title: title, caption: caption),
      ),
      child: ExcludeSemantics(
        child: WatchThumbnail(
          entry: entry,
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
      {super.key, required this.entry, required this.width, required this.height});

  final WatchHistory entry;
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
          RensiKeyArt.raw(
            seed: entry.streamId,
            title: entry.title,
            imagePath: entry.imagePath ?? '',
            titleScale: 0,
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
    required this.node,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final FocusNode node;
  final String label;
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
            width: 124,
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
