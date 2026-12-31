import 'package:drift/drift.dart' as drift;
import 'package:flutter/foundation.dart' hide Category;
import 'package:http/http.dart' as http;
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/api_configuration_model.dart';
import 'package:rensi_iptv/models/epg_entry.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';
import 'package:rensi_iptv/models/api_response.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/series_response.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/models/series.dart';
import 'package:rensi_iptv/utils/type_convertions.dart';
import 'package:rensi_iptv/utils/xtream_json.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/category_type.dart';
import '../services/catalogue_notice.dart';
import '../services/service_locator.dart';
import '../services/http_service.dart';

class IptvRepository {
  final ApiConfig _config;
  final String _playlistId;
  final _database = getIt<AppDatabase>();

  IptvRepository(this._config, this._playlistId);

  String get playlistId => _playlistId;

  // Single shared implementation — a second copy here would drift out of sync
  // with the structural masking in credential_scrubber.dart.
  String _scrub(Object error) => scrubCredentials(
        error,
        username: _config.username,
        password: _config.password,
      );


  void _logError(String tag, Object error) {
    debugPrint('[IPTV] $tag: ${_scrub(error)}');
  }

  Future<http.Response> _makeRequest(
    String endpoint, {
    Map<String, String>? additionalParams,
    bool cacheBuster = false, // only add timestamp when true
  }) async {
    final params = Map<String, String>.from(_config.baseParams);
    if (additionalParams != null) {
      params.addAll(additionalParams);
    }

    if (cacheBuster) {
      params['_t'] = DateTime.now().millisecondsSinceEpoch.toString();
    }

    final uri = Uri.parse(
      '${_config.baseUrl}/$endpoint',
    ).replace(queryParameters: params);

    return await HttpService.get(
      uri,
      headers: {'Content-Type': 'application/json'},
    );
  }

  Future<ApiResponse?> getPlayerInfo({bool forceRefresh = false}) async {
    try {
      if (!forceRefresh) {
        var userInfo = await _database.getUserInfoByPlaylistId(_playlistId);
        var serverInfo = await _database.getServerInfoByPlaylistId(_playlistId);

        if (userInfo != null && serverInfo != null) {
          return ApiResponse(
            userInfo: userInfo,
            serverInfo: serverInfo,
            playlistId: _playlistId,
          );
        }
      }

      final response = await _makeRequest('player_api.php', cacheBuster: false);

      if (response.statusCode == 200) {
        final jsonData = decodeXtream(response.bodyBytes);
        var apiResponse = ApiResponse.fromJson(jsonData, _playlistId);

        await _database.insertOrUpdateUserInfo(apiResponse.userInfo);
        await _database.insertOrUpdateServerInfo(apiResponse.serverInfo);

        return apiResponse;
      } else {
        throw Exception(
          'HTTP ${response.statusCode}: ${response.reasonPhrase}',
        );
      }
    } catch (e) {
      _logError('Player Info', e);
      return null;
    }
  }

  /// Short EPG for one channel: what is on now and what follows.
  ///
  /// `get_short_epg` is per-stream, so this is deliberately narrow — fetching a
  /// full guide for a 5000-channel playlist would be thousands of requests. The
  /// caller asks only for the channels it is about to show.
  ///
  /// Returns **null on failure** and an empty list when the panel simply has no
  /// listing. Collapsing both into `[]` cost 245 requests per scroll of a
  /// 300-channel playlist without EPG: the caller could not tell "there is
  /// nothing to remember" from "ask again later", so it asked again every time
  /// a row was rebuilt. Xtream panels rate-limit and ban for that.
  Future<List<EpgEntry>?> getShortEpg(String streamId, {int limit = 4}) async {
    try {
      final response = await _makeRequest(
        'player_api.php',
        additionalParams: {
          'action': 'get_short_epg',
          'stream_id': streamId,
          'limit': '$limit',
        },
      );
      if (response.statusCode != 200) return null;

      final decoded = decodeXtream(response.bodyBytes);
      // A rejected account, not a channel without a listing.
      if (decoded is Map &&
          decoded.containsKey('user_info') &&
          !decoded.containsKey('epg_listings')) {
        return null;
      }
      // Panels disagree on the envelope: some return {"epg_listings": [...]},
      // others the bare list, and any of them may be an object with numbers as
      // keys, or null or false when there is nothing.
      final listings = decoded is Map && decoded.containsKey('epg_listings')
          ? decoded['epg_listings']
          : decoded;
      final Iterable<Object?> list = switch (listings) {
        List() => listings,
        Map() => listings.values,
        _ => const [],
      };

      return list
          .whereType<Map>()
          .map((e) => EpgEntry.fromJson(xtreamMap(e), streamId))
          .whereType<EpgEntry>()
          .toList()
        ..sort((a, b) => a.start.compareTo(b.start));
    } catch (e) {
      _logError('getShortEpg', e);
      return null;
    }
  }

