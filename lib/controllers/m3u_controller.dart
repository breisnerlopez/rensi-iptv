import 'package:rensi_iptv/controllers/catalog_load.dart';
import 'package:rensi_iptv/services/backup/source_references.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/database/database.dart'
    hide M3uEpisodes, M3uSeries;
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/progress_step.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/m3u_parser.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart' hide Category;
import 'package:uuid/uuid.dart';
import '../models/category_with_content_type.dart';
import '../models/m3u_series.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';

class M3uController extends ChangeNotifier implements CatalogLoad {
  final String playlistId;
  final List<M3uItem> m3uItems;
  final AppDatabase appDatabase = getIt<AppDatabase>();
  bool refreshAll = false;
  final uuid = Uuid();

  M3uController({
    required this.playlistId,
    required this.m3uItems,
    this.refreshAll = false,
  });

  // State
  List<M3uItem>? _allChannels;
  Map<CategoryWithContentType, List<M3uItem>>? _groupedChannels;
  List<M3uItem>? _liveChannels;
  List<M3uItem>? _movies;
  List<M3uItem>? _series;
  List<Category>? _categories;
  Map<(CategoryType, String), String> _knownCategoryIds = const {};

  bool _isLoading = false;
  String? _errorMessage;
  String? _errorKey;
  ProgressStep _currentStep = ProgressStep.userInfo;

  // Getters
  List<M3uItem>? get allChannels => _allChannels;

  Map<CategoryWithContentType, List<M3uItem>>? get groupedChannels =>
      _groupedChannels;

  List<M3uItem>? get liveChannels => _liveChannels;

  List<M3uItem>? get movies => _movies;

  List<M3uItem>? get series => _series;

  List<Category>? get categories => _categories;

  bool get isLoading => _isLoading;

  @override
  String? get errorMessage => _errorMessage;

  @override
  String? get errorKey => _errorKey;

  @override
  ProgressStep get currentStep => _currentStep;

  @override
  int? countOf(ProgressStep step) => switch (step) {
        ProgressStep.liveChannels => _stored.contains(step) ? _liveChannels?.length : null,
        ProgressStep.movies => _stored.contains(step) ? _movies?.length : null,
        ProgressStep.series => _stored.contains(step) ? _series?.length : null,
        _ => null,
      };

  /// Pasos cuyos títulos ya están en la base de datos.
  final Set<ProgressStep> _stored = {};
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  // La descarga puede terminar después de cerrarse su pantalla.
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  void _setLoading(bool loading) {
    _isLoading = loading;
    notifyListeners();
  }

  void _setError(String? error, [String? errorKey]) {
    _errorMessage = error;
    _errorKey = errorKey;
    notifyListeners();
  }

  void _setCurrentStep(ProgressStep step) {
    _currentStep = step;
    notifyListeners();
  }

  Future<bool> loadM3uData() async {
    try {
      _setCurrentStep(ProgressStep.userInfo);
      _setError(null);

      if (m3uItems.isEmpty) {
        throw Exception('preparing_m3u_exception_empty');
      }

      _allChannels = m3uItems;
      // Todo: Save db
      return true;
    } catch (e) {
      if (scrubCredentials(e).contains('preparing_m3u_exception_no_source')) {
        _setError(scrubCredentials(e), 'preparing_m3u_exception_no_source');
      } else if (scrubCredentials(e).contains('preparing_m3u_exception_empty')) {
        _setError(scrubCredentials(e), 'preparing_m3u_exception_empty');
      } else {
        _setError(
          'preparing_m3u_exception_parse',
          'preparing_m3u_exception_parse',
        );
      }
      return false;
    }
  }

  Future<bool> loadCategories() async {
    try {
      _setCurrentStep(ProgressStep.categories);

      if (_allChannels == null) return false;
      _groupedChannels = _groupChannels(_allChannels!);
      // Same id after a refresh: hidden and PIN-locked categories are kept by
      // id, and used to come back visible and unlocked.
      final known = await appDatabase.getAllCategoriesByPlaylist(playlistId);
      _knownCategoryIds = await _mergeCategories([
        for (final list in known.values) ...list,
      ]);

      _categories = [
        ..._generateCategories(
          contentType: ContentType.liveStream,
          categoryType: CategoryType.live,
          playlistId: playlistId,
        ),
        ..._generateCategories(
          contentType: ContentType.vod,
          categoryType: CategoryType.vod,
          playlistId: playlistId,
        ),
        ..._generateCategories(
          contentType: ContentType.series,
          categoryType: CategoryType.series,
          playlistId: playlistId,
        ),
      ];

      await appDatabase.transaction(() async {
        await appDatabase.deleteAllCategoriesByPlaylist(playlistId);
        await appDatabase.insertCategories(_categories!);
      });

      notifyListeners();
      return true;
    } catch (e) {
      _setError(
        'preparing_categories_exception',
        'preparing_categories_exception',
      );
      return false;
    }
  }

