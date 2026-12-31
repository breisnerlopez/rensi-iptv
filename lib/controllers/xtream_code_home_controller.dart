import 'package:rensi_iptv/controllers/category_detail_controller.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/models/all_category_sentinel.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/category_view_model.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/series.dart';
import 'package:rensi_iptv/models/view_state.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/repositories/iptv_repository.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import '../repositories/user_preferences.dart';
import '../screens/xtream-codes/xtream_code_data_loader_screen.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';

class XtreamCodeHomeController extends ChangeNotifier {
  late PageController _pageController;
  final IptvRepository _repository = AppState.xtreamCodeRepository!;
  String? _errorMessage;
  String? _errorKey;
  ViewState _viewState = ViewState.idle;

  int _currentIndex = 0;

  // Background-refresh state. `_all` is captured so a refresh rebuilds the rails
  // the same way the initial load did. A background refresh is a multi-second
  // op that outlives the widget in some cases, so guard notifications on
  // `_disposed` (same pattern as WatchHistoryController).
  bool _all = false;
  bool _disposed = false;
  bool _isRefreshing = false;
  bool get isRefreshing => _isRefreshing;
  bool _refreshFailed = false;

  bool get _nothing =>
      _liveCategories.isEmpty &&
      _movieCategories.isEmpty &&
      _seriesCategories.isEmpty;

  /// Leído lo guardado, no había nada.
  bool get isStoredEmpty => _viewState == ViewState.success && _nothing;

  /// Ya se decidió si, sin nada guardado, había que preguntar al servidor.
  bool _asked = false;
  void settleEmpty() {
    if (_asked) return;
    _asked = true;
    notifyListeners();
  }

  /// Lo que haya guardado ya está leído.
  Future<void> get storedRead => _storedRead;
  Future<void> _storedRead = Future.value();

  /// Aún no se sabe si la lista tiene algo: no se ha leído lo guardado, o no
  /// había nada y falta preguntar al servidor o que conteste.
  bool get isPending =>
      _viewState == ViewState.idle || (_nothing && (_isRefreshing || !_asked));

  /// No hay nada guardado y la descarga ha fallado.
  bool get hasFailed => _refreshFailed && !_isRefreshing && _nothing;

  final List<CategoryViewModel> _liveCategories = [];
  final List<CategoryViewModel> _movieCategories = [];
  final List<CategoryViewModel> _seriesCategories = [];

  final Set<String> _hiddenMovieCategoryIds = {};
  final Set<String> _hiddenSeriesCategoryIds = {};
  final Set<String> _hiddenLiveCategoryIds = {};

  Set<String> get hiddenMovieCategoryIds => _hiddenMovieCategoryIds;
  Set<String> get hiddenSeriesCategoryIds => _hiddenSeriesCategoryIds;
  Set<String> get hiddenLiveCategoryIds => _hiddenLiveCategoryIds;

  void toggleMovieCategoryVisibility(String categoryId) {
    if (_hiddenMovieCategoryIds.contains(categoryId)) {
      _hiddenMovieCategoryIds.remove(categoryId);
    } else {
      _hiddenMovieCategoryIds.add(categoryId);
    }
    notifyListeners();
  }

  void toggleSeriesCategoryVisibility(String categoryId) {
    if (_hiddenSeriesCategoryIds.contains(categoryId)) {
      _hiddenSeriesCategoryIds.remove(categoryId);
    } else {
      _hiddenSeriesCategoryIds.add(categoryId);
    }
    notifyListeners();
  }

  Future<void> reloadHiddenCategoriesFromPrefs() async {
    final ids = (await UserPreferences.getHiddenCategories()).toSet();
    _hiddenLiveCategoryIds
      ..clear()
      ..addAll(ids);
    _hiddenMovieCategoryIds
      ..clear()
      ..addAll(ids);
    _hiddenSeriesCategoryIds
      ..clear()
      ..addAll(ids);
    notifyListeners();
  }

  Future<void> refreshCategoryVisibility() async {
    await reloadHiddenCategoriesFromPrefs();
  }

