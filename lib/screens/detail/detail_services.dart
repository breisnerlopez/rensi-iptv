import 'dart:convert';

import 'package:drift/drift.dart' show BooleanExpressionOperators;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/api_configuration_model.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/series.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/iptv_repository.dart';
import 'package:rensi_iptv/screens/detail/detail_title.dart';
import 'package:rensi_iptv/screens/detail/movie_detail_model.dart';
import 'package:rensi_iptv/screens/detail/series_detail_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/external_player_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/tmdb_credentials_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';
import 'package:rensi_iptv/utils/get_playlist_type.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';
import 'package:rensi_iptv/widgets/tmdb_enrichment.dart';
import 'package:url_launcher/url_launcher.dart';

/// Datos de TMDb de un episodio, para rellenar lo que el proveedor no da.
class TmdbEpisodeInfo {
  const TmdbEpisodeInfo({
    required this.number,
    this.name,
    this.overview,
    this.still,
    this.airDate,
    this.runtime,
  });

  final int number;
  final String? name;
  final String? overview;
  final String? still;
  final DateTime? airDate;
  final Duration? runtime;
}

/// Todo lo que las fichas piden al exterior (panel, base de datos, TMDb, otras
/// apps, reproductor), en un solo sitio que los tests pueden sustituir.
class DetailServices {
  const DetailServices();

  static DetailServices _instance = const DetailServices();
  static DetailServices get instance => _instance;

  @visibleForTesting
  static void debugOverride(DetailServices? services) {
    _instance = services ?? const DetailServices();
    _vodInfoCache.clear();
    _tmdbSeasonCache.clear();
  }

  AppDatabase get _db => getIt<AppDatabase>();

  IptvRepository? _repository() {
    final p = AppState.currentPlaylist;
    if (!isXtreamCode || p == null) return null;
    final shared = AppState.xtreamCodeRepository;
    if (shared != null) return shared;
    if (p.url == null || p.username == null || p.password == null) return null;
    return IptvRepository(
      ApiConfig(baseUrl: p.url!, username: p.username!, password: p.password!),
      p.id,
    );
  }

  // --- Película -----------------------------------------------------------

  static final Map<String, ({DateTime at, Map<String, dynamic> info})>
  _vodInfoCache = {};
  static const _vodInfoTtl = Duration(minutes: 30);
  static const _vodInfoMax = 40;

  /// `get_vod_info`, con memoria corta: volver a la misma ficha es inmediato.
  Future<Map<String, dynamic>?> vodInfo(ContentItem item) async {
    final repo = _repository();
    if (repo == null) return null;
    final key = '${AppState.currentPlaylist!.id}|${item.id}';
    final hit = _vodInfoCache[key];
    if (hit != null && DateTime.now().difference(hit.at) < _vodInfoTtl) {
      return hit.info;
    }
    final info = await repo.getVodInfo(item.id);
    if (info != null) {
      _vodInfoCache.remove(key);
      if (_vodInfoCache.length >= _vodInfoMax) {
        _vodInfoCache.remove(_vodInfoCache.keys.first);
      }
      _vodInfoCache[key] = (at: DateTime.now(), info: info);
    }
    return info;
  }

  Future<void> persistMovieTmdbId(ContentItem item, int tmdbId) async =>
      _repository()?.persistVodTmdbId(item.id, tmdbId);

  /// Títulos de la misma categoría, los más afines primero. Se leen como mucho
  /// [_similarPool] filas: hay categorías de miles de películas.
  static const _similarPool = 80;

  Future<List<ContentItem>> similarMovies(
    ContentItem item, {
    String? genre,
    int limit = 20,
  }) async {
    try {
      final List<ContentItem> pool;
      if (isXtreamCode) {
        final categoryId = item.vodStream?.categoryId;
        if (categoryId == null || categoryId.isEmpty) return const [];
        final rows =
            await _repository()?.getMovies(
              categoryId: categoryId,
              top: _similarPool,
            ) ??
            const [];
        pool = [
          for (final x in rows)
            ContentItem(
              x.streamId,
              x.name,
              x.streamIcon,
              ContentType.vod,
              vodStream: x,
              containerExtension: x.containerExtension,
            ),
        ];
      } else {
        final categoryId = item.m3uItem?.categoryId;
        if (categoryId == null || categoryId.isEmpty) return const [];
        final rows =
            await AppState.m3uRepository?.getM3uItemsByCategoryId(
              categoryId: categoryId,
              contentType: ContentType.vod,
              top: _similarPool,
            ) ??
            const <M3uItem>[];
        pool = [
          for (final x in rows)
            ContentItem(
              x.id,
              x.name ?? '',
              x.tvgLogo ?? '',
              ContentType.vod,
              m3uItem: x,
            ),
        ];
      }
      return rankSimilar(item, pool, genre: genre, limit: limit);
    } catch (e) {
      debugPrint('Similares: ${scrubCredentials(e)}');
      return const [];
    }
  }