  /// The id to keep of each category. Older versions added all of them again in
  /// every refresh, so there may be several: what was hidden or locked under
  /// any of them stays so.
  Future<Map<(CategoryType, String), String>> _mergeCategories(
    List<Category> stored,
  ) async {
    final ids = <(CategoryType, String), List<String>>{};
    for (final c in stored) {
      (ids[(c.type, c.categoryName)] ??= []).add(c.categoryId);
    }
    for (final list in ids.values) {
      list.sort();
    }
    Future<void> carry(
      Future<List<String>> Function() read,
      Future<void> Function(List<String>) write,
    ) async {
      final marked = (await read()).toSet();
      final more = {
        for (final list in ids.values)
          if (list.any(marked.contains)) list.first,
      }.difference(marked);
      if (more.isNotEmpty) await write([...marked, ...more]);
    }

    await carry(
      UserPreferences.getHiddenCategories,
      UserPreferences.setHiddenCategories,
    );
    await carry(
      UserPreferences.getLockedCategories,
      UserPreferences.setLockedCategories,
    );
    return ids.map((key, list) => MapEntry(key, list.first));
  }

  List<Category> _generateCategories({
    required ContentType contentType,
    required CategoryType categoryType,
    required String playlistId,
  }) {
    return _groupedChannels!.keys
        .where((x) => x.contentType == contentType)
        .map(
          (x) => Category(
            categoryId: _knownCategoryIds[(categoryType, x.categoryName)] ??
                uuid.v4(),
            categoryName: x.categoryName,
            type: categoryType,
            parentId: 0,
            playlistId: playlistId,
          ),
        )
        .toList();
  }

  Future<bool> loadLiveChannels() async {
    try {
      _setCurrentStep(ProgressStep.liveChannels);
      _setError(null);

      if (_allChannels == null) return false;

      _liveChannels = _allChannels!
          .where((item) => item.contentType == ContentType.liveStream)
          .map((x) {
            x.categoryId = findCategoryId(x.groupTitle, CategoryType.live);
            return x;
          })
          .toList();

      await appDatabase.insertM3uItems(_liveChannels!);

      _stored.add(ProgressStep.liveChannels);
      notifyListeners();
      return true;
    } catch (e) {
      _setError(
        'preparing_live_streams_exception_2',
        'preparing_live_streams_exception_2',
      );
      return false;
    }
  }

  Future<bool> loadMovies() async {
    try {
      _setCurrentStep(ProgressStep.movies);
      _setError(null);

      if (_allChannels == null) return false;

      _movies = _allChannels!
          .where((item) => item.contentType == ContentType.vod)
          .map((x) {
            x.categoryId = findCategoryId(x.groupTitle, CategoryType.vod);
            return x;
          })
          .toList();

      await appDatabase.insertM3uItems(_movies!);

      _stored.add(ProgressStep.movies);
      notifyListeners();
      return true;
    } catch (e) {
      _setError('preparing_movies_exception_2', 'preparing_movies_exception_2');
      return false;
    }
  }

  Future<bool> loadSeries() async {
    try {
      _setCurrentStep(ProgressStep.series);
      _setError(null);

      if (_allChannels == null) return false;

      _series = _allChannels!
          .where((item) => item.contentType == ContentType.series)
          .map((x) {
            x.categoryId = findCategoryId(x.groupTitle, CategoryType.series);
            return x;
          })
          .toList();

      await appDatabase.insertM3uItems(_series!);

      var m3uTempSeries = _series!
          .map((x) {
            return SeriesParser.parse(x);
          })
          .where((item) => item != null)
          .cast<M3uTempSeries>()
          .toList();

      if (m3uTempSeries.isNotEmpty) {
        var grouped = groupByName(m3uTempSeries);
        // A refresh used to add every show again under a new id, next to the
        // old one: listed twice, and favourites and history left behind.
        final merge = await appDatabase.planM3uSeriesMerge(playlistId);
        final known = merge.kept;
        var m3uSeries = convertToSeriesStreams(playlistId, grouped, known);
        final idOf = {for (final s in m3uSeries) s.name: s.seriesId};
        var m3uEpisodes = m3uTempSeries.map((x) {
          return M3uEpisode(
            playlistId: playlistId,
            seriesId: idOf[x.name]!,
            seasonNumber: x.seasonNumber,
            episodeNumber: x.episodeNumber,
            name: x.m3uItem.name ?? x.m3uItem.tvgName ?? x.name,
            url: x.m3uItem.url,
            cover: x.m3uItem.tvgLogo,
          );
        }).toList();

        await appDatabase.transaction(() async {
          await appDatabase.deleteM3uSeriesByPlaylistId(playlistId);
          await appDatabase.deleteM3uEpisodesByPlaylistId(playlistId);
          await appDatabase.insertM3uSeries(
            m3uSeries.map((x) => x.toCompanion()).toList(),
          );
          await appDatabase.insertM3uEpisodes(
            m3uEpisodes.map((x) => x.toCompanion()).toList(),
          );
          await appDatabase.moveM3uSeriesReferences(playlistId, merge.moved);
        });
      }

      _stored.add(ProgressStep.series);
      notifyListeners();
      return true;
    } catch (e) {
      _setError('preparing_series_exception_2', 'preparing_series_exception_2');
      return false;
    }
  }

