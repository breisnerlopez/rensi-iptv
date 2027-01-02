import 'dart:async';

import 'package:drift/drift.dart' show BooleanExpressionOperators;
import 'package:rensi_iptv/screens/playlist_access_gate.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/tv_home_service.dart';
import 'package:rensi_iptv/controllers/history_reload_gate.dart';
import 'package:rensi_iptv/controllers/watch_history_controller.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/view_state.dart';
import 'package:rensi_iptv/widgets/playlist_states.dart';
import 'package:rensi_iptv/screens/m3u/m3u_playlist_settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/controllers/m3u_home_controller.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/category_view_model.dart';
import 'package:rensi_iptv/repositories/m3u_repository.dart';
import 'package:rensi_iptv/screens/category_detail_screen.dart';
import 'package:rensi_iptv/utils/navigate_by_content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/catalog_section.dart';
import 'package:rensi_iptv/navigation/home_shell.dart';
import 'package:rensi_iptv/navigation/home_slot.dart';
import 'package:rensi_iptv/navigation/resume_point.dart';
import 'package:rensi_iptv/navigation/start_gate.dart';
import 'package:rensi_iptv/redesign/home_redesign.dart';
import 'package:rensi_iptv/screens/m3u/series/m3u_series_screen.dart';
import 'package:rensi_iptv/redesign/continue_watching_all_screen.dart';
import 'package:rensi_iptv/redesign/live_redesign.dart';
import 'package:rensi_iptv/redesign/list_redesign.dart';
import 'package:rensi_iptv/redesign/search_redesign.dart';
import 'package:rensi_iptv/screens/downloads_screen.dart';

import '../../services/app_state.dart';
import '../../services/service_locator.dart';

class M3UHomeScreen extends StatelessWidget {
  final Playlist playlist;
  final int initialIndex;

  const M3UHomeScreen({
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
                _M3uHome(playlist: playlist, start: plan),
          ),
        ),
      );
}

class _M3uHome extends StatefulWidget {
  const _M3uHome({required this.playlist, required this.start});
  final Playlist playlist;
  final StartPlan start;

  @override
  State<_M3uHome> createState() => _M3UHomeScreenState();
}

class _M3UHomeScreenState extends State<_M3uHome> {
  late M3UHomeController _controller;