  Future<List<ContentItem>> similarSeries(
    ContentItem item, {
    String? categoryId,
    String? genre,
    int limit = 20,
  }) async {
    try {
      final id = categoryId ?? item.seriesStream?.categoryId;
      if (id == null || id.isEmpty) return const [];
      final List<ContentItem> pool;
      if (isXtreamCode) {
        final rows =
            await _repository()?.getSeries(categoryId: id, top: _similarPool) ??
            const <SeriesStream>[];
        pool = [
          for (final x in rows)
            ContentItem(
              x.seriesId,
              x.name,
              x.cover ?? '',
              ContentType.series,
              seriesStream: x,
            ),
        ];
      } else {
        // Las series M3U no abren por `navigateByContentType` sin su M3uItem.
        return const [];
      }
      return rankSimilar(item, pool, genre: genre, limit: limit);
    } catch (e) {
      debugPrint('Similares: ${scrubCredentials(e)}');
      return const [];
    }
  }

  /// Nombre de la categoría del título, para rotular el carril.
  Future<String?> categoryName(String? categoryId, CategoryType type) async {
    final p = AppState.currentPlaylist;
    if (p == null || categoryId == null || categoryId.isEmpty) return null;
    try {
      final c = await _db.getCategoryById(p.id, categoryId, type);
      return cleanText(c?.categoryName);
    } catch (_) {
      return null;
    }
  }

  // --- Serie --------------------------------------------------------------

  /// Lo que ya hay en la base de datos, sin red: la ficha se pinta con esto y
  /// se refresca después. Null si nunca se abrió.
  Future<SeriesDetail?> cachedSeries(ContentItem item) async {
    final p = AppState.currentPlaylist;
    if (p == null) return null;
    try {
      if (isM3u) return _m3uSeries(item, p.id);
      final episodes = await _db.getEpisodesBySeriesId(item.id, p.id);
      if (episodes.isEmpty) return null;
      final info = await _db.getSeriesInfo(item.id, p.id);
      return seriesFromParts(
        item,
        info,
        episodes,
        tmdbId: item.seriesStream?.tmdbId,
      );
    } catch (e) {
      debugPrint('Serie en caché: ${scrubCredentials(e)}');
      return null;
    }
  }

  /// La serie según el panel. Null = no se pudo obtener.
  Future<SeriesDetail?> fetchSeries(ContentItem item) async {
    final p = AppState.currentPlaylist;
    if (p == null) return null;
    if (isM3u) return cachedSeries(item);
    final response = await _repository()?.getSeriesInfo(item.id);
    if (response == null) return null;
    return seriesFromParts(
      item,
      response.seriesInfo,
      response.episodes,
      tmdbId: response.tmdbId ?? item.seriesStream?.tmdbId,
    );
  }

  /// Ficha a partir de lo que guarda la base de datos de una serie de Xtream.
  SeriesDetail seriesFromParts(
    ContentItem item,
    SeriesInfosData? info,
    List<EpisodesData> episodes, {
    int? tmdbId,
  }) {
    final s = item.seriesStream;
    final rawName = cleanText(info?.name) ?? item.name;
    final parsed = parseProviderTitle(rawName);
    return SeriesDetail(
      id: item.id,
      name: parsed.title,
      plot: cleanText(info?.plot) ?? cleanText(s?.plot),
      cast: cleanText(info?.cast) ?? cleanText(s?.cast),
      director: cleanText(info?.director) ?? cleanText(s?.director),
      genre: cleanText(info?.genre) ?? cleanText(s?.genre),
      releaseDate:
          cleanText(info?.releaseDate) ??
          cleanText(s?.releaseDate) ??
          parsed.year?.toString(),
      rating:
          parseRating(info?.rating) ??
          parseRating(s?.rating) ??
          ((s?.rating5based ?? 0) > 0 ? s!.rating5based! * 2 : null),
      poster: firstUrl([info?.cover, s?.cover, item.imagePath]),
      backdrop: firstUrl([info?.backdropPath, s?.backdropPath]),
      trailerKey:
          youtubeKey(info?.youtubeTrailer) ?? youtubeKey(s?.youtubeTrailer),
      categoryId: cleanText(s?.categoryId) ?? cleanText(info?.categoryId),
      episodeRunTime: positiveInt(info?.episodeRunTime),
      tmdbId: tmdbId,
      seasons: buildSeasons([
        for (final e in episodes)
          EpisodeView(
            id: e.episodeId,
            historyKey: e.episodeId,
            season: e.season,
            number: e.episodeNum,
            title: cleanEpisodeTitle(e.title, seriesName: rawName),
            plot: cleanText(e.plot),
            image: firstUrl([e.movieImage]),
            duration: parseDuration(secs: e.durationSecs, clock: e.duration),
            airDate: parseProviderDate(e.releasedate),
            addedAt: parseProviderDate(e.added),
            rating: parseRating(e.rating),
            content: ContentItem(
              e.episodeId,
              e.title,
              e.movieImage ?? '',
              ContentType.series,
              containerExtension: e.containerExtension,
              season: e.season,
              seriesId: e.seriesId,
            ),
          ),
      ]),
    );
  }