  @override
  Future<bool> loadAllData() async {
    _setLoading(true);

    bool success = true;

    success &= await loadM3uData();
    if (!success) {
      _setLoading(false);
      return false;
    }

    success &= await loadCategories();
    if (!success) {
      _setLoading(false);
      return false;
    }

    success &= await loadLiveChannels();
    if (!success) {
      _setLoading(false);
      return false;
    }

    success &= await loadMovies();
    if (!success) {
      _setLoading(false);
      return false;
    }

    success &= await loadSeries();
    if (success) await SourceReferences.onCatalogue(playlistId);

    _setLoading(false);
    // Como en Xtream: catálogo, filas de la TV e índice de búsqueda se ponen al
    // día sin esperar a que alguien abra su pantalla.
    if (success) EventBus().emit('catalogue_changed', null);
    return success;
  }

  Map<CategoryWithContentType, List<M3uItem>> _groupChannels(
    List<M3uItem> channels,
  ) {
    final grouped = <CategoryWithContentType, List<M3uItem>>{};

    for (final channel in channels.where(
      (x) => x.groupTitle != null && x.groupTitle!.isNotEmpty,
    )) {
      final group = channel.groupTitle ?? 'not_categorized';
      final contentType = channel.contentType;

      final categoryWithContentType = CategoryWithContentType(
        categoryName: group,
        contentType: contentType,
      );

      grouped.putIfAbsent(categoryWithContentType, () => []).add(channel);
    }

    final sortedKeys = grouped.keys.toList()
      ..sort((a, b) {
        final groupComparison = a.categoryName.compareTo(b.categoryName);
        if (groupComparison != 0) return groupComparison;
        return a.contentType.index.compareTo(b.contentType.index);
      });

    final sortedGrouped = <CategoryWithContentType, List<M3uItem>>{};
    for (final key in sortedKeys) {
      sortedGrouped[key] = grouped[key]!;
    }

    return sortedGrouped;
  }

  // Kategori bazlı filtreleme metodları
  List<M3uItem> getChannelsByGroup(String groupTitle) {
    return _groupedChannels?[groupTitle] ?? [];
  }

  List<M3uItem> getChannelsByContentType(ContentType contentType) {
    return _allChannels
            ?.where((item) => item.contentType == contentType)
            .toList() ??
        [];
  }

  void retry() {
    _setError(null);
    _setCurrentStep(ProgressStep.userInfo);
    loadAllData();
  }

  void reset() {
    _allChannels = null;
    _groupedChannels = null;
    _liveChannels = null;
    _movies = null;
    _series = null;
    _categories = null;
    _isLoading = false;
    _errorMessage = null;
    _errorKey = null;
    _currentStep = ProgressStep.userInfo;
    notifyListeners();
  }

  String? findCategoryId(String? groupTitle, CategoryType categoryType) {
    if (groupTitle == null) return null;
    final category = categories?.firstWhereOrNull(
      (x) => x.categoryName == groupTitle && x.type == categoryType,
    );
    return category?.categoryId;
  }

  Map<String, List<M3uTempSeries>> groupByName(List<M3uTempSeries> list) {
    var map = <String, List<M3uTempSeries>>{};
    for (var series in list) {
      if (!map.containsKey(series.name)) {
        map[series.name] = [];
      }
      map[series.name]!.add(series);
    }
    return map;
  }

  List<M3uSerie> convertToSeriesStreams(
    String playlistId,
    Map<String, List<M3uTempSeries>> grouped, [
    Map<String, String> knownIds = const {},
  ]) {
    List<M3uSerie> result = [];

    grouped.forEach((name, episodes) {
      final first = episodes.first;

      result.add(
        M3uSerie(
          playlistId: playlistId,
          categoryId: first.m3uItem.categoryId,
          name: name,
          seriesId: knownIds[name] ?? uuid.v4(),
        ),
      );
    });

    return result;
  }
}
