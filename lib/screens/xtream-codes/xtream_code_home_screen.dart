import 'dart:async';

import 'package:rensi_iptv/screens/playlist_access_gate.dart';
import 'package:rensi_iptv/services/tv_home_service.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/controllers/history_reload_gate.dart';
import 'package:rensi_iptv/controllers/xtream_code_home_controller.dart';
import 'package:rensi_iptv/models/api_configuration_model.dart';
import 'package:rensi_iptv/models/category_view_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/view_state.dart';
import 'package:rensi_iptv/widgets/playlist_states.dart';
import 'package:rensi_iptv/controllers/watch_history_controller.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/iptv_repository.dart';
import 'package:rensi_iptv/screens/category_detail_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_playlist_settings_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/catalog_sync.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/utils/navigate_by_content_type.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/catalog_section.dart';
import 'package:rensi_iptv/navigation/home_shell.dart';
import 'package:rensi_iptv/navigation/home_slot.dart';
import 'package:rensi_iptv/navigation/resume_point.dart';
import 'package:rensi_iptv/navigation/start_gate.dart';
import 'package:rensi_iptv/redesign/home_redesign.dart';
import 'package:rensi_iptv/redesign/continue_watching_all_screen.dart';
import 'package:rensi_iptv/redesign/list_redesign.dart';
import 'package:rensi_iptv/redesign/live_redesign.dart';
import 'package:rensi_iptv/redesign/search_redesign.dart';
import 'package:rensi_iptv/screens/downloads_screen.dart';
import 'package:rensi_iptv/services/epg/epg_panel.dart';
import 'package:rensi_iptv/services/epg_service.dart';

class XtreamCodeHomeScreen extends StatelessWidget {
  final Playlist playlist;
  final int initialIndex;

  const XtreamCodeHomeScreen({
    super.key,
    required this.playlist,
    this.initialIndex = 0,
  });

  @override
  Widget build(BuildContext context) => HomeSlot(
        child: PlaylistAccessGate(
          playlist: playlist,
          builder: (_) => StartGate(
            playlist: playlist,
            initialIndex: initialIndex,
            builder: (context, plan) =>
                _XtreamHome(playlist: playlist, start: plan),
          ),
        ),
      );
}

class _XtreamHome extends StatefulWidget {
  const _XtreamHome({required this.playlist, required this.start});
  final Playlist playlist;
  final StartPlan start;

  @override
  State<_XtreamHome> createState() => _XtreamCodeHomeScreenState();
}

