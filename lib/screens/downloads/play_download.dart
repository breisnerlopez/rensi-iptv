import 'dart:io';

import 'package:flutter/material.dart';

import '../../database/database.dart';
import '../../design/design.dart';
import '../../l10n/localization_extension.dart';
import '../../models/content_type.dart';
import '../../models/m3u_item.dart';
import '../../models/playlist_content_model.dart';
import '../../models/playlist_model.dart';
import '../../services/app_state.dart';
import '../../services/download_service.dart';
import '../../services/downloads/download_catalog.dart';
import '../../services/event_bus.dart';
import '../../services/service_locator.dart';
import '../../services/watch_history_service.dart';
import '../../widgets/player_widget.dart';

/// Lista activa mientras se ve una descarga. No existe: con ella el reproductor
/// abre el archivo tal cual y las filas de Google TV la ignoran.
const offlinePlaylistId = '__offline__';

/// Abre el reproductor con [queue]; las pruebas lo sustituyen.
@visibleForTesting
Widget Function(ContentItem item, List<ContentItem> queue) downloadPlayer =
    (item, queue) => Scaffold(
          backgroundColor: RensiColors.dark().bg,
          body: PlayerWidget(contentItem: item, queue: queue),
        );

/// Reproduce una descarga sin red. En una serie, la cola son los episodios
/// descargados. El progreso se comparte con el de la lista de la que salió: se
/// sigue donde se dejó y aparece en Continuar viendo.
Future<void> playDownload(BuildContext context, Download download) async {
  final service = DownloadService.instance;
  final loc = context.loc;
  final path = download.filePath;
  if (path == null) return;
  if (!await File(path).exists()) {
    // Una unidad desconectada no es un archivo perdido.
    final mounted = await service.isMounted(path);
    if (!mounted) {
      if (context.mounted) {
        RensiToast.show(context, loc.des_unplugged, isError: true);
      }
      return;
    }
    await service.markMissing(download.id);
    if (context.mounted) {
      RensiToast.show(context, loc.download_err_file_missing, isError: true);
    }
    return;
  }

  final episodes = await service.siblingDownloadedEpisodes(download);
  final rows = [
    for (final d in episodes)
      if (d.id == download.id || await File(d.filePath!).exists()) d,
  ];
  final key = await DownloadCatalog(getIt<AppDatabase>()).keyOf(download);
  if (!context.mounted) return;

  final saved = AppState.currentPlaylist;
  AppState.currentPlaylist = Playlist(
    id: offlinePlaylistId,
    name: loc.downloads_title,
    type: PlaylistType.m3u,
    createdAt: DateTime(2026),
  );
  try {
    final queue = [for (final d in rows) _item(d, key?.seriesId)];
    final item =
        queue[rows.indexWhere((d) => d.id == download.id).clamp(0, rows.length)];
    await _history(rows, toOffline: true);
    if (!context.mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      settings: const RouteSettings(name: 'descarga'),
      builder: (_) => downloadPlayer(item, queue),
    ));
    await _history(rows, toOffline: false);
  } finally {
    AppState.currentPlaylist = saved;
  }
  EventBus().emit('history_changed', null);
}

ContentItem _item(Download d, String? seriesId) {
  final type = d.contentType == 'series' ? ContentType.series : ContentType.vod;
  return ContentItem(
    d.contentId,
    d.title,
    d.imagePath,
    type,
    seriesId: seriesId,
    containerExtension: d.ext,
    m3uItem: M3uItem(
      id: d.contentId,
      playlistId: offlinePlaylistId,
      url: d.filePath!,
      contentType: type,
      name: d.title,
    ),
  );
}

/// Lleva el progreso de [rows] entre su lista y la de reproducción sin red: gana
/// lo más reciente.
Future<void> _history(List<Download> rows, {required bool toOffline}) async {
  final history = WatchHistoryService();
  for (final d in rows) {
    if (d.imported || d.playlistId.isEmpty) continue;
    final from = toOffline ? d.playlistId : offlinePlaylistId;
    final to = toOffline ? offlinePlaylistId : d.playlistId;
    final source = await history.getWatchHistory(from, d.contentId);
    if (source == null) continue;
    final target = await history.getWatchHistory(to, d.contentId);
    if (target != null && !source.lastWatched.isAfter(target.lastWatched)) {
      continue;
    }
    await history.saveWatchHistory(source..playlistId = to);
  }
}
