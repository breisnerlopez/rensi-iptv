import 'dart:async';

import 'package:flutter/foundation.dart' hide Category;
import 'package:rensi_iptv/database/database.dart' hide M3uEpisodes, M3uSeries;
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/m3u_series.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/backup/source_references.dart';
import 'package:rensi_iptv/services/drive/drive_library.dart';
import 'package:rensi_iptv/services/drive/drive_link.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';

/// «Google Drive» como una lista más.
///
/// El índice de la biblioteca se vuelca en las tablas de las listas M3U, así que
/// Películas, Series, búsqueda, favoritos, «Seguir viendo» y las filas de Google
/// TV la tratan como a cualquier otra. Las categorías son las carpetas. Todos
/// los identificadores salen del de Drive: no cambian al volver a indexar.
abstract final class DriveSource {
  static const name = 'Google Drive';

  static Future<void> _queue = Future.value();

  static Future<Playlist?> current() =>
      PlaylistService.getPlaylistById(DriveLink.playlistId);

  /// La lista, creándola si hace falta.
  static Future<Playlist> ensure() async {
    final known = await current();
    if (known != null) return known;
    final playlist = Playlist(
      id: DriveLink.playlistId,
      name: name,
      type: PlaylistType.m3u,
      url: DriveLink.playlistUrl,
      createdAt: DateTime.now(),
    );
    await PlaylistService.savePlaylist(playlist);
    return playlist;
  }

  /// Deja el catálogo igual que [videos]. Sin carpetas elegidas no se crea la
  /// lista; si ya existe se vacía. Si falla, lanza y queda el catálogo anterior
  /// entero; se repite al volver a indexar.
  static Future<void> publish(DriveLibrary library) {
    final videos = library.videos;
    final wanted = library.folders.isNotEmpty;
    final at = library.indexedAt;
    final done = _queue.then((_) async {
      // Sin carpetas ni vídeos no hay nada que crear, solo que vaciar.
      if (await current() == null) {
        if (!wanted || at == null) return;
        await ensure();
      }
      await _write(videos);
      if (at != null) {
        await UserPreferences.setLastSync(DriveLink.playlistId, at);
      }
      await SourceReferences.onCatalogue(DriveLink.playlistId);
      EventBus().emit('catalogue_changed', null);
    });
    // Un fallo no puede dejar atascados los guardados siguientes.
    _queue = done.catchError((_) {});
    return done;
  }

  static Future<void> _write(List<DriveVideo> videos) async {
    final c = buildCatalogue(videos);
    final db = getIt<AppDatabase>();
    const id = DriveLink.playlistId;
    await db.transaction(() async {
      await db.deleteAllCategoriesByPlaylist(id);
      await db.deleteAllM3uItems(id);
      await db.deleteM3uSeriesByPlaylistId(id);
      await db.deleteM3uEpisodesByPlaylistId(id);
      if (videos.isEmpty) return;
      await db.insertCategories(c.categories);
      await db.insertM3uItems(c.items);
      await db.insertM3uSeries([for (final s in c.series) s.toCompanion()]);
      await db.insertM3uEpisodes([for (final e in c.episodes) e.toCompanion()]);
    });
  }

  static String _categoryId(CategoryType type, String folder) =>
      '${DriveLink.playlistId}:${type.name}:$folder';

  /// Las filas del catálogo. Lo que no se reconoce como episodio va a Películas,
  /// dentro de su carpeta. De un episodio repetido queda el archivo más grande, y
  /// de un archivo repetido, el primero: dos filas iguales no caben en la tabla.
  @visibleForTesting
  static ({
    List<Category> categories,
    List<M3uItem> items,
    List<M3uSerie> series,
    List<M3uEpisode> episodes,
  }) buildCatalogue(List<DriveVideo> videos) {
    final categories = <String, Category>{};
    String category(CategoryType type, String folder) {
      final label = folder.isEmpty ? name : folder;
      final id = _categoryId(type, label);
      categories[id] ??= Category(
        categoryId: id,
        categoryName: label,
        type: type,
        parentId: 0,
        playlistId: DriveLink.playlistId,
      );
      return id;
    }

    M3uItem item(DriveVideo v, ContentType type, String name, String categoryId) =>
        M3uItem(
          id: DriveLink.streamIdOf(v.id),
          playlistId: DriveLink.playlistId,
          url: '${v.link}',
          contentType: type,
          name: name,
          tvgLogo: v.poster.isEmpty ? null : v.poster,
          groupTitle: categories[categoryId]!.categoryName,
          categoryId: categoryId,
        );

    final items = <M3uItem>[];
    final shows = <String, Map<(int, int), DriveVideo>>{};
    final seen = <String>{};
    for (final v in videos) {
      if (!seen.add(v.id)) continue;
      if (v.kind == DriveVideoKind.episode) {
        final episodes = shows[v.seriesKey] ??= {};
        final key = (v.season ?? 1, v.episode!);
        final other = episodes[key];
        if (other == null || v.size > other.size) episodes[key] = v;
      } else {
        items.add(item(v, ContentType.vod, v.displayTitle,
            category(CategoryType.vod, v.folder)));
      }
    }

    final ids = <String>{};
    final series = <M3uSerie>[];
    final episodes = <M3uEpisode>[];
    for (final MapEntry(key: key, value: found) in shows.entries) {
      final all = found.entries.toList()
        ..sort((a, b) => a.key.$1 != b.key.$1
            ? a.key.$1 - b.key.$1
            : a.key.$2 - b.key.$2);
      final first = all.first.value;
      // Por el nombre del archivo, que no cambia cuando TMDb corrige el título.
      var id = DriveLink.seriesIdOf(
          first.nameKey.isEmpty ? key : first.nameKey);
      if (!ids.add(id)) ids.add(id = DriveLink.seriesIdOf('$key#2'));
      final categoryId = category(CategoryType.series, first.folder);
      final cover = all
          .map((e) => e.value.poster)
          .firstWhere((p) => p.isNotEmpty, orElse: () => '');
      series.add(M3uSerie(
        playlistId: DriveLink.playlistId,
        seriesId: id,
        name: first.year == null
            ? first.title
            : '${first.title} (${first.year})',
        categoryId: categoryId,
        cover: cover.isEmpty ? null : cover,
      ));
      for (final MapEntry(key: (season, number), value: v) in all) {
        final name = '${first.title} ${v.episodeCode}';
        items.add(item(v, ContentType.series, name, categoryId));
        episodes.add(M3uEpisode(
          playlistId: DriveLink.playlistId,
          seriesId: id,
          seasonNumber: season,
          episodeNumber: number,
          name: name,
          url: '${v.link}',
          categoryId: categoryId,
          cover: v.poster.isEmpty ? null : v.poster,
        ));
      }
    }
    return (
      categories: categories.values.toList()
        ..sort((a, b) => a.categoryName
            .toLowerCase()
            .compareTo(b.categoryName.toLowerCase())),
      items: items,
      series: series,
      episodes: episodes,
    );
  }
}