  Future<SeriesDetail?> _m3uSeries(ContentItem item, String playlistId) async {
    final episodes = await _db.getM3uEpisodesBySeriesId(playlistId, item.id);
    if (episodes.isEmpty) return null;
    // El historial de M3U se guarda con el id del M3uItem, no con la URL.
    final byUrl = <String, M3uItem>{};
    final urls = [for (final e in episodes) e.url];
    for (var i = 0; i < urls.length; i += 400) {
      final chunk = urls.sublist(i, (i + 400).clamp(0, urls.length));
      final rows =
          await (_db.select(_db.m3uItems)..where(
                (t) => t.playlistId.equals(playlistId) & t.url.isIn(chunk),
              ))
              .get();
      for (final r in rows) {
        byUrl[r.url] = M3uItem.fromData(r);
      }
    }
    final parsed = parseProviderTitle(item.name);
    return SeriesDetail(
      id: item.id,
      name: parsed.title,
      releaseDate: parsed.year?.toString(),
      poster: firstUrl([item.imagePath, for (final e in episodes) e.cover]),
      seasons: buildSeasons([
        for (final e in episodes)
          EpisodeView(
            id: byUrl[e.url]?.id ?? e.url,
            historyKey: byUrl[e.url]?.id ?? e.url,
            season: e.seasonNumber,
            number: e.episodeNumber,
            title: cleanEpisodeTitle(e.name, seriesName: item.name),
            image: firstUrl([e.cover]),
            content: ContentItem(
              byUrl[e.url]?.id ?? e.url,
              e.name,
              e.cover ?? '',
              ContentType.series,
              season: e.seasonNumber,
              seriesId: e.seriesId,
              m3uItem: byUrl[e.url],
            ),
          ),
      ]),
    );
  }

  // --- TMDb ---------------------------------------------------------------

  /// Ficha de TMDb o null (sin clave, sin red o sin coincidencia segura).
  Future<TmdbDetailResult?> tmdb({
    required String title,
    required TmdbMediaType type,
    required Locale locale,
    int? year,
    int? tmdbId,
  }) => resolveTmdbDetail(
    title: title,
    mediaType: type,
    locale: locale,
    year: year,
    tmdbId: tmdbId,
  );

  static final Map<String, List<TmdbEpisodeInfo>> _tmdbSeasonCache = {};

  /// Nombres, sinopsis y fotogramas de una temporada. Lista vacía si no hay.
  Future<List<TmdbEpisodeInfo>> tmdbSeason(
    int tmdbId,
    int season,
    Locale locale,
  ) async {
    final key = '$tmdbId|$season|$locale';
    final hit = _tmdbSeasonCache[key];
    if (hit != null) return hit;
    try {
      final credential = await TmdbCredentialsService.getCredential();
      if (credential == null) return const [];
      // Mismo criterio que TmdbService para distinguir token v4 de clave v3.
      final bearer = credential.startsWith('eyJ') || credential.length > 80;
      final uri =
          Uri.https('api.themoviedb.org', '/3/tv/$tmdbId/season/$season', {
            'language': locale.countryCode == null
                ? locale.languageCode
                : '${locale.languageCode}-${locale.countryCode}',
            if (!bearer) 'api_key': credential,
          });
      final r = await http
          .get(
            uri,
            headers: {if (bearer) 'Authorization': 'Bearer $credential'},
          )
          .timeout(const Duration(seconds: 8));
      if (r.statusCode != 200) return const [];
      final json = jsonDecode(utf8.decode(r.bodyBytes));
      final list = json is Map ? json['episodes'] : null;
      final out = parseTmdbSeason(list);
      if (_tmdbSeasonCache.length > 30) {
        _tmdbSeasonCache.remove(_tmdbSeasonCache.keys.first);
      }
      _tmdbSeasonCache[key] = out;
      return out;
    } catch (e) {
      debugPrint('Temporada TMDb: ${scrubCredentials(e)}');
      return const [];
    }
  }

  // --- Historial ----------------------------------------------------------

  String get _playlistId => AppState.currentPlaylist?.id ?? '';

  Future<WatchHistory?> history(String streamId) async {
    if (_playlistId.isEmpty) return null;
    return WatchHistoryService().getWatchHistory(_playlistId, streamId);
  }

