import 'package:rensi_iptv/controllers/catalog_load.dart';
import 'package:flutter/foundation.dart' hide Category;
import 'package:rensi_iptv/models/api_response.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/models/progress_step.dart';
import 'package:rensi_iptv/models/series.dart';
import 'package:rensi_iptv/repositories/iptv_repository.dart';
import 'package:rensi_iptv/services/backup/source_references.dart';

import '../models/category_type.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';

class IptvController extends ChangeNotifier implements CatalogLoad {
  final IptvRepository _repository;
  bool refreshAll = false;

  IptvController(this._repository, this.refreshAll);

  // State
  ApiResponse? _userInfo;
  List<Category>? _liveCategories;
  List<Category>? _vodCategories;
  List<Category>? _seriesCategories;
  List<LiveStream>? _liveChannels;
  List<VodStream>? _movies;
  List<SeriesStream>? _series;

  bool _isLoading = false;
  String? _errorMessage;
  String? _errorKey;
  ProgressStep _currentStep = ProgressStep.userInfo;

  // Getters
  ApiResponse? get userInfo => _userInfo;
  List<Category>? get liveCategories => _liveCategories;
  List<Category>? get vodCategories => _vodCategories;
  List<Category>? get seriesCategories => _seriesCategories;
  List<LiveStream>? get liveChannels => _liveChannels;
  List<VodStream>? get movies => _movies;
  List<SeriesStream>? get series => _series;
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

  Future<bool> loadUserInfo() async {
    try {
      _setCurrentStep(ProgressStep.userInfo);
      _setError(null);

      _userInfo = await _repository.getPlayerInfo(forceRefresh: refreshAll);

      if (_userInfo == null) {
        throw Exception('preparing_user_info_exception_1');
      }

      return true;
    } catch (e) {
      if (scrubCredentials(e).contains('preparing_user_info_exception_1')) {
        _setError(scrubCredentials(e), 'preparing_user_info_exception_1');
      } else {
        _setError('preparing_user_info_exception_2', 'preparing_user_info_exception_2');
      }
      return false;
    }
  }

  Future<bool> loadCategories() async {
    try {
      _setCurrentStep(ProgressStep.categories);

      final categoriesMap = await _repository.getAllCategories(forceRefresh: refreshAll);

      if (categoriesMap != null) {
        _liveCategories = categoriesMap[CategoryType.live] ?? [];
        _vodCategories = categoriesMap[CategoryType.vod] ?? [];
        _seriesCategories = categoriesMap[CategoryType.series] ?? [];

        notifyListeners();
        return true;
      }

      return false;
    } catch (e) {
      _setError('preparing_categories_exception', 'preparing_categories_exception');
      return false;
    }
  }

  Future<bool> loadCategoriesByType(CategoryType type) async {
    try {
      List<Category>? categories;

      switch (type) {
        case CategoryType.live:
          categories = await _repository.getLiveCategories(forceRefresh: refreshAll);
          if (categories != null) _liveCategories = categories;
          break;
        case CategoryType.vod:
          categories = await _repository.getVodCategories(forceRefresh: refreshAll);
          if (categories != null) _vodCategories = categories;
          break;
        case CategoryType.series:
          categories = await _repository.getSeriesCategories(forceRefresh: refreshAll);
          if (categories != null) _seriesCategories = categories;
          break;
      }

      notifyListeners();
      return categories != null;
    } catch (e) {
      _setError('preparing_categories_exception', 'preparing_categories_exception');
      return false;
    }
  }

  Future<bool> loadLiveChannels() async {
    try {
      _setCurrentStep(ProgressStep.liveChannels);
      _setError(null);

      _liveChannels = await _repository.getLiveChannelsFromApi();

      if (_liveChannels == null) {
        throw Exception('preparing_live_streams_exception_1');
      }

      _stored.add(ProgressStep.liveChannels);
      notifyListeners();
      return true;
    } catch (e) {
      if (scrubCredentials(e).contains('preparing_live_streams_exception_1')) {
        _setError(scrubCredentials(e), 'preparing_live_streams_exception_1');
      } else {
        _setError('preparing_live_streams_exception_2', 'preparing_live_streams_exception_2');
      }
      return false;
    }
  }

  Future<bool> loadMovies() async {
    try {
      _setCurrentStep(ProgressStep.movies);
      _setError(null);

      _movies = await _repository.getMoviesFromApi();

      if (_movies == null) {
        throw Exception('preparing_movies_exception_1');
      }

      _stored.add(ProgressStep.movies);
      notifyListeners();
      return true;
    } catch (e) {
      if (scrubCredentials(e).contains('preparing_movies_exception_1')) {
        _setError(scrubCredentials(e), 'preparing_movies_exception_1');
      } else {
        _setError('preparing_movies_exception_2', 'preparing_movies_exception_2');
      }
      return false;
    }
  }

  Future<bool> loadSeries() async {
    try {
      _setCurrentStep(ProgressStep.series);
      _setError(null);

      _series = await _repository.getSeriesFromApi();

      if (_series == null) {
        throw Exception('preparing_series_exception_1');
      }

      _stored.add(ProgressStep.series);
      notifyListeners();
      return true;
    } catch (e) {
      if (scrubCredentials(e).contains('preparing_series_exception_1')) {
        _setError(scrubCredentials(e), 'preparing_series_exception_1');
      } else {
        _setError('preparing_series_exception_2', 'preparing_series_exception_2');
      }
      return false;
    }
  }

  @override
  Future<bool> loadAllData() async {
    _setLoading(true);

    bool success = true;

    success &= await loadUserInfo();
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
    if (success) await SourceReferences.onCatalogue(_repository.playlistId);

    _setLoading(false);
    return success;
  }

  void retry() {
    _setError(null);
    _setCurrentStep(ProgressStep.userInfo);
    loadAllData();
  }

  void reset() {
    _userInfo = null;
    _liveCategories = null;
    _vodCategories = null;
    _seriesCategories = null;
    _liveChannels = null;
    _movies = null;
    _series = null;
    _isLoading = false;
    _errorMessage = null;
    _errorKey = null;
    _currentStep = ProgressStep.userInfo;
    notifyListeners();
  }
}