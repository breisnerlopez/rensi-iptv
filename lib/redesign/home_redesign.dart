import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/screens/groups_content/group_list_screen.dart';
import 'package:rensi_iptv/widgets/groups/group_shelf.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/category_view_model.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/navigation/home/home_customize_screen.dart';
import 'package:rensi_iptv/navigation/home/home_layout.dart';
import 'package:rensi_iptv/navigation/home/home_rows.dart';
import 'package:rensi_iptv/navigation/home/home_shelves.dart';
import 'package:rensi_iptv/navigation/home/home_touch.dart';
import 'package:rensi_iptv/navigation/home/home_tv.dart';
import 'package:rensi_iptv/navigation/home/popular_controller.dart';
import 'package:rensi_iptv/navigation/my_list.dart';
import 'package:rensi_iptv/redesign/rensi_widgets.dart';
import 'package:rensi_iptv/screens/onboarding/home_notices.dart';
import 'package:rensi_iptv/screens/onboarding/setup_tasks.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/catalog_sync.dart';
import 'package:rensi_iptv/services/discovery/discovery_library.dart';
import 'package:rensi_iptv/services/discovery/discovery_service.dart';
import 'package:rensi_iptv/widgets/cast/cast_history_replay.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';

/// «Inicio»: lo que dejaste a medias y el catálogo en carriles. Elige la
/// variante de mando ([HomeTv]) o la táctil ([HomeTouch]) y pone los datos que
/// comparten.
class RedesignHome extends StatefulWidget {
  const RedesignHome({
    super.key,
    required this.movieCategories,
    required this.seriesCategories,
    required this.onOpen,
    required this.onPlay,
    this.continueWatching = const [],
    required this.onResume,
    required this.onRemove,
    this.onSearch,
    this.onSeeAll,
    this.onSeeAllContinue,
    this.loading = false,
    this.failed = false,
    this.onRetry,
  });

  final List<CategoryViewModel> movieCategories;
  final List<CategoryViewModel> seriesCategories;

  /// Lo que está a medias, lo más reciente primero. [WatchHistory] y no
  /// [ContentItem] porque la posición es lo que importa.
  final List<WatchHistory> continueWatching;

  /// Reanuda en la posición guardada, sin pasar por la ficha.
  ///
  /// Obligatorio, como [onRemove]: cuando era opcional, olvidarlo escondía el
  /// carril sin ningún aviso.
  final void Function(WatchHistory) onResume;

  /// Retira una entrada (OK mantenido o MENU), tras confirmar. Sin esto, una
  /// entrada cuyo contenido ya no existe era imborrable.
  final void Function(WatchHistory) onRemove;

  /// Si devuelve un futuro, termina al cerrar lo que abrió: un favorito de otra
  /// lista cambia de credenciales mientras tanto.
  final FutureOr<void> Function(ContentItem) onOpen;
  final void Function(ContentItem) onPlay;
  final VoidCallback? onSearch;

  /// Abre la rejilla completa de una categoría.
  final void Function(CategoryViewModel)? onSeeAll;
  final VoidCallback? onSeeAllContinue;

  /// Aún no se sabe qué trae la lista: sin nada que enseñar, se dice «cargando».
  final bool loading;

  /// No se pudo cargar: sin nada que enseñar, se dice y se ofrece [onRetry].
  final bool failed;
  final VoidCallback? onRetry;

  /// Carriles de categoría CONSTRUIDOS. Solo lo leen los tests, para demostrar
  /// que son perezosos.
  static int debugRailBuilds = 0;

  @override
  State<RedesignHome> createState() => _RedesignHomeState();
}