  List<CategoryViewModel> get visibleMovieCategories => _movieCategories
      .where((c) => !_hiddenMovieCategoryIds.contains(c.category.categoryId))
      .toList();

  List<CategoryViewModel> get visibleSeriesCategories => _seriesCategories
      .where((c) => !_hiddenSeriesCategoryIds.contains(c.category.categoryId))
      .toList();

  PageController get pageController => _pageController;

  int get currentIndex => _currentIndex;

  String? get errorMessage => _errorMessage;

  String? get errorKey => _errorKey;

  ViewState get viewState => _viewState;

  bool get isLoading => _viewState == ViewState.loading;

  List<CategoryViewModel>? get liveCategories => _liveCategories;

  List<CategoryViewModel> get movieCategories => _movieCategories;

  List<CategoryViewModel> get seriesCategories => _seriesCategories;

  XtreamCodeHomeController(
    bool all, {
    int initialIndex = 0,
    bool autoLoad = true,
  }) {
    _pageController = PageController();
    _all = all;
    _currentIndex = initialIndex.clamp(0, 4);
    if (autoLoad) {
      _storedRead = _loadCategories(all);
      reloadHiddenCategoriesFromPrefs();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _pageController.dispose();
    super.dispose();
  }

  // Swallow notifications after dispose: a background refresh's `_loadCategories`
  // can complete after the home screen is gone.
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  /// Refresh the catalogue quietly after a resume past the staleness threshold.
  /// Best-effort: on any fetch failure it keeps the existing data and does NOT
  /// advance lastSync, so the next resume retries. Reentrancy-guarded, and it
  /// bails if the active playlist changed underneath it.
  Future<void> refreshInBackground() async {
    if (_isRefreshing || _disposed) return;
    _isRefreshing = true;
    _refreshFailed = true; // hasta que llegue entero
    notifyListeners(); // set synchronously before the first await
    final pid = AppState.currentPlaylist?.id;
    try {
      if (pid == null) return;
      // The repo swallows its own errors and returns null, so a transient
      // panel 400 surfaces as null, not an exception — check each explicitly so
      // a partial refresh is never recorded as fresh. Spacing dodges the
      // burst-throttle.
      if (await _repository.getLiveChannelsFromApi() == null) return;
      await Future.delayed(const Duration(milliseconds: 1200));
      if (await _repository.getMoviesFromApi() == null) return;
      await Future.delayed(const Duration(milliseconds: 1200));
      if (await _repository.getSeriesFromApi() == null) return;
      if (_disposed || AppState.currentPlaylist?.id != pid) return;
      // All three landed: rebuild the rails from fresh data and stamp success.
      await _loadCategories(_all);
      _refreshFailed = false;
      await UserPreferences.setLastSync(pid, DateTime.now());
      // The DB catalogue rows just changed (rows added/removed for the SAME
      // playlist), which Explorar's id-set-keyed global cache can't detect on
      // its own — tell it to invalidate and reload so a deleted title stops
      // showing without an app restart.
      EventBus().emit('catalogue_changed', null);
    } catch (_) {
      // Silent: keep the old, perfectly usable data.
    } finally {
      _isRefreshing = false;
      notifyListeners();
    }
  }

  /// Test hook: re-run the same catalogue build that `refreshInBackground`
  /// invokes, without the network fetches. Lets a unit test prove the rails are
  /// rebuilt (not appended) on a second load. Not for production use.
  @visibleForTesting
  Future<void> debugReloadCategories() => _loadCategories(_all);

  /// Rehace las filas con lo que haya en la base de datos, sin pantalla de
  /// carga ni red: el Inicio no se mueve de donde está.
  Future<void> reloadCatalogue() async {
    if (!_disposed) await _loadCategories(_all);
  }

  /// Retry after a load failure: shows the loading screen (isLoading was dead
  /// before — _viewState was never set to loading), then re-runs the catalogue
  /// load, which ends in success or error.
  Future<void> retry() async {
    _setViewState(ViewState.loading);
    await _loadCategories(_all);
    await reloadHiddenCategoriesFromPrefs();
  }

  void onNavigationTap(int index) {
    _currentIndex = index;
    notifyListeners();

    if (_pageController.hasClients) {
      _pageController.animateToPage(
        index,
        duration: Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    }
  }

  void onPageChanged(int index) {
    _currentIndex = index;
    notifyListeners();
  }

  void _setViewState(ViewState state) {
    _viewState = state;
    if (state != ViewState.error) {
      _errorMessage = null;
      _errorKey = null;
    }
    notifyListeners();
  }

  int _loadTurn = 0;

  /// La primera lectura está enseñando filas y faltan más: lo que vaya debajo
  /// de ellas espera, o se movería bajo el foco.
  bool get isFilling => _filling;
  bool _filling = false;

  /// Mientras se lee por primera vez, cada cuánto se enseña lo que ya hay: cada
  /// aviso rehace el Inicio entero.
  static const _publishEvery = Duration(milliseconds: 400);

  /// Con estas filas ya está llena la pantalla.
  static const _firstRows = 3;

  Future<void> _loadCategories(bool all) async {
    final turn = ++_loadTurn;
    bool stale() => _disposed || turn != _loadTurn;
    // Con el Inicio ya puesto se cambia todo de una vez: un fallo a medias deja
    // lo que había, y una fila no puede desaparecer y volver. La primera lectura
    // enseña las filas según llegan, siempre por debajo de las anteriores.
    final firstTime = _nothing;
    if (firstTime) _filling = true;
    try {
      final hidden = all
          ? const <String>{}
          : (await UserPreferences.getHiddenCategories()).toSet();
      final tmpLive = <CategoryViewModel>[];
      final tmpMovie = <CategoryViewModel>[];
      final tmpSeries = <CategoryViewModel>[];

      void publish() {
        _liveCategories
          ..clear()
          ..addAll(tmpLive);
        _movieCategories
          ..clear()
          ..addAll(tmpMovie);
        _seriesCategories
          ..clear()
          ..addAll(tmpSeries);
      }

      final sincePublish = Stopwatch()..start();
      var published = 0;
      void rowReady() {
        if (!firstTime || stale()) return;
        final rows = tmpMovie.length + tmpSeries.length;
        if (published < _firstRows
            ? rows < _firstRows
            : sincePublish.elapsed < _publishEvery) {
          return;
        }
        publish();
        published = rows;
        sincePublish.reset();
        notifyListeners();
      }

      // Primero las dos filas de «todo», que en el Inicio van arriba.
      await _prependAllCategory(
        list: tmpMovie,
        type: CategoryType.vod,
        // A small SQL-limited, newest-first slice: a buffer well above the
        // 13-item preview cap so the empty-name filter can't starve it.
        previewLoader: () => _repository.getRecentMovies(limit: 24),
        toItem: _movieItem,
      );
      await _prependAllCategory(
        list: tmpSeries,
        type: CategoryType.series,
        previewLoader: () => _repository.getRecentSeries(limit: 24),
        toItem: _seriesItem,
      );
      rowReady();

      Future<void> rows<T>(
        List<CategoryViewModel> into,
        Future<List<Category>?> Function() categories,
        Future<List<T>?> Function(String categoryId) load,
        ContentItem Function(T) toItem,
      ) async {
        for (final category in await categories() ?? const <Category>[]) {
          if (stale()) return;
          if (hidden.contains(category.categoryId)) continue;
          final items = await load(category.categoryId);
          if (items == null || items.isEmpty) continue;
          into.add(CategoryViewModel(
            category: category,
            contentItems: items.map(toItem).toList(),
          ));
          rowReady();
        }
      }

      await rows(tmpMovie, _repository.getVodCategories,
          (id) => _repository.getMovies(categoryId: id, top: 13), _movieItem);
      await rows(tmpSeries, _repository.getSeriesCategories,
          (id) => _repository.getSeries(categoryId: id, top: 13), _seriesItem);
      // Los canales, al final: ninguna fila del Inicio es de canales.
      await rows(
          tmpLive,
          _repository.getLiveCategories,
          (id) =>
              _repository.getLiveChannelsByCategoryId(categoryId: id, top: 13),
          (LiveStream x) => ContentItem(
                x.streamId,
                x.name,
                x.streamIcon,
                ContentType.liveStream,
                liveStream: x,
              ));

      if (stale()) return;
      publish();
      _filling = false;
      // Success: clears any prior error and drops the loading state a retry set.
      _setViewState(ViewState.success);
    } catch (e, st) {
      if (stale()) return;
      _filling = false;
      debugPrint(scrubCredentials(st));
      _errorMessage = scrubCredentials(e);
      _errorKey = 'preparing_categories_exception';
      _setViewState(ViewState.error);
    }
  }

  static ContentItem _movieItem(VodStream x) => ContentItem(
        x.streamId,
        x.name,
        x.streamIcon,
        ContentType.vod,
        containerExtension: x.containerExtension,
        vodStream: x,
      );

  static ContentItem _seriesItem(SeriesStream x) => ContentItem(
        x.seriesId,
        x.name,
        x.cover ?? '',
        ContentType.series,
        seriesStream: x,
      );

  /// Predicate used to weed out garbage rows that some Xtream providers
  /// ship with empty or whitespace-only titles. Exposed at module scope
  /// so [ContentService] can apply the same filter on the detail view
  /// for the "View all" pseudo-category.
  static bool _hasUsableName(ContentItem item) => item.name.trim().isNotEmpty;

  refreshAllData(BuildContext context) {
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (context) => XtreamCodeDataLoaderScreen(
          playlist: AppState.currentPlaylist!,
          refreshAll: true,
        ),
      ),
    );
  }