  Future<List<WatchHistory>> seriesHistory() async {
    if (_playlistId.isEmpty) return const [];
    return WatchHistoryService().getWatchHistoryByContentType(
      ContentType.series,
      _playlistId,
    );
  }

  /// Escribe y borra filas de una vez y avisa al resto de la app.
  Future<void> applyHistory({
    List<WatchHistory> save = const [],
    List<String> delete = const [],
  }) async {
    if (_playlistId.isEmpty) return;
    final service = WatchHistoryService();
    await _db.transaction(() async {
      for (final h in save) {
        await service.saveWatchHistory(h);
      }
      for (final id in delete) {
        await service.deleteWatchHistory(_playlistId, id);
      }
    });
    EventBus().emit('history_changed', null);
  }

  // --- Otras apps y reproductor -------------------------------------------

  /// Hay algo instalado que abra un tráiler. En una TV sin YouTube ni
  /// navegador el botón no se muestra.
  Future<bool> canOpenTrailer(String key) async {
    try {
      return await canLaunchUrl(_trailerUri(key));
    } catch (_) {
      return false;
    }
  }

  Future<bool> openTrailer(String key) async {
    try {
      return await launchUrl(
        _trailerUri(key),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      return false;
    }
  }

  Uri _trailerUri(String key) =>
      Uri.https('www.youtube.com', '/watch', {'v': key});

  bool get externalPlayerSupported => ExternalPlayerService.isSupported;

  Future<void> openExternal(ContentItem item, String title) =>
      ExternalPlayerService.open(item.url, title: title);

  /// El reproductor de siempre. [start] null = reanudar con el historial.
  Widget buildPlayer(
    ContentItem item,
    List<ContentItem> queue, {
    Duration? start,
  }) => PlayerWidget(
    contentItem: item,
    queue: queue,
    startPositionMs: start?.inMilliseconds,
  );
}

/// Orden de afinidad: géneros en común, luego nota. Sin el propio título ni
/// repetidos (el mismo nombre limpio en varias calidades).
List<ContentItem> rankSimilar(
  ContentItem item,
  List<ContentItem> pool, {
  String? genre,
  int limit = 20,
}) {
  Set<String> genresOf(String? g) => {
    for (final x in (g ?? '').split(RegExp(r'[,/|]')))
      if (x.trim().isNotEmpty) x.trim().toLowerCase(),
  };
  final own = genresOf(
    genre ?? item.vodStream?.genre ?? item.seriesStream?.genre,
  );
  final seen = {parseProviderTitle(item.name).title.toLowerCase()};
  final scored = <({ContentItem item, int common, double rating, int index})>[];
  for (var i = 0; i < pool.length; i++) {
    final c = pool[i];
    if (c.id == item.id) continue;
    if (!seen.add(parseProviderTitle(c.name).title.toLowerCase())) continue;
    scored.add((
      item: c,
      common: genresOf(
        c.vodStream?.genre ?? c.seriesStream?.genre,
      ).intersection(own).length,
      rating: parseRating(c.vodStream?.rating ?? c.seriesStream?.rating) ?? 0,
      index: i,
    ));
  }
  scored.sort((a, b) {
    final g = b.common.compareTo(a.common);
    if (g != 0) return g;
    final r = b.rating.compareTo(a.rating);
    return r != 0 ? r : a.index.compareTo(b.index);
  });
  return [for (final s in scored.take(limit)) s.item];
}

/// Fecha de proveedor: epoch en segundos o ISO.
DateTime? parseProviderDate(String? raw) {
  final s = cleanText(raw);
  if (s == null) return null;
  if (RegExp(r'^\d{9,13}$').hasMatch(s)) {
    var n = int.parse(s);
    if (s.length <= 10) n *= 1000;
    return DateTime.fromMillisecondsSinceEpoch(n);
  }
  final d = DateTime.tryParse(s);
  return d == null || d.year < 1900 ? null : d;
}

@visibleForTesting
List<TmdbEpisodeInfo> parseTmdbSeason(Object? list) {
  if (list is! List) return const [];
  return [
    for (final e in list)
      if (e is Map && e['episode_number'] is num)
        TmdbEpisodeInfo(
          number: (e['episode_number'] as num).toInt(),
          name: cleanEpisodeTitle(cleanText(e['name']) ?? ''),
          overview: cleanText(e['overview']),
          still: cleanText(e['still_path']) == null
              ? null
              : 'https://image.tmdb.org/t/p/w300${e['still_path']}',
          airDate: parseProviderDate(cleanText(e['air_date'])),
          runtime: positiveInt(e['runtime']) == null
              ? null
              : Duration(minutes: positiveInt(e['runtime'])!),
        ),
  ];
}