  /// Continue-watching. M3U playlists record history the same way Xtream ones
  /// do, so leaving the rail wired on only one of them would have made the
  /// feature depend on which kind of list you happened to add.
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
    _initializeController();
    _history.addListener(_onHistoryChanged);
    _history.loadWatchHistory();
    // Refrescar "Continuar viendo" al guardar historial (ver algo o castear).
    _historyChangedSub = EventBus()
        .on<dynamic>('history_changed')
        .listen((_) => mounted ? _historyGate.changed() : null);
    // Android TV: publishes this playlist on the home screen (no-op elsewhere).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) TvHomeService.instance.onHomeReady(this);
    });
  }


  void _onHistoryChanged() {
    if (mounted) setState(() {});
  }

  /// Reloads continue-watching whenever Inicio comes back to the front: "clear
  /// all history" runs in Ajustes and never tells this rail.
  void _onSectionChanged(AppSection section) {
    if (section == AppSection.home) _history.loadWatchHistory();
  }

  @override
  void dispose() {
    TvHomeService.instance.onHomeGone(this);
    _historyChangedSub?.cancel();
    _historyGate.dispose();
    _history.removeListener(_onHistoryChanged);
    _history.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _initializeController() {
    AppState.currentPlaylist = widget.playlist;
    AppState.m3uRepository = M3uRepository();
    _controller = M3UHomeController();
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider.value(
      value: _controller,
      child: Consumer<M3UHomeController>(
        builder: (context, controller, child) =>
            _buildMainContent(context, controller),
      ),
    );
  }

  Widget _buildMainContent(BuildContext context, M3UHomeController controller) {
    if (controller.isLoading) {
      return _buildLoadingScreen(context);
    }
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
      sections: _sections(controller),
      initialSection: widget.start.section,
      onSectionChanged: _onSectionChanged,
      onSearch: _openSearch,
      onDownloads: _openDownloads,
      pageBuilder: (context, section) => _buildPage(section, controller),
    );
  }

  /// Una lista M3U trae lo que trae: solo se ofrecen las secciones con algo
  /// dentro. Si está vacía del todo queda «TV en vivo», que explica por qué.
  List<AppSection> _sections(M3UHomeController controller) {
    final types = {for (final it in controller.m3uItems ?? const []) it.contentType};
    final movies = types.contains(ContentType.vod) ||
        (controller.vodCategories ?? const []).isNotEmpty;
    final series = types.contains(ContentType.series) ||
        (controller.seriesCategories ?? const []).isNotEmpty;
    final live = types.contains(ContentType.liveStream) ||
        (controller.liveCategories ?? const []).isNotEmpty;
    return [
      AppSection.home,
      if (movies) AppSection.movies,
      if (series) AppSection.series,
      if (live || (!movies && !series)) AppSection.live,
      AppSection.myList,
      AppSection.settings,
    ];
  }

  Widget _buildLoadingScreen(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(context.loc.loading_lists),
          ],
        ),
      ),
    );
  }

  void _openSearch() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SearchRedesign(
          onOpen: _open,
        ),
      ),
    );
  }

  void _openDownloads() => Navigator.push(context,
      MaterialPageRoute<void>(builder: (_) => const DownloadsScreen()));

  /// Una serie de M3U no lleva `m3uItem` (es la agrupación, no un archivo), y
  /// el abridor común lo da por hecho: se abre aquí su lista de episodios, con
  /// el mismo control parental.
  Future<void> _open(ContentItem item) async {
    if (item.contentType != ContentType.series || item.m3uItem != null) {
      return navigateByContentType(context, item);
    }
    final category = await _seriesCategoryOf(item);
    if (!mounted) return;
    if (!await parentalAllowsCategory(context, category) || !mounted) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => M3uSeriesScreen(contentItem: item)),
    );
  }

  Future<String?> _seriesCategoryOf(ContentItem item) async {
    final playlistId = AppState.currentPlaylist?.id;
    if (playlistId == null) return null;
    final db = getIt<AppDatabase>();
    final row = await (db.select(db.m3uSeries)
          ..where((s) =>
              s.playlistId.equals(playlistId) & s.seriesId.equals(item.id))
          ..limit(1))
        .getSingleOrNull();
    return row?.categoryId;
  }

  Widget _buildPage(AppSection section, M3UHomeController controller) {
    switch (section) {
      case AppSection.home:
        return RedesignHome(
          key: ValueKey('inicio_${widget.playlist.id}'),
          movieCategories: controller.vodCategories ?? const [],
          seriesCategories: controller.seriesCategories ?? const [],
          onOpen: _open,
          onPlay: (it) => it.contentType == ContentType.series
              ? _open(it)
              : playByContentType(context, it),
          onSearch: _openSearch,
          onSeeAll: _navigateToCategoryDetail,
          onSeeAllContinue: _navigateToContinueAll,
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
        );
      case AppSection.myList:
        return ListRedesign(
          onOpen: _open,
          onBrowse: () => _shellKey.currentState?.goTo(
            _sections(controller).firstWhere((s) => s != AppSection.home),
          ),
        );
      case AppSection.settings:
        return M3uPlaylistSettingsScreen(playlist: widget.playlist);
    }
  }

  /// Ver la nota de `_resume` en xtream_code_home_screen.dart: retirar una
  /// entrada muerta se ofrece, no se hace sola.
  Future<void> _resume(WatchHistory h) async {
    final started = await _history.playContent(context, h);
    if (!mounted) return;
    if (!started) {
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