  /// Builds a synthetic "View all" CategoryViewModel and inserts it at the
  /// top of [list]. The preview row shows the most recent items returned by
  /// [previewLoader]; the destination, when the user taps See all, is the
  /// existing CategoryDetailScreen — ContentService recognises the sentinel
  /// id and fetches every item of that type instead of querying a category.
  ///
  /// No-op when [previewLoader] returns null/empty so we don't render an
  /// empty "View all" row for playlists that lack the content type.
  Future<void> _prependAllCategory<T>({
    required List<CategoryViewModel> list,
    required CategoryType type,
    required Future<List<T>?> Function() previewLoader,
    required ContentItem Function(T) toItem,
  }) async {
    final preview = await previewLoader();
    if (preview == null || preview.isEmpty) return;

    // Build the full mapped list, drop junk entries, sort newest-first by
    // date-added, and keep the first 13 for the preview strip. The rail shows
    // take(12), so a 13th item is what makes contentItems.length > shown → the
    // "Ver todo" chevron appears (parity with real categories that load top:13).
    //
    // The repository ignores `top:` when called without a categoryId
    // (the SQL path returns every row for the playlist), so a catalogue
    // with thousands of items would flood the horizontal strip.
    //
    // Some providers also pollute the table with rows whose name is empty
    // (or whitespace) and no streamIcon — they'd render as blank cards.
    // Filter those out before slicing so the preview row always shows
    // real content.
    final mapped = preview.map(toItem).where(_hasUsableName).toList();
    mapped.sort((a, b) {
      final tsA = CategoryDetailController.dateAddedFor(a);
      final tsB = CategoryDetailController.dateAddedFor(b);
      return tsB.compareTo(tsA);
    });
    final previewItems = mapped.take(13).toList();
    // The SQL-limited preview buffer can be all junk-named rows; don't insert an
    // empty "View all" strip (the destination still aggregates the full type).
    if (previewItems.isEmpty) return;

    final playlistId = AppState.currentPlaylist?.id ?? '';
    final sentinel = Category(
      categoryId: kAllCategoryId,
      // The categoryName here is a placeholder — the UI replaces it with
      // the localised string when it detects the sentinel id.
      categoryName: '__ALL__',
      parentId: 0,
      playlistId: playlistId,
      type: type,
    );
    list.insert(
      0,
      CategoryViewModel(
        category: sentinel,
        contentItems: previewItems,
      ),
    );
  }
}