class _XtreamCodeHomeScreenState extends State<_XtreamHome>
    with WidgetsBindingObserver {
  late XtreamCodeHomeController _controller;

  late EpgService _epgService;

  /// Continue-watching, loaded here because the home screen is the only place
  /// that shows it. The rail has existed since the redesign landed and has
  /// never once appeared: `continueWatching` defaulted to an empty list and no
  /// caller ever passed anything, so the feature shipped inert.
  final WatchHistoryController _history = WatchHistoryController();
  StreamSubscription<dynamic>? _historyChangedSub;

  /// Con un reproductor encima no se recarga: se hace al volver (ver la clase).
  late final HistoryReloadGate _historyGate = HistoryReloadGate(() {
    if (mounted) _history.loadWatchHistory();
  });

  final GlobalKey<HomeShellState> _shellKey = GlobalKey<HomeShellState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initializeController();
    // El resto de la primera sincronización llega con el Inicio ya abierto.
    CatalogSync.instance.addListener(_onCatalogReady);
    // Refrescar "Continuar viendo" en cuanto se guarda historial (ver algo local
    // o castear a la TV), sin depender de cambiar de pestaña.
    _historyChangedSub = EventBus()
        .on<dynamic>('history_changed')
        .listen((_) => mounted ? _historyGate.changed() : null);
    // Also check on first mount: a cold start into a stale last-playlist should
    // freshen too, not only an app resume.
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _firstRefresh());
    // Android TV: publish the home-screen rows for this playlist and open the
    // card that launched the app, if any (no-op elsewhere).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final loc = context.loc;
      TvHomeService.instance.rowTitle = (row) => switch (row) {
            TvHomeRow.movies => loc.tv_home_row_movies,
            TvHomeRow.series => loc.tv_home_row_series,
            TvHomeRow.live => loc.tv_home_row_live,
          };
      TvHomeService.instance.onHomeReady(this);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_maybeBackgroundRefresh());
    }
  }

  /// Sin nada guardado, «actualizar solo a mano» o estar sin wifi no son motivo
  /// para dar la lista por vacía: se pide una vez, como al añadirla.
  Future<void> _firstRefresh() async {
    final controller = _controller;
    await controller.storedRead;
    if (!mounted) return;
    try {
      if (controller.isStoredEmpty &&
          !PlayerState.isPlayerActive &&
          !CatalogSync.instance.isRunning(widget.playlist.id)) {
        await controller.refreshInBackground();
      } else {
        await _maybeBackgroundRefresh();
      }
    } finally {
      controller.settleEmpty();
    }
  }

  /// Quietly refresh the active playlist's catalogue if it's stale. Guards keep
  /// it invisible and cheap: skip while watching (PiP resume included), while a
  /// refresh is already running, when fresh, and — on mobile — off Wi-Fi.
  Future<void> _maybeBackgroundRefresh() async {
    if (!mounted) return;
    final playlist = AppState.currentPlaylist;
    if (playlist == null || playlist.type != PlaylistType.xtream) return;
    if (PlayerState.isPlayerActive) return;
    if (_controller.isRefreshing) return;
    if (CatalogSync.instance.isRunning(playlist.id)) return;
    final hours = await UserPreferences.getSourcesRefreshHours();
    if (hours <= 0) return; // solo a mano
    final last = await UserPreferences.getLastSync(playlist.id);
    if (last != null &&
        DateTime.now().difference(last) < Duration(hours: hours)) {
      return;
    }
    // A TV is wired/plugged; a phone on cellular should not spend data silently.
    if (!ResponsiveHelper.isTelevisionDevice) {
      try {
        final conn = await Connectivity().checkConnectivity();
        final onUnmetered = conn.contains(ConnectivityResult.wifi) ||
            conn.contains(ConnectivityResult.ethernet);
        if (!onUnmetered) return;
      } catch (_) {
        // Can't tell the connection type → err on the side of not spending data.
        return;
      }
    }
    if (!mounted) return;
    await _controller.refreshInBackground();
  }

  Future<void> _onCatalogReady(String playlistId) async {
    if (mounted && playlistId == widget.playlist.id) {
      await _controller.reloadCatalogue();
    }
  }

  void _onHistoryChanged() {
    if (mounted) setState(() {});
  }

  /// Reloads continue-watching whenever Inicio comes back to the front.
  ///
  /// "Clear all history" runs in Ajustes, a section away from this rail, and
  /// never tells it. Without this the viewer wipes their history, returns to
  /// Inicio, sees the same cards, and every one of them fails silently on tap
  /// because its row is gone.
  void _onSectionChanged(AppSection section) {
    if (section == AppSection.home) _history.loadWatchHistory();
  }

  @override
  void dispose() {
    TvHomeService.instance.onHomeGone(this);
    WidgetsBinding.instance.removeObserver(this);
    CatalogSync.instance.removeListener(_onCatalogReady);
    _historyChangedSub?.cancel();
    _historyGate.dispose();
    _history.removeListener(_onHistoryChanged);
    _history.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _initializeController() {
    AppState.currentPlaylist = widget.playlist;
    final repository = IptvRepository(
      ApiConfig(
        baseUrl: widget.playlist.url ?? '',
        username: widget.playlist.username ?? '',
        password: widget.playlist.password ?? '',
      ),
      widget.playlist.id,
    );
    AppState.xtreamCodeRepository = repository;
    // One service per playlist, and rebuilt here so switching playlists cannot
    // serve the previous panel's schedule: stream ids are only unique within a
    // provider, so a shared cache would show the wrong programme.
    // Rebuilt per playlist AND explicitly emptied: stream ids are only unique
    // within a provider, so carrying entries across would show one panel's
    // schedule on another's channels. A test asserted this guarantee while
    // production never exercised it.
    _epgService = EpgPanel.of(widget.playlist)?.service ??
        (EpgService(repository.getShortEpg)..invalidate());
    // After the playlist is in AppState: the controller reads it to scope the
    // query, and reading it earlier returns the previous playlist's history.
    // The load is async and the rail is built from a plain getter, so without
    // a listener the home paints once with an empty list and never again.
    _history.addListener(_onHistoryChanged);
    _history.loadWatchHistory();
    _controller = XtreamCodeHomeController(false);
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider.value(
      value: _controller,
      child: Consumer<XtreamCodeHomeController>(
        builder: (context, controller, child) =>
            _buildMainContent(context, controller),
      ),
    );
  }

  Widget _buildMainContent(
    BuildContext context,
    XtreamCodeHomeController controller,
  ) {
    if (controller.isLoading) {
      return _buildLoadingScreen(context);
    }
    // The controller computes ViewState.error on a catalogue-load failure, but
    // the UI only ever checked isLoading → an error fell through to the generic
    // empty home with no banner/retry. Surface it with a retry instead.
    if (controller.viewState == ViewState.error) {
      return Scaffold(
        body: SafeArea(
          child: PlaylistErrorState(
            error: context.loc.dat_content_failed,
            onRetry: controller.retry,
          ),
        ),
      );
    }
    return HomeShell(
      key: _shellKey,
      playlist: widget.playlist,
      sections: AppSection.values,
      initialSection: widget.start.section,
      onSectionChanged: _onSectionChanged,
      onSearch: _openSearch,
      onDownloads: _openDownloads,
      overlay: _RefreshLine(_controller),
      pageBuilder: (context, section) => _buildPage(section, controller),
    );
  }

  Widget _buildLoadingScreen(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(context.loc.loading_playlists),
          ],
        ),
      ),
    );
  }

  void _openSearch() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SearchRedesign(
          onOpen: (it) => navigateByContentType(context, it),
        ),
      ),
    );
  }

  void _openDownloads() => Navigator.push(context,
      MaterialPageRoute<void>(builder: (_) => const DownloadsScreen()));

  Widget _buildPage(AppSection section, XtreamCodeHomeController controller) {
    switch (section) {
      case AppSection.home:
        return RedesignHome(
          key: ValueKey('inicio_${widget.playlist.id}'),
          movieCategories: controller.movieCategories,
          seriesCategories: controller.seriesCategories,
          onOpen: (it) => navigateByContentType(context, it),
          onPlay: (it) => playByContentType(context, it),
          onSearch: _openSearch,
          onSeeAll: _navigateToCategoryDetail,
          onSeeAllContinue: _navigateToContinueAll,
          loading: controller.isPending || controller.isFilling,
          failed: controller.hasFailed,
          onRetry: controller.refreshInBackground,
          continueWatching:
              collapseSeriesByLatest(resumableFrom(_history.continueWatching)),
          onResume: _resume,
          onRemove: (h) => _history.removeHistory(h),
        );
      case AppSection.movies:
      case AppSection.series:
        return CatalogSection(section: section);
      case AppSection.live:
        return LiveRedesign(
          playlist: widget.playlist,
          onPlay: (it) => navigateByContentType(context, it),
          playLastChannel: widget.start.playLastChannel,
          // Xtream only: M3U playlists have no panel to ask for a schedule, and
          // their item ids are not stream ids.
          epgService: _epgService,
        );
      case AppSection.myList:
        return ListRedesign(
          onOpen: (it) => navigateByContentType(context, it),
          onBrowse: () => _shellKey.currentState?.goTo(AppSection.movies),
        );
      case AppSection.settings:
        return XtreamCodePlaylistSettingsScreen(playlist: widget.playlist);
    }
  }

  /// Reanuda una entrada de «Seguir viendo». Recarga al volver: el usuario
  /// acaba de mover la posición, y un carril con el progreso viejo —o con un
  /// título que ya terminó— es peor que ninguno.
  Future<void> _resume(WatchHistory h) async {
    final started = await _history.playContent(context, h);
    if (!mounted) return;
    if (!started) {
      // La acción va aquí a propósito: éste es el momento exacto en que el
      // usuario descubre que la entrada está muerta. Retirarla automáticamente
      // sería peor — un refresh del catálogo a medias haría desaparecer
      // historial válido.
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.loc.resume_failed),
          action: SnackBarAction(
            label: context.loc.remove,
            onPressed: () => _history.removeHistory(h),
          ),
        ),
      );
    }
    await _history.loadWatchHistory();
  }

  Future<void> _navigateToCategoryDetail(CategoryViewModel category) async {
    // Parental gate: a locked category asks for the PIN before opening.
    if (!await parentalAllowsCategory(context, category.category.categoryId)) {
      return;
    }
    if (!mounted) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (context) => CategoryDetailScreen(category: category),
      ),
    );
  }

  /// Opens the "Seguir viendo → Ver todo" grid.
  void _navigateToContinueAll() {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ContinueWatchingAllScreen(
          listenable: _history,
          itemsBuilder: () =>
              collapseSeriesByLatest(resumableFrom(_history.continueWatching)),
          onResume: _resume,
          onRemove: _history.removeHistory,
        ),
      ),
    );
  }
}

