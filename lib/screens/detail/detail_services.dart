import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show BooleanExpressionOperators, OrderingTerm, StringExpressionOperators;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/api_configuration_model.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/m3u_series.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/series.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/iptv_repository.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/detail/detail_title.dart';
import 'package:rensi_iptv/screens/detail/movie_detail_model.dart';
import 'package:rensi_iptv/screens/detail/series_detail_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/external_player_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/tmdb_credentials_service.dart';
import 'package:rensi_iptv/services/tmdb_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/utils/audio_handler.dart';
import 'package:rensi_iptv/utils/build_media_url.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';
import 'package:rensi_iptv/utils/get_playlist_type.dart';
import 'package:rensi_iptv/widgets/download_button.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';
import 'package:rensi_iptv/widgets/tmdb_enrichment.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:rensi_iptv/services/trakt/watched_mark.dart';
import 'package:rensi_iptv/services/drive/drive_link.dart';
import 'package:rensi_iptv/screens/drive/drive_player_host.dart';
import 'package:rensi_iptv/services/drive/drive_playback.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';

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

/// Latido del reproductor: lo que publica para la notificación del sistema.
typedef PlaybackBeat = ({bool playing, Duration position, Duration? duration});

/// Por qué cambia el historial: solo marcar (y deshacerlo) llega a Trakt.
enum HistoryChange { mark, undo, other }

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

  /// Lo que se espera a un panel antes de seguir con lo que haya.
  static const Duration patience = Duration(seconds: 15);

  AppDatabase get _db => getIt<AppDatabase>();

  IptvRepository? _repository() {
    final p = AppState.currentPlaylist;
    if (!isXtreamCode || p == null) return null;
    final shared = AppState.xtreamCodeRepository;
    if (shared != null) return shared;
    if (p.lacksAccess) return null;
    return IptvRepository(
      ApiConfig(
        baseUrl: p.url ?? '',
        username: p.username ?? '',
        password: p.password ?? '',
      ),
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
      final id =
          categoryId ??
          item.seriesStream?.categoryId ??
          (isM3u ? await m3uSeriesCategory(item.id) : null);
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
        final rows =
            await AppState.m3uRepository?.getSeriesByCategoryId(
              categoryId: id,
              top: _similarPool,
            ) ??
            const <M3uSerie>[];
        pool = [for (final x in rows) _m3uSeriesItem(x)];
      }
      return rankSimilar(item, pool, genre: genre, limit: limit);
    } catch (e) {
      debugPrint('Similares: ${scrubCredentials(e)}');
      return const [];
    }
  }

  ContentItem _m3uSeriesItem(M3uSerie s) =>
      ContentItem(s.seriesId, s.name, s.cover ?? '', ContentType.series);

  Future<String?> m3uSeriesCategory(String seriesId) async =>
      (await (_db.select(_db.m3uSeries)
                ..where(
                  (t) =>
                      t.playlistId.equals(_playlistId) &
                      t.seriesId.equals(seriesId),
                )
                ..limit(1))
              .getSingleOrNull())
          ?.categoryId;

  /// El mismo título en otra calidad o idioma dentro de la lista activa.
  Future<List<ContentItem>> otherVersions(ContentItem item) async {
    final title = parseProviderTitle(item.name).title;
    if (title.length < 2 || _playlistId.isEmpty) return const [];
    // «It» aparece en cientos de nombres: los más cortos van antes, que son los
    // que apenas añaden etiquetas al título.
    const pool = 200;
    try {
      final List<ContentItem> found;
      if (item.contentType == ContentType.series) {
        if (isM3u) {
          final rows =
              await (_db.select(_db.m3uSeries)
                    ..where(
                      (t) =>
                          t.playlistId.equals(_playlistId) &
                          t.name.contains(title),
                    )
                    ..orderBy([(t) => OrderingTerm.asc(t.name.length)])
                  ..limit(pool))
                  .get();
          found = [for (final r in rows) _m3uSeriesItem(M3uSerie.fromData(r))];
        } else {
          final rows =
              await (_db.select(_db.seriesStreams)
                    ..where(
                      (t) =>
                          t.playlistId.equals(_playlistId) &
                          t.name.contains(title),
                    )
                    ..orderBy([(t) => OrderingTerm.asc(t.name.length)])
                  ..limit(pool))
                  .get();
          found = [
            for (final s in rows.map(SeriesStream.fromDriftSeriesStream))
              ContentItem(
                s.seriesId,
                s.name,
                s.cover ?? '',
                ContentType.series,
                seriesStream: s,
              ),
          ];
        }
      } else if (isM3u) {
        final rows =
            await (_db.select(_db.m3uItems)
                  ..where(
                    (t) =>
                        t.playlistId.equals(_playlistId) &
                        t.contentType.equals(ContentType.vod.index) &
                        t.name.contains(title),
                  )
                  ..orderBy([(t) => OrderingTerm.asc(t.name.length)])
                  ..limit(pool))
                .get();
        found = [
          for (final x in rows.map(M3uItem.fromData))
            ContentItem(
              x.id,
              x.name ?? '',
              x.tvgLogo ?? '',
              ContentType.vod,
              m3uItem: x,
            ),
        ];
      } else {
        final id = item.vodStream?.tmdbId;
        final rows =
            await (_db.select(_db.vodStreams)
                  ..where(
                    (t) =>
                        t.playlistId.equals(_playlistId) &
                        (id == null || id <= 0
                            ? t.name.contains(title)
                            : t.name.contains(title) | t.tmdbId.equals(id)),
                  )
                  ..orderBy([(t) => OrderingTerm.asc(t.name.length)])
                  ..limit(pool))
                .get();
        found = [
          for (final v in rows.map(VodStream.fromDriftVodStream))
            ContentItem(
              v.streamId,
              v.name,
              v.streamIcon,
              ContentType.vod,
              vodStream: v,
              containerExtension: v.containerExtension,
            ),
        ];
      }
      return pickVersions(item, found);
    } catch (e) {
      debugPrint('Otras versiones: ${scrubCredentials(e)}');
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
        tmdbId:
            item.seriesStream?.tmdbId ??
            (await _db.findSeriesById(item.id, p.id))?.tmdbId,
      );
    } catch (e) {
      debugPrint('Serie en caché: ${scrubCredentials(e)}');
      return null;
    }
  }

  static const _seriesTtl = Duration(hours: 24);
  static const _seriesStampsKey = 'fichas.series_fetched';
  static const _seriesStampsMax = 300;

  /// Cuándo se descargó cada serie, en segundos. La tabla no guarda la fecha y
  /// `last_modified` falta en muchos paneles.
  Future<Map<String, int>> _seriesStamps(SharedPreferences prefs) async {
    try {
      final json = jsonDecode(prefs.getString(_seriesStampsKey) ?? '{}');
      return {
        if (json is Map)
          for (final e in json.entries)
            if (e.value is int) '${e.key}': e.value as int,
      };
    } catch (_) {
      return {};
    }
  }

  /// Lo guardado sirve: tiene menos de un día y el catálogo no anuncia cambios.
  Future<bool> _seriesFresh(String id, String playlistId, int? stamp) async {
    if (stamp == null) return false;
    final age = DateTime.now().difference(
      DateTime.fromMillisecondsSinceEpoch(stamp * 1000),
    );
    if (age.isNegative || age >= _seriesTtl) return false;
    final row = await _db.findSeriesById(id, playlistId);
    final info = await _db.getSeriesInfo(id, playlistId);
    final announced = cleanText(row?.lastModified);
    final saved = cleanText(info?.lastModified);
    return announced == null || saved == null || announced == saved;
  }

  /// La serie según el panel. Null = no se pudo obtener. Lo descargado vale un
  /// día; [force] lo ignora («Reintentar»).
  Future<SeriesDetail?> fetchSeries(
    ContentItem item, {
    bool force = false,
  }) async {
    final p = AppState.currentPlaylist;
    if (p == null) return null;
    if (isM3u) return cachedSeries(item);
    final prefs = await SharedPreferences.getInstance();
    final key = '${p.id}|${item.id}';
    if (!force &&
        await _seriesFresh(item.id, p.id, (await _seriesStamps(prefs))[key])) {
      final saved = await cachedSeries(item);
      if (saved != null) return saved;
    }
    // `forceRefresh`: sin él, el repositorio lee la tabla de series entera para
    // comparar una sola fecha.
    final response = await _repository()?.getSeriesInfo(
      item.id,
      forceRefresh: true,
    );
    if (response == null) return null;
    if (response.episodes.isNotEmpty) {
      final stamps = await _seriesStamps(prefs);
      stamps
        ..remove(key)
        ..[key] = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      while (stamps.length > _seriesStampsMax) {
        stamps.remove(stamps.keys.first);
      }
      await prefs.setString(_seriesStampsKey, jsonEncode(stamps));
    }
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
      query: searchTitle(rawName),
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
      query: searchTitle(item.name),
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

  String _matchKey(ContentItem item) =>
      '$_playlistId|'
      '${item.contentType == ContentType.series ? 'tv' : 'movie'}|${item.id}';

  /// Coincidencia elegida a mano. Null = automática; 0 = ninguna es correcta.
  Future<int?> manualMatch(ContentItem item) =>
      UserPreferences.getTmdbMatch(_matchKey(item));

  Future<void> setManualMatch(ContentItem item, int? tmdbId) =>
      UserPreferences.setTmdbMatch(_matchKey(item), tmdbId);

  Future<bool> get tmdbConfigured async =>
      await TmdbCredentialsService.getCredential() != null;

  /// Candidatos para corregir la coincidencia. Lanza si TMDb no responde.
  Future<List<TmdbSearchResult>> searchMatches(
    String query,
    TmdbMediaType type,
    Locale locale,
  ) => TmdbService().searchTitle(query, mediaType: type, locale: locale);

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

  /// Estado actual de unas claves del historial.
  Future<Map<String, WatchHistory>> historyOf(Set<String> keys) async {
    final out = <String, WatchHistory>{};
    if (keys.length > 3) {
      for (final h in await seriesHistory()) {
        if (keys.contains(h.streamId)) out[h.streamId] = h;
      }
      return out;
    }
    for (final k in keys) {
      final h = await history(k);
      if (h != null) out[k] = h;
    }
    return out;
  }

  /// Escribe y borra filas de una vez y avisa al resto de la app. Lo escrito
  /// queda tal cual, también sin marca de visto (al deshacer).
  Future<void> applyHistory({
    List<WatchHistory> save = const [],
    List<String> delete = const [],
    HistoryChange change = HistoryChange.other,
    bool inTrakt = false,
  }) async {
    if (_playlistId.isEmpty) return;
    final service = WatchHistoryService();
    final gone = <WatchHistory>[];
    await _db.transaction(() async {
      if (change != HistoryChange.other) {
        for (final id in delete) {
          final h = await service.getWatchHistory(_playlistId, id);
          if (h != null) gone.add(h);
        }
      }
      for (final h in save) {
        await service.deleteWatchHistory(h.playlistId, h.streamId);
        await service.saveWatchHistory(h);
      }
      for (final id in delete) {
        await service.deleteWatchHistory(_playlistId, id);
      }
    });
    EventBus().emit('history_changed', null);
    if (change == HistoryChange.other) return;
    // Al deshacer también vuelven filas que solo tenían una posición.
    bool seen(WatchHistory h) => h.isFinished || h.watchedAt != null;
    WatchedMark(
      watched: [for (final h in save) if (seen(h)) h],
      unwatched: [...gone, for (final h in save) if (!seen(h)) h],
      undo: change == HistoryChange.undo,
      inTrakt: inTrakt,
    ).emit();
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

  /// Latidos del reproductor local, en teléfono y en TV. El primero se descarta:
  /// es el último de la reproducción anterior.
  Stream<PlaybackBeat> playback() {
    if (!getIt.isRegistered<MyAudioHandler>()) return const Stream.empty();
    final h = getIt<MyAudioHandler>();
    return h.playbackState
        .skip(1)
        .map(
          (s) => (
            playing: s.playing,
            position: s.updatePosition,
            duration: h.mediaItem.value?.duration,
          ),
        );
  }

  /// El proveedor ya no tiene el archivo (404/410), tampoco con otra extensión:
  /// el reproductor las prueba porque la guardada puede ser vieja. Ante
  /// cualquier duda, falso. Se pregunta con HEAD para no gastar la conexión que
  /// muchos proveedores limitan a una; un «no» se confirma con GET, que hay
  /// servidores que no entienden HEAD.
  Future<bool> isGone(ContentItem item) async {
    final drive = DriveLink.parse(item.url);
    if (drive != null) {
      try {
        return await DrivePlayback(await DriveService.instance()).isGone(drive);
      } catch (_) {
        return false;
      }
    }
    final urls = [
      item.url,
      if (isXtreamCode)
        for (final ext in kVodExtensionCandidates)
          if (ext != item.containerExtension) swapUrlExtension(item.url, ext),
    ];
    try {
      for (final url in urls) {
        final uri = Uri.tryParse(url);
        if (uri == null || !uri.isScheme('http') && !uri.isScheme('https')) {
          return false;
        }
        if (!await _missing('HEAD', uri) || !await _missing('GET', uri)) {
          return false;
        }
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _missing(String method, Uri uri) async {
    final client = http.Client();
    try {
      final request = http.Request(method, uri);
      if (method == 'GET') request.headers['Range'] = 'bytes=0-1';
      final r = await client.send(request).timeout(const Duration(seconds: 6));
      return r.statusCode == 404 || r.statusCode == 410;
    } finally {
      client.close(); // corta el cuerpo: solo interesa el estado
    }
  }

  /// Encola [items] de uno en uno. Null = cancelado por el usuario.
  Future<int?> downloadAll(BuildContext context, List<ContentItem> items) =>
      enqueueDownloads(context, items);

  bool get externalPlayerSupported => ExternalPlayerService.isSupported;

  Future<void> openExternal(ContentItem item, String title) async {
    if (DriveLink.isDrive(item.url)) {
      final proxy =
          await DrivePlayback(await DriveService.instance()).proxy();
      item = DrivePlayback.playable(item, proxy);
    }
    await ExternalPlayerService.open(item.url, title: title);
  }

  /// El reproductor de siempre. [start] null = reanudar con el historial.
  Widget buildPlayer(
    ContentItem item,
    List<ContentItem> queue, {
    Duration? start,
  }) => DrivePlayerGate(
    item: item,
    queue: queue,
    builder: (item, queue) => PlayerWidget(
      contentItem: item,
      queue: queue,
      startPositionMs: start?.inMilliseconds,
    ),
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

/// De [pool], las otras copias de la obra de [item]: mismo título ya limpio, sin
/// años ni ids de TMDb que lo desmientan. «Duna» de 1984 y de 2021 no lo son.
List<ContentItem> pickVersions(ContentItem item, List<ContentItem> pool) {
  final own = parseProviderTitle(item.name);
  final key = titleKey(own.title);
  final ownId = item.tmdbId ?? 0;
  final seen = {item.id};
  return [
    for (final c in pool)
      if (() {
        final p = parseProviderTitle(c.name);
        final id = c.tmdbId ?? 0;
        if (ownId > 0 && id > 0) return ownId == id;
        if (titleKey(p.title) != key) return false;
        return own.year == null ||
            p.year == null ||
            (own.year! - p.year!).abs() <= 1;
      }() && seen.add(c.id))
        c,
  ];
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
