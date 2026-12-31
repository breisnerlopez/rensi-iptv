import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/m3u_series.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/series.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/discovery/discovery_library.dart';
import 'package:rensi_iptv/services/discovery/discovery_service.dart';
import 'package:rensi_iptv/services/discovery/discovery_storage.dart';
import 'package:rensi_iptv/services/discovery/discovery_tmdb.dart';
import 'package:rensi_iptv/services/discovery/episode_notifier.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/test_database.dart';

Playlist xtream(String id) => Playlist(
      id: id,
      name: 'Fuente $id',
      type: PlaylistType.xtream,
      url: 'http://$id.test',
      username: 'u',
      password: 'p',
      createdAt: DateTime(2026),
    );

Playlist m3u(String id) => Playlist(
      id: id,
      name: 'M3U $id',
      type: PlaylistType.m3u,
      url: 'http://$id.test/list.m3u',
      createdAt: DateTime(2026),
    );

class FakeNotifier implements EpisodeNotifier {
  bool grant = true;
  int asked = 0;
  final List<(String, String)> shown = [];

  @override
  Future<bool> requestPermission() async {
    asked++;
    return grant;
  }

  @override
  Future<bool> hasPermission() async => grant;

  @override
  Future<void> show({
    required int id,
    required String title,
    required String body,
    required String channelName,
  }) async =>
      shown.add((title, body));
}

/// Servicio de descubrimiento sobre una base en memoria.
class Discovery {
  Discovery(
      {List<Playlist>? playlists,
      DiscoveryStorage? storage,
      this.tmdb,
      this.matchTitle})
      : playlists = playlists ?? [xtream('p1')],
        disk = storage ?? MemoryDiscoveryStorage() {
    SharedPreferences.setMockInitialValues({});
    db = createTestDatabase();
    if (getIt.isRegistered<AppDatabase>()) getIt.unregister<AppDatabase>();
    getIt.registerSingleton<AppDatabase>(db);
    AppState.currentPlaylist = this.playlists.first;
    service = create();
  }

  final List<Playlist> playlists;
  final DiscoveryStorage disk;
  final DiscoveryTmdb Function(Discovery)? tmdb;
  final TitleMatcher? matchTitle;
  final notifier = FakeNotifier();
  late final AppDatabase db;
  late DiscoveryService service;
  TraktKnowledge trakt = TraktKnowledge.none;
  bool television = false;
  DateTime now = DateTime(2026, 6, 15, 20);

  /// Otro servicio sobre los mismos datos: cerrar y abrir la app.
  DiscoveryService create({TitleMatcher? matchTitle}) => DiscoveryService(
        database: db,
        storage: disk,
        notifier: notifier,
        tmdb: tmdb?.call(this) ??
            DiscoveryTmdb(storage: disk, credential: () async => null),
        playlists: () async => playlists,
        trakt: () async => trakt,
        matchTitle: matchTitle ?? this.matchTitle,
        now: () => now,
        isTelevision: () => television,
      );

  Future<void> close() async {
    service.dispose();
    AppState.currentPlaylist = null;
    await getIt.unregister<AppDatabase>();
    await db.close();
  }

  Future<List<UpNextItem>> upNext() async {
    await service.refresh();
    return service.upNext;
  }

  /// Hay novedades de catálogo que mirar, como tras `catalogue_changed`.
  Future<List<NewEpisodesItem>> afterCatalogueChange() async {
    service.debugCatalogueChanged();
    await service.refresh();
    return service.newEpisodes;
  }

  Future<void> category(String id, String name,
          {String p = 'p1', CategoryType type = CategoryType.series}) =>
      db.insertCategories([
        Category(
            categoryId: id,
            categoryName: name,
            parentId: 0,
            playlistId: p,
            type: type),
      ]);

  SeriesStream seriesRow(
    String id,
    String name, {
    String p = 'p1',
    int? tmdb,
    String category = 'c1',
    int? modified,
  }) =>
      SeriesStream(
        playlistId: p,
        seriesId: id,
        name: name,
        cover: 'http://img/$id',
        categoryId: category,
        tmdbId: tmdb,
        lastModified: modified?.toString(),
      );

  /// [seasons]: temporada → episodios. Los episodios se llaman `id-t-n`.
  Future<void> series(
    String id,
    String name, {
    String p = 'p1',
    int? tmdb,
    String category = 'c1',
    int? modified,
    Map<int, Iterable<int>> seasons = const {},
  }) async {
    await db.insertSeriesStreams([
      seriesRow(id, name,
          p: p, tmdb: tmdb, category: category, modified: modified),
    ]);
    await episodes(id, seasons, p: p);
  }