/// A hair-thin, low-contrast line that appears at the top of the shell ONLY if
/// a background refresh is still running after ~3s — routine fast refreshes stay
/// completely invisible (how Netflix/Plex/Google TV behave). Deliberately NOT
/// the accent colour (which already means content progress and TV focus), and
/// never shown on a TV, where a 3 m hairline is both imperceptible and misplaced.
class _RefreshLine extends StatefulWidget {
  const _RefreshLine(this.controller);
  final XtreamCodeHomeController controller;

  @override
  State<_RefreshLine> createState() => _RefreshLineState();
}

class _RefreshLineState extends State<_RefreshLine> {
  Timer? _delay;
  bool _show = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChange);
  }

  @override
  void dispose() {
    _delay?.cancel();
    widget.controller.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (widget.controller.isRefreshing) {
      _delay ??= Timer(const Duration(seconds: 3), () {
        if (mounted && widget.controller.isRefreshing) {
          setState(() => _show = true);
        }
      });
    } else {
      _delay?.cancel();
      _delay = null;
      if (_show && mounted) setState(() => _show = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_show || ResponsiveHelper.isTelevisionDevice) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    return LinearProgressIndicator(
      minHeight: 2.5,
      backgroundColor: Colors.transparent,
      valueColor:
          AlwaysStoppedAnimation(scheme.onSurface.withValues(alpha: 0.35)),
    );
  }
}