class _RedesignHomeState extends State<RedesignHome>
    with WidgetsBindingObserver {
  final PopularController _popular = PopularController();
  final HomeShelves _shelves = HomeShelves();

  /// «De tu grupo». Sin servicio inyectado (`GroupScope`) no pinta nada.
  final GroupShelf _group = GroupShelf();

  /// Lo enviado por los teléfonos: se pide ya, y basta para tener Inicio aunque
  /// el catálogo de una lista recién añadida no haya llegado.
  final CastHistoryStore _sent = CastHistoryStore();
  final DiscoveryService _discovery = DiscoveryService.instance;
  HomeLayout _layout = const HomeLayout();
  bool? _visible;
  late final _tasks = accountSetupTasks();
  Map<String, EpisodeLabel> _episodes = const {};

  /// Con qué se puede saludar sobre el primer «Seguir viendo»; null mientras
  /// no se sabe (o con los detalles apagados): entonces no hay saludo. Llega a
  /// la cabecera de la fila y al destacado sin repintar Inicio.
  final HomeHelloNotifier _hello = HomeHelloNotifier();
  String? _helloAsked;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _popular.addListener(_onPopular);
    _shelves.addListener(_onPopular);
    unawaited(_shelves.load());
    _group.addListener(_onPopular);
    unawaited(_group.load());
    _sent.addListener(_onPopular);
    unawaited(_sent.load());
    _discovery.addListener(_onDiscovery);
    CatalogSync.instance.pending.addListener(_onPopular);
    unawaited(_discovery.start());
    _loadEpisodes();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    unawaited(_popular.start(Localizations.localeOf(context)));
    // Ajustes también cambia estas preferencias: se releen al volver aquí.
    final visible = TickerMode.of(context);
    if (visible && visible != _visible) {
      unawaited(_loadLayout());
      if (_visible != null) unawaited(_discovery.refreshIfStale());
      unawaited(_shelves.refreshIfFiltered());
      if (_visible != null) unawaited(_group.refresh());
    }
    _visible = visible;
  }

  /// El plazo del PIN puede haber caducado con la app en segundo plano.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_shelves.refreshIfFiltered());
      // Las horas de fin son de cuando se pintaron: al volver, las de ahora.
      // Solo se rehacen esas frases; Inicio no se repinta.
      if (Alma.permite(AlmaPieza.hora) && mounted) _hello.tick();
    }
  }

  Future<void> _enterPin() async {
    if (await showParentalPinDialog(context) && mounted) {
      await _shelves.refreshIfFiltered();
    }
  }

  Future<void> _loadLayout() async {
    try {
      final next = await HomeLayout.load();
      if (mounted) setState(() => _layout = next);
    } catch (_) {
      // Se queda el orden de fábrica.
    }
    if (mounted) unawaited(_loadHello());
  }

  /// Averigua si el primer «Seguir viendo» se puede nombrar en el saludo: la
  /// categoría de ESA fila, con el filtro que Inicio ya tiene. Va después de
  /// pintar y no retiene nada; apagado, ni se pregunta.
  Future<void> _loadHello() async {
    final first = widget.continueWatching.firstOrNull;
    final filter = _shelves.filter;
    if (!Alma.permite(AlmaPieza.titulo) ||
        first == null ||
        filter == null ||
        watchRemaining(first) == null) {
      _helloAsked = null;
      _hello.value = null;
      return;
    }
    final tv = ResponsiveHelper.isTenFoot(context);
    final key = '$tv ${first.playlistId} ${first.contentType.name} '
        '${first.streamId} ${identityHashCode(filter)}';
    if (_helloAsked == key) return;
    _helloAsked = key;
    // En el teléfono el saludo no nombra nada (el título está justo debajo):
    // no hace falta preguntar.
    if (!tv) {
      _hello.value = HomeHello.of(first, null, AlmaPrivacy(filter));
      return;
    }
    try {
      final of = await filter.categoriesOf(first.playlistId, [first]);
      if (!mounted || _helloAsked != key) return;
      _hello.value = HomeHello.of(
          first,
          of[DiscoveryLibrary.watchKey(first.contentType, first.streamId)],
          AlmaPrivacy(filter));
    } catch (_) {
      // Sin saber de quién es, no se saluda.
      if (_helloAsked == key) _helloAsked = null;
    }
  }

  Future<void> _customize() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => const HomeCustomizeScreen()));
    await _loadLayout();
  }

  void _openMine(MyListCard card) =>
      unawaited(MyList.open(card, widget.onOpen));

  Future<void> _openGroupList() async {
    final service = _group.service;
    if (service == null) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => GroupListScreen(service: service)));
    if (mounted) unawaited(_group.refresh());
  }

  @override
  void didUpdateWidget(RedesignHome old) {
    super.didUpdateWidget(old);
    if (!listEquals([for (final h in old.continueWatching) h.streamId],
        [for (final h in widget.continueWatching) h.streamId])) {
      _loadEpisodes();
    }
    if (Alma.permite(AlmaPieza.titulo)) unawaited(_loadHello());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _hello.dispose();
    _popular
      ..removeListener(_onPopular)
      ..dispose();
    _shelves
      ..removeListener(_onPopular)
      ..dispose();
    _group
      ..removeListener(_onPopular)
      ..dispose();
    CatalogSync.instance.pending.removeListener(_onPopular);
    _sent
      ..removeListener(_onPopular)
      ..dispose();
    // El servicio es de la app: sigue vivo al cambiar de lista.
    _discovery.removeListener(_onDiscovery);
    super.dispose();
  }

  void _onDiscovery() {
    if (!mounted) return;
    setState(() {});
    // Va detrás de lo local y se frena solo: no repite antes de 15 minutos.
    if (_discovery.ready && !_layout.hidden.contains(HomeBlock.because)) {
      unawaited(_discovery.loadBecause(Localizations.localeOf(context)));
    }
  }

  void _onPopular() {
    if (!mounted) return;
    setState(() {});
    // El filtro de privacidad llega con las estanterías.
    if (Alma.permite(AlmaPieza.titulo)) unawaited(_loadHello());
  }

  Future<void> _loadEpisodes() async {
    if (widget.continueWatching.every((h) => h.seriesId == null)) return;
    try {
      final labels = await loadEpisodeLabels(widget.continueWatching);
      if (mounted) setState(() => _episodes = labels);
    } catch (_) {
      // Solo son rótulos: queda el título del historial.
    }
  }

  Future<void> _confirmRemove(WatchHistory h) async {
    final ok = await confirmRemoveFromHistory(context);
    if (ok && mounted) widget.onRemove(h);
  }

  /// Lo que se enseña en vez de «no hay nada» mientras eso no se sepa.
  Widget? _waiting(BuildContext context, {required bool locked}) {
    final playlist = AppState.currentPlaylist;
    final sync = CatalogSync.instance;
    final c = RensiColors.of(context);
    if (widget.loading ||
        playlist != null && sync.pending.value == playlist.id) {
      return Material(
        color: c.bg,
        // Con el foco dentro, IZQUIERDA abre el raíl a la primera. Sin borde: no
        // hay nada que pulsar, y al llegar las filas pasa a la primera.
        child: Focus(
          autofocus: true,
          debugLabel: 'inicio:cargando',
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RensiLoadingDots(color: c.text2),
                const SizedBox(height: RensiSpace.s4),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    context.loc.nav_home_loading,
                    textAlign: TextAlign.center,
                    style: RensiType.of(context)
                        .bodyLarge
                        .copyWith(color: c.text2),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final syncFailed = playlist != null && sync.hasFailed(playlist.id);
    if (locked || (!widget.failed && !syncFailed)) return null;
    return Material(
      color: c.bg,
      child: RensiStateView.error(
        message: context.loc.dat_content_failed,
        onAction: () => syncFailed
            ? unawaited(sync.resume(playlist))
            : widget.onRetry?.call(),
      ),
    );
  }

  void _watchMenu(BuildContext tile, WatchHistory h) =>
      unawaited(showWatchMenu(
        tile,
        h,
        title: watchTitle(h, _episodes[h.streamId]),
        onResume: () => widget.onResume(h),
        onRemove: () {
          if (mounted) widget.onRemove(h);
        },
      ));

  @override
  Widget build(BuildContext context) {
    final tv = ResponsiveHelper.isTenFoot(context);
    final filter = _shelves.filter;
    final categories = filter == null
        ? const <CategoryViewModel>[]
        : homeCategories(filter.categories(widget.movieCategories),
            filter.categories(widget.seriesCategories));
    if (categories.isEmpty &&
        widget.continueWatching.isEmpty &&
        !(tv &&
            _sent.items.isNotEmpty &&
            !_layout.hidden.contains(HomeBlock.fromPhone)) &&
        _shelves.myList.isEmpty &&
        !(_group.visible && !_layout.hidden.contains(HomeBlock.group)) &&
        _discovery.upNext.isEmpty &&
        _discovery.because.isEmpty &&
        _popular.results.isEmpty) {
      final locked = filter != null &&
          (filter.pinHides(widget.movieCategories) ||
              filter.pinHides(widget.seriesCategories));
      final waiting = _waiting(context, locked: locked);
      if (waiting != null) return waiting;
      // Sin el filtro aún no se sabe si hay algo: se sigue, sin afirmar nada.
      if (filter != null) {
        return Material(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: RensiEmptyState(
              // Otro aviso, otro botón: con el foco puesto en el suyo.
              key: ValueKey(locked),
              icon: locked ? RensiIcons.lock : RensiIcons.movies,
              title: locked
                  ? context.loc.nav_home_locked_title
                  : context.loc.home_empty_title,
              body: locked
                  ? context.loc.nav_home_locked_hint
                  : context.loc.home_empty_hint,
              actionLabel:
                  locked ? context.loc.parental_enter_pin : context.loc.search,
              onAction: locked ? _enterPin : () => widget.onSearch?.call(),
            ),
          ),
        );
      }
    }
    if (tv) {
      return HomeTv(
        notices: HomeNotices(tasks: _tasks, padding: EdgeInsets.zero),
        continueWatching: widget.continueWatching,
        episodes: _episodes,
        categories: categories,
        popular: _popular,
        shelves: _shelves,
        group: _group,
        onOpenGroupList: _openGroupList,
        sent: _sent,
        discovery: _discovery,
        layout: _layout,
        filling: widget.loading,
        playlistId: AppState.currentPlaylist?.id ?? '',
        hello: _hello,
        onCustomize: _customize,
        onOpenMine: _openMine,
        onResume: widget.onResume,
        onRemove: _confirmRemove,
        onMenu: _watchMenu,
        onOpen: widget.onOpen,
        onSeeAll: widget.onSeeAll,
        onSeeAllContinue: widget.onSeeAllContinue,
      );
    }
    return HomeTouch(
      notices: HomeNotices(
        tasks: _tasks,
        padding: EdgeInsets.symmetric(
            horizontal: RensiMetrics.of(context).marginH, vertical: 12),
      ),
      continueWatching: widget.continueWatching,
      episodes: _episodes,
      categories: categories,
      popular: _popular,
      shelves: _shelves,
      group: _group,
      onOpenGroupList: _openGroupList,
      discovery: _discovery,
      layout: _layout,
      hello: _hello,
      onCustomize: _customize,
      onOpenMine: _openMine,
      onResume: widget.onResume,
      onMenu: _watchMenu,
      onOpen: widget.onOpen,
      onPlay: widget.onPlay,
      onSearch: widget.onSearch,
      onSeeAll: widget.onSeeAll,
      onSeeAllContinue: widget.onSeeAllContinue,
    );
  }
}