  Future<void> episodes(String id, Map<int, Iterable<int>> seasons,
      {String p = 'p1', String? added}) async {
    for (final s in seasons.entries) {
      for (final n in s.value) {
        await db.insertEpisode(EpisodesCompanion.insert(
          seriesId: id,
          episodeId: '$id-${s.key}-$n',
          episodeNum: n,
          title: 'Episodio $n',
          season: s.key,
          playlistId: p,
          durationSecs: const Value(3000),
          added: Value(added),
        ));
      }
    }
  }

  /// Lo que hace el repositorio al abrir la ficha: guarda la cabecera y
  /// sustituye los episodios.
  Future<void> openDetail(String id, Map<int, Iterable<int>> seasons,
      {String p = 'p1', int? modified}) async {
    await db.clearSeriesData(id, p);
    await db.insertSeriesInfo(SeriesInfosCompanion.insert(
      seriesId: id,
      name: id,
      playlistId: p,
      lastModified: Value(modified?.toString()),
    ));
    await episodes(id, seasons, p: p);
  }

  /// [ago]: hace cuántas horas. [pct]: por dónde se dejó.
  Future<void> watch(
    String series,
    int season,
    int number, {
    int ago = 1,
    double pct = 96,
    String p = 'p1',
    String? stream,
    String title = 'Episodio',
    bool linked = true,
  }) =>
      db.into(db.watchHistories).insertOnConflictUpdate(WatchHistory(
            playlistId: p,
            contentType: ContentType.series,
            streamId: stream ?? '$series-$season-$number',
            seriesId: linked ? series : null,
            watchDuration: Duration(seconds: (3000 * pct / 100).round()),
            totalDuration: const Duration(seconds: 3000),
            lastWatched: now.subtract(Duration(hours: ago)),
            title: title,
          ).toDriftCompanion());

  Future<void> movie(String id, String name,
          {String p = 'p1', int? tmdb, String category = 'v1'}) =>
      db.insertVodStreams([
        VodStream(
          streamId: id,
          name: name,
          streamIcon: '',
          categoryId: category,
          rating: '7',
          rating5based: 3.5,
          containerExtension: 'mp4',
          playlistId: p,
          createdAt: DateTime(2026),
          tmdbId: tmdb,
        ),
      ]);

  Future<void> watchMovie(String id,
          {int ago = 1, double pct = 97, String p = 'p1'}) =>
      db.into(db.watchHistories).insertOnConflictUpdate(WatchHistory(
            playlistId: p,
            contentType: ContentType.vod,
            streamId: id,
            watchDuration: Duration(seconds: (6000 * pct / 100).round()),
            totalDuration: const Duration(seconds: 6000),
            lastWatched: now.subtract(Duration(hours: ago)),
            title: id,
          ).toDriftCompanion());

  Future<void> loadM3uMovies(String p, List<String> names) => db.insertM3uItems([
        for (final (i, n) in names.indexed)
          M3uItem(
            id: 'v$i',
            playlistId: p,
            url: 'http://m3u/v$i.mp4',
            name: n,
            contentType: ContentType.vod,
            categoryId: 'c1',
          ),
      ]);

  int _m3uRound = 0;

  /// Actualizar una lista M3U: ids nuevos cada vez, como hace la app. Las filas
  /// viejas de `m3u_series` y `m3u_episodes` se quedan.
  Future<void> loadM3u(
    String p,
    Map<String, Map<int, Iterable<int>>> shows, {
    String category = 'c1',
  }) async {
    final round = ++_m3uRound;
    await db.deleteAllM3uItems(p);
    for (final show in shows.entries) {
      final sid = '${show.key}#$round';
      final items = <M3uItem>[];
      final eps = <M3uEpisode>[];
      for (final s in show.value.entries) {
        for (final n in s.value) {
          final url = 'http://m3u/${show.key}/${s.key}/$n.mp4';
          final name = '${show.key} S0${s.key} E0$n';
          items.add(M3uItem(
            id: '${show.key}-${s.key}-$n',
            playlistId: p,
            url: url,
            name: name,
            contentType: ContentType.series,
            categoryId: category,
          ));
          eps.add(M3uEpisode(
            playlistId: p,
            seriesId: sid,
            seasonNumber: s.key,
            episodeNumber: n,
            name: name,
            url: url,
          ));
        }
      }
      await db.insertM3uItems(items);
      await db.insertM3uSeries([
        M3uSerie(
                playlistId: p,
                seriesId: sid,
                name: show.key,
                categoryId: category)
            .toCompanion(),
      ]);
      await db.insertM3uEpisodes([for (final e in eps) e.toCompanion()]);
    }
  }
}

/// «T1 E4 resume», para comparar de un vistazo.
String code(UpNextItem? i) => i == null
    ? '—'
    : i.episode == null
        ? '${i.kind.name}${i.last == null ? '' : ' ${i.last!.$1}x${i.last!.$2}'}'
        : '${i.episode!.season}x${i.episode!.number} ${i.kind.name}';

String pretty(Object? j) => const JsonEncoder.withIndent(' ').convert(j);