  /// Whether to keep what is stored in [table] instead of the answer to
  /// [action]. A panel that is failing often says "nothing" with a 200, so an
  /// empty answer only counts when the next synchronisation says the same.
  Future<bool> _keepStored(
    bool empty,
    String action,
    drift.TableInfo table, {
    CategoryType? type,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final key = 'empty_answer:$_playlistId:$action';
    final again = prefs.getBool(key) ?? false;
    if (empty &&
        !again &&
        await _database.hasCatalogueRows(table, _playlistId, type: type)) {
      await prefs.setBool(key, true);
      CatalogueNotice.emptyAnswerIgnored();
      return true;
    }
    if (again) await prefs.remove(key);
    return false;
  }

  Future<List<LiveStream>?> getLiveChannelsFromApi({
    String? categoryId,
    bool forceRefresh = false,
  }) async {
    try {
      final additionalParams = <String, String>{'action': 'get_live_streams'};

      if (categoryId != null) {
        additionalParams['category_id'] = categoryId;
      }

      final response = await _makeRequest(
        'player_api.php',
        additionalParams: additionalParams,
        cacheBuster: true,
      );

      if (response.statusCode == 200) {
        final jsonData = xtreamRows(
          decodeXtream(response.bodyBytes),
          'stream_id',
        );
        var liveStreams = jsonData
            .map((json) => LiveStream.fromJson(json, _playlistId))
            .toList();

        if (await _keepStored(liveStreams.isEmpty, 'get_live_streams', _database.liveStreams)) {
          return await _database.getLiveStreams(_playlistId);
        }

        // One transaction so no reader (watch-history resume, search,
        // favourites) can observe the table empty between delete and insert.
        await _database.transaction(() async {
          await _database.deleteLiveStreamsByPlaylistId(_playlistId);
          await _database.insertLiveStreams(liveStreams);
        });
        return liveStreams;
      } else {
        throw Exception(
          'HTTP ${response.statusCode}: ${response.reasonPhrase}',
        );
      }
    } catch (e) {
      _logError('Live Channels API', e);
      return null;
    }
  }

  Future<List<LiveStream>?> getLiveChannels({
    String? categoryId,
    bool forceRefresh = false,
  }) async {
    try {
      var liveStreams = await _database.getLiveStreams(_playlistId);

      if (liveStreams.isNotEmpty) {
        return liveStreams;
      }
    } catch (e) {
      _logError('Live Channels', e);
      return null;
    }
    return null;
  }

  Future<List<LiveStream>?> getLiveChannelsByCategoryId({
    required String categoryId,
    bool forceRefresh = false,
    int? top,
  }) async {
    try {
      var liveStreams = await _database.getLiveStreamsByCategoryId(
        _playlistId,
        categoryId,
        top: top,
      );

      if (liveStreams.isNotEmpty) {
        return liveStreams;
      }
    } catch (e) {
      _logError('Live Channels Category', e);
      return null;
    }
    return null;
  }

  Future<LiveStream?> findLiveStreamById(String streamId) async {
    try {
      var liveStream = await _database.findLiveStreamById(
        streamId,
        _playlistId,
      );
      return liveStream;
    } catch (e) {
      _logError('Find Live Stream', e);
      return null;
    }
  }

  Future<List<VodStream>?> getMoviesFromApi({
    String? categoryId,
    bool forceRefresh = false,
    int? top,
  }) async {
    try {
      final additionalParams = <String, String>{'action': 'get_vod_streams'};

      if (categoryId != null) {
        additionalParams['category_id'] = categoryId;
      }

      final response = await _makeRequest(
        'player_api.php',
        additionalParams: additionalParams,
        cacheBuster: true,
      );

      if (response.statusCode == 200) {
        final jsonData = xtreamRows(
          decodeXtream(response.bodyBytes),
          'stream_id',
        );
        var vodStreams = jsonData
            .map((json) => VodStream.fromJson(json, _playlistId))
            .toList();

        if (await _keepStored(vodStreams.isEmpty, 'get_vod_streams', _database.vodStreams)) {
          return await _database.getVodStreamsByPlaylistId(_playlistId);
        }

        await _database.replaceVodStreams(_playlistId, vodStreams);

        return vodStreams;
      } else {
        throw Exception(
          'HTTP ${response.statusCode}: ${response.reasonPhrase}',
        );
      }
    } catch (e) {
      _logError('Movies API', e);
      return null;
    }
  }

  Future<List<VodStream>?> getMovies({
    String? categoryId,
    bool forceRefresh = false,
    int? top,
  }) async {
    try {
      if (categoryId != null) {
        var vodStreams = await _database.getVodStreamsByCategoryAndPlaylistId(
          categoryId: categoryId,
          playlistId: _playlistId,
          top: top,
        );

        if (vodStreams.isNotEmpty) {
          return vodStreams;
        }
      } else {
        var vodStreams = await _database.getVodStreamsByPlaylistId(_playlistId);

        if (vodStreams.isNotEmpty) {
          return vodStreams;
        }
      }
    } catch (e) {
      _logError('Movies', e);
      return null;
    }
    return null;
  }

  /// Newest movies for the "View all" preview strip, limited in SQL so the full
  /// catalogue is never loaded and sorted on the UI isolate.
  Future<List<VodStream>?> getRecentMovies({int limit = 10}) async {
    try {
      final vodStreams = await _database
          .getRecentVodStreamsByPlaylistId(_playlistId, limit: limit);
      return vodStreams.isNotEmpty ? vodStreams : null;
    } catch (e) {
      _logError('Movies', e);
      return null;
    }
  }

  /// Lo último añadido, sin traer la tabla entera de series a memoria.
  Future<List<SeriesStream>?> getRecentSeries({int limit = 10}) async {
    try {
      final series = await _database
          .getRecentSeriesStreamsByPlaylistId(_playlistId, limit: limit);
      return series.isNotEmpty ? series : null;
    } catch (e) {
      _logError('Series', e);
      return null;
    }
  }

  Future<List<SeriesStream>?> getSeriesFromApi({
    String? categoryId,
    bool forceRefresh = false,
    int? top,
  }) async {
    try {
      final additionalParams = <String, String>{'action': 'get_series'};

      if (categoryId != null) {
        additionalParams['category_id'] = categoryId;
      }

      final response = await _makeRequest(
        'player_api.php',
        additionalParams: additionalParams,
        cacheBuster: true,
      );

      if (response.statusCode == 200) {
        final jsonData = xtreamRows(
          decodeXtream(response.bodyBytes),
          'series_id',
        );
        var series = jsonData
            .map((json) => SeriesStream.fromJson(json, _playlistId))
            .toList();

        if (await _keepStored(series.isEmpty, 'get_series', _database.seriesStreams)) {
          return await _database.getSeriesStreamsByPlaylistId(_playlistId);
        }

        await _database.replaceSeriesStreams(_playlistId, series);

        return series;
      } else {
        throw Exception(
          'HTTP ${response.statusCode}: ${response.reasonPhrase}',
        );
      }
    } catch (e) {
      _logError('Series API', e);
      return null;
    }
  }

  Future<List<SeriesStream>?> getSeries({
    String? categoryId,
    bool forceRefresh = false,
    int? top,
  }) async {
    try {
      if (categoryId != null) {
        var series = await _database.getSeriesStreamsByCategoryAndPlaylistId(
          categoryId: categoryId,
          playlistId: _playlistId,
          top: top,
        );

        if (series.isNotEmpty) {
          return series;
        }
      } else {
        var series = await _database.getSeriesStreamsByPlaylistId(_playlistId);

        if (series.isNotEmpty) {
          return series;
        }
      }
    } catch (e) {
      _logError('Series', e);
      return null;
    }
    return null;
  }

  /// Fetch VOD movie info from API
  Future<Map<String, dynamic>?> getVodInfo(String vodId) async {
    try {
      final response = await _makeRequest(
        'player_api.php',
        additionalParams: {'action': 'get_vod_info', 'vod_id': vodId},
        cacheBuster: true,
      );

      if (response.statusCode == 200) {
        final jsonData = xtreamMap(decodeXtream(response.bodyBytes));
        // "Nothing" comes as [], and a rejected account as user_info.
        final info = xtreamMap(jsonData['info']);
        final movie = xtreamMap(jsonData['movie_data']);
        if (info.isEmpty && movie.isEmpty) return null;
        return {...jsonData, 'info': info, 'movie_data': movie};
      } else {
        throw Exception(
          'HTTP ${response.statusCode}: ${response.reasonPhrase}',
        );
      }
    } catch (e) {
      _logError('VOD Info', e);
      return null;
    }
  }

  /// Backfill a movie's TMDb id onto its persisted row once the movie screen has
  /// read it from get_vod_info's `info.tmdb_id`. Lets global search reconcile an
  /// owned (possibly translated-title) movie with its TMDb result by id. Best
  /// effort and idempotent — the DB write is a no-op unless the value differs.
  Future<void> persistVodTmdbId(String streamId, int tmdbId) async {
    if (tmdbId <= 0) return;
    try {
      await _database.updateVodStreamTmdbId(streamId, _playlistId, tmdbId);
    } catch (e) {
      _logError('Persist VOD tmdb id', e);
    }
  }

  Future<List<Category>?> getLiveCategories({bool forceRefresh = false}) async {
    return _getCategories(
      CategoryType.live,
      'get_live_categories',
      forceRefresh,
    );
  }

  Future<List<Category>?> getVodCategories({bool forceRefresh = false}) async {
    return _getCategories(CategoryType.vod, 'get_vod_categories', forceRefresh);
  }

  Future<List<Category>?> getSeriesCategories({
    bool forceRefresh = false,
  }) async {
    return _getCategories(
      CategoryType.series,
      'get_series_categories',
      forceRefresh,
    );
  }

  Future<List<Category>?> _getCategories(
    CategoryType type,
    String action,
    bool forceRefresh,
  ) async {
    try {
      if (!forceRefresh) {
        final cachedCategories = await _database.getCategoriesByTypeAndPlaylist(
          _playlistId,
          type,
        );
        if (cachedCategories.isNotEmpty) {
          return cachedCategories;
        }
      }

      final additionalParams = <String, String>{'action': action};

      final response = await _makeRequest(
        'player_api.php',
        additionalParams: additionalParams,
        cacheBuster: true,
      );

      if (response.statusCode == 200) {
        final jsonData = xtreamRows(
          decodeXtream(response.bodyBytes),
          'category_id',
        );
        final categories = jsonData
            .map((json) => Category.fromJson(json, _playlistId, type))
            .toList();

        if (await _keepStored(
          categories.isEmpty,
          action,
          _database.categories,
          type: type,
        )) {
          return await _database.getCategoriesByTypeAndPlaylist(
            _playlistId,
            type,
          );
        }

        await _database.transaction(() async {
          await _database.deleteCategoriesByTypeAndPlaylist(_playlistId, type);
          await _database.insertCategories(categories);
        });

        return categories;
      } else {
        throw Exception(
          'HTTP ${response.statusCode}: ${response.reasonPhrase}',
        );
      }
    } catch (e) {
      _logError('${type.value} Categories', e);
      final cachedCategories = await _database.getCategoriesByTypeAndPlaylist(
        _playlistId,
        type,
      );
      return cachedCategories.isNotEmpty ? cachedCategories : null;
    }
  }

  Future<Map<CategoryType, List<Category>>?> getAllCategories({
    bool forceRefresh = false,
  }) async {
    try {
      final results = await Future.wait([
        getLiveCategories(forceRefresh: forceRefresh),
        getVodCategories(forceRefresh: forceRefresh),
        getSeriesCategories(forceRefresh: forceRefresh),
      ]);

      return {
        CategoryType.live: results[0] ?? [],
        CategoryType.vod: results[1] ?? [],
        CategoryType.series: results[2] ?? [],
      };
    } catch (e) {
      _logError('Get All Categories', e);
      return await _database.getAllCategoriesByPlaylist(_playlistId);
    }
  }

  Future<void> clearCategoriesCache({CategoryType? type}) async {
    if (type != null) {
      await _database.deleteCategoriesByTypeAndPlaylist(_playlistId, type);
    } else {
      await _database.deleteAllCategoriesByPlaylist(_playlistId);
    }
  }

  Future<List<Category>> searchCategories(
    CategoryType type,
    String query,
  ) async {
    return await _database.searchCategories(_playlistId, type, query);
  }

  Future<List<LiveStream>> searchLiveStreams(String query) async {
    return await _database.searchLiveStreams(_playlistId, query);
  }

  Future<List<VodStream>> searchMovies(String query) async {
    return await _database.searchMovie(_playlistId, query);
  }

  Future<List<SeriesStream>> searchSeries(String query) async {
    return await _database.searchSeries(_playlistId, query);
  }

  Future<SeriesDetailResponse?> getSeriesInfo(
    String seriesId, {
    bool forceRefresh = false,
  }) async {
    try {
      if (!forceRefresh) {
        final cached = await _cachedSeries(seriesId, evenIfStale: false);
        if (cached != null) return cached;
      }

      final response = await _makeRequest(
        'player_api.php',
        additionalParams: {'action': 'get_series_info', 'series_id': seriesId},
        cacheBuster: true,
      );
      if (response.statusCode != 200) {
        throw Exception(
          'HTTP ${response.statusCode}: ${response.reasonPhrase}',
        );
      }

      final data = xtreamMap(decodeXtream(response.bodyBytes));
      final tmdbId = await _saveSeriesDataToDatabase(seriesId, data);
      return await _storedSeries(seriesId, tmdbId: tmdbId);
    } catch (e) {
      _logError('Series Info', e);
      // Without network, or with a panel that answers nonsense, an old list of
      // episodes is better than none.
      try {
        return await _cachedSeries(seriesId, evenIfStale: true);
      } catch (e) {
        _logError('Series Info cache', e);
        return null;
      }
    }
  }

  /// What is stored of a series, if it has episodes and, unless [evenIfStale],
  /// the catalogue has not announced a newer version since.
  Future<SeriesDetailResponse?> _cachedSeries(
    String seriesId, {
    required bool evenIfStale,
  }) async {
    final stream = await _database.findSeriesById(seriesId, _playlistId);
    // The TMDb id is kept on the catalogue row: without it enrichment falls
    // back to searching by title and year.
    final stored = await _storedSeries(seriesId, tmdbId: stream?.tmdbId);
    if (stored == null || stored.seasons.isEmpty || stored.episodes.isEmpty) {
      return null;
    }
    if (evenIfStale) return stored;
    final announced = (stream?.lastModified ?? '').trim();
    final saved = (stored.seriesInfo.lastModified ?? '').trim();
    return announced.isNotEmpty && announced == saved ? stored : null;
  }

  Future<SeriesDetailResponse?> _storedSeries(
    String seriesId, {
    int? tmdbId,
  }) async {
    final info = await _database.getSeriesInfo(seriesId, _playlistId);
    if (info == null) return null;
    return SeriesDetailResponse(
      seriesInfo: info,
      seasons: await _database.getSeasonsBySeriesId(seriesId, _playlistId),
      episodes: await _database.getEpisodesBySeriesId(seriesId, _playlistId),
      playlistId: _playlistId,
      tmdbId: tmdbId,
    );
  }

  Future<List<EpisodesData>> getSeriesEpisodesBySeason(
    String seriesId,
    int seasonNumber, {
    bool forceRefresh = false,
  }) async {
    try {
      if (!forceRefresh) {
        final episodes = await _database.getEpisodesBySeason(
          seriesId,
          seasonNumber,
          _playlistId,
        );
        if (episodes.isNotEmpty) {
          return episodes;
        }
      }

      await getSeriesInfo(seriesId, forceRefresh: true);

      return await _database.getEpisodesBySeason(
        seriesId,
        seasonNumber,
        _playlistId,
      );
    } catch (e) {
      _logError('Get Episodes By Season', e);
      return [];
    }
  }

  /// Stores the answer of `get_series_info` in place of what there was, and
  /// returns its TMDb id. Throws, without touching anything, when it is not one.
  Future<int?> _saveSeriesDataToDatabase(
    String seriesId,
    Map<String, dynamic> data,
  ) async {
    final info = xtreamMap(data['info']);
    final declared = switch (data['seasons']) {
      final List l => [for (final s in l) if (s is Map) xtreamMap(s)],
      final Map m => [for (final s in m.values) if (s is Map) xtreamMap(s)],
      _ => const <Map<String, dynamic>>[],
    };
    final episodes = xtreamEpisodes(
      data['episodes'],
      declaredSeasons: {
        for (final s in declared)
          if (safeString(s['season_number']).isNotEmpty)
            safeInt(s['season_number']),
      },
    );
    if (info.isEmpty && episodes.isEmpty) {
      throw const FormatException('Neither info nor episodes');
    }

    // `info` is an empty list on some panels: the catalogue knows the rest.
    final stream = await _database.findSeriesById(seriesId, _playlistId);
    String text(List<String> keys, [String? otherwise]) {
      for (final key in keys) {
        final value = safeString(info[key]);
        if (value.isNotEmpty) return value;
      }
      return otherwise ?? '';
    }

    final perSeason = <int, int>{};
    for (final e in episodes) {
      perSeason[e.season] = (perSeason[e.season] ?? 0) + 1;
    }
    final seasons = <int, SeasonsCompanion>{
      for (final s in declared)
        safeString(s['season_number']).isEmpty
                ? 1
                : safeInt(s['season_number']):
            SeasonsCompanion(
          seriesId: drift.Value(seriesId),
          playlistId: drift.Value(_playlistId),
          airDate: drift.Value(safeString(s['air_date'])),
          episodeCount: drift.Value(safeInt(s['episode_count'])),
          seasonId: drift.Value(safeInt(s['id'])),
          name: drift.Value(safeString(s['name'])),
          overview: drift.Value(safeString(s['overview'])),
          seasonNumber: drift.Value(
            safeString(s['season_number']).isEmpty
                ? 1
                : safeInt(s['season_number']),
          ),
          voteAverage: drift.Value(safeInt(s['vote_average'])),
          cover: drift.Value(safeString(s['cover'])),
          coverBig: drift.Value(safeString(s['cover_big'])),
        ),
    };
    perSeason.forEach((number, count) {
      seasons.putIfAbsent(
        number,
        () => SeasonsCompanion(
          seriesId: drift.Value(seriesId),
          playlistId: drift.Value(_playlistId),
          airDate: const drift.Value(null),
          episodeCount: drift.Value(count),
          seasonId: const drift.Value(0),
          name: drift.Value('$number'),
          overview: const drift.Value(null),
          seasonNumber: drift.Value(number),
          voteAverage: const drift.Value(null),
          cover: const drift.Value(null),
          coverBig: const drift.Value(null),
        ),
      );
    });

    final rawTmdb = safeInt(info['tmdb_id']);
    final tmdb = rawTmdb > 0 ? rawTmdb : safeInt(info['tmdb']);

    // At once: two screens may load the same series at the same time.
    await _database.transaction(() async {
      await _database.clearSeriesData(seriesId, _playlistId);
      await _database.insertSeriesInfo(
        SeriesInfosCompanion(
          seriesId: drift.Value(seriesId),
          playlistId: drift.Value(_playlistId),
          name: drift.Value(text(['name', 'title'], stream?.name)),
          cover: drift.Value(text(['cover', 'cover_big'], stream?.cover)),
          plot: drift.Value(text(['plot', 'description'], stream?.plot)),
          cast: drift.Value(text(['cast', 'actors'], stream?.cast)),
          director: drift.Value(text(['director'], stream?.director)),
          genre: drift.Value(text(['genre'], stream?.genre)),
          releaseDate: drift.Value(
            text(
              ['releaseDate', 'release_date', 'releasedate'],
              stream?.releaseDate,
            ),
          ),
          lastModified: drift.Value(
            text(['last_modified'], stream?.lastModified),
          ),
          rating: drift.Value(text(['rating'], stream?.rating)),
          rating5based: drift.Value(
            (safeDouble(info['rating_5based']) ?? stream?.rating5based ?? 0)
                .toInt(),
          ),
          backdropPath: drift.Value(
            getFirstBackdropPath(info['backdrop_path']) ??
                getFirstBackdropPath(stream?.backdropPath),
          ),
          youtubeTrailer: drift.Value(
            text(['youtube_trailer'], stream?.youtubeTrailer),
          ),
          episodeRunTime: drift.Value(
            text(['episode_run_time'], stream?.episodeRunTime),
          ),
          categoryId: drift.Value(
            xtreamCategoryId(info).isNotEmpty
                ? xtreamCategoryId(info)
                : stream?.categoryId ?? '',
          ),
        ),
      );
      for (final season in seasons.values) {
        await _database.insertSeason(season);
      }
      for (final e in episodes) {
        final info = xtreamMap(e.data['info']);
        await _database.insertEpisode(
          EpisodesCompanion(
            seriesId: drift.Value(seriesId),
            playlistId: drift.Value(_playlistId),
            episodeId: drift.Value(xtreamId(e.data['id'])),
            episodeNum: drift.Value(e.number),
            title: drift.Value(safeString(e.data['title'])),
            containerExtension: drift.Value(
              xtreamExtension(e.data['container_extension']),
            ),
            season: drift.Value(e.season),
            customSid: drift.Value(safeString(e.data['custom_sid'])),
            added: drift.Value(safeString(e.data['added'])),
            directSource: drift.Value(safeString(e.data['direct_source'])),
            tmdbId: drift.Value(safeInt(info['tmdb_id'])),
            releasedate: drift.Value(
              safeString(info['releasedate'] ?? info['release_date']),
            ),
            plot: drift.Value(safeString(info['plot'])),
            durationSecs: drift.Value(safeInt(info['duration_secs'])),
            duration: drift.Value(safeString(info['duration'])),
            movieImage: drift.Value(safeString(info['movie_image'])),
            bitrate: drift.Value(safeInt(info['bitrate'])),
            rating: drift.Value(safeDouble(info['rating'])),
          ),
        );
      }
      // Survives to the cached path and to the search's matching by id.
      if (tmdb > 0) {
        await _database.updateSeriesStreamTmdbId(seriesId, _playlistId, tmdb);
      }
    });
    return tmdb > 0 ? tmdb : stream?.tmdbId;
  }
}
