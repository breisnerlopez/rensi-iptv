import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/database/database.dart' show Download;
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/fichas_icons.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/redesign/search_redesign.dart';
import 'package:rensi_iptv/repositories/favorites_repository.dart';
import 'package:rensi_iptv/screens/detail/detail_services.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/download_service.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';
import 'package:rensi_iptv/utils/navigate_by_content_type.dart';
import 'package:rensi_iptv/widgets/download_button.dart';

/// Acciones que comparten la ficha de película y la de serie: Mi lista,
/// tráiler, reproductor externo, descargas, reparto y deshacer.
mixin DetailActions<T extends StatefulWidget> on State<T> {
  ContentItem get detailItem;
  String get detailTitle;

  bool favorite = false;
  bool trailerAvailable = false;
  String? _trailerKey;
  StreamSubscription<dynamic>? _favoritesSub;

  /// Filas del historial tal como estaban antes del último cambio en bloque.
  /// Null = no hay nada que deshacer.
  HistoryUndo? undo;

  void initDetailActions() {
    _refreshFavorite();
    _favoritesSub = EventBus()
        .on<dynamic>('favorites_changed')
        .listen((_) => _refreshFavorite());
  }

  void disposeDetailActions() {
    _favoritesSub?.cancel();
    RensiToast.hide();
  }

  void toast(String message, {bool error = false}) {
    if (!mounted) return;
    RensiToast.show(
      context,
      message,
      isError: error,
      icon: error ? null : RensiIcons.watched,
    );
  }

  Future<void> _refreshFavorite() async {
    try {
      final saved = await FavoritesRepository().isFavorite(
        detailItem.id,
        detailItem.contentType,
      );
      if (mounted && saved != favorite) setState(() => favorite = saved);
    } catch (_) {
      /* sin lista activa: se queda como estaba */
    }
  }

  Future<void> toggleFavorite() async {
    try {
      final saved = await FavoritesRepository().toggleFavorite(detailItem);
      if (!mounted) return;
      setState(() => favorite = saved);
      toast(
        saved
            ? context.loc.added_to_favorites
            : context.loc.removed_from_favorites,
      );
    } catch (e) {
      debugPrint('Mi lista: ${scrubCredentials(e)}');
      if (mounted) toast(context.loc.fic_action_failed, error: true);
    }
  }

  /// El botón de tráiler existe solo si hay clave y algo que la abra.
  Future<void> updateTrailer(String? key) async {
    if (key == _trailerKey) return;
    _trailerKey = key;
    final can =
        key != null && await DetailServices.instance.canOpenTrailer(key);
    if (mounted && key == _trailerKey && can != trailerAvailable) {
      setState(() => trailerAvailable = can);
    }
  }

  Future<void> openTrailer() async {
    final key = _trailerKey;
    if (key == null) return;
    final ok = await DetailServices.instance.openTrailer(key);
    if (!ok && mounted) toast(context.loc.fic_trailer_failed, error: true);
  }

  Future<void> openExternal(ContentItem item, String title) async {
    try {
      await DetailServices.instance.openExternal(item, title);
    } catch (e) {
      debugPrint('Reproductor externo: ${scrubCredentials(e)}');
      if (mounted) toast(context.loc.external_player_failed, error: true);
    }
  }

  void openActor(TmdbCredit c) => Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => SearchRedesign(
        onOpen: (it) => navigateByContentType(context, it),
        initialPerson: TmdbPerson(
          id: c.id,
          name: c.name,
          profilePath: c.profilePath,
        ),
      ),
    ),
  );

  void openSimilar(ContentItem item) => navigateByContentType(context, item);

  /// Cambia el historial, guarda cómo deshacerlo y avisa.
  Future<bool> changeHistory({
    List<WatchHistory> save = const [],
    List<String> delete = const [],
    required HistoryUndo undoTo,
    required String message,
  }) async {
    try {
      await DetailServices.instance.applyHistory(save: save, delete: delete);
    } catch (e) {
      debugPrint('Historial: ${scrubCredentials(e)}');
      if (mounted) toast(context.loc.fic_action_failed, error: true);
      return false;
    }
    if (!mounted) return false;
    setState(() => undo = undoTo);
    toast(message);
    return true;
  }

  Future<void> undoLast() async {
    final u = undo;
    if (u == null) return;
    try {
      await DetailServices.instance.applyHistory(
        save: u.restore,
        delete: u.delete,
      );
    } catch (e) {
      debugPrint('Deshacer: ${scrubCredentials(e)}');
      if (mounted) toast(context.loc.fic_action_failed, error: true);
      return;
    }
    if (!mounted) return;
    setState(() => undo = null);
    toast(context.loc.fic_undone);
  }

  // --- Descargas ----------------------------------------------------------

  Future<Download?> downloadOf(ContentItem item) async {
    try {
      return await DownloadService.instance.findByContentId(item.id);
    } catch (_) {
      return null;
    }
  }

  /// Rótulo, icono y acción según el estado de la descarga.
  ({IconData icon, String label, bool active, Future<void> Function() run})
  downloadAction(
    ContentItem item,
    Download? row, {
    required VoidCallback onChanged,
  }) {
    final loc = context.loc;
    final service = DownloadService.instance;
    Future<void> guarded(Future<void> Function() body) async {
      try {
        await body();
      } catch (e) {
        debugPrint('Descarga: ${scrubCredentials(e)}');
        if (mounted) toast(context.loc.fic_action_failed, error: true);
      }
      if (mounted) onChanged();
    }

    Future<void> start() => guarded(() async {
      if (await enqueueDownload(context, item) && mounted) {
        toast(context.loc.fic_download_started);
      }
    });

    if (row == null) {
      return (
        icon: RensiIcons.download,
        label: loc.fic_download,
        active: false,
        run: start,
      );
    }
    switch (row.status) {
      case 'complete':
        return (
          icon: RensiIcons.downloadDone,
          label: loc.fic_download_delete,
          active: true,
          run: () => guarded(() => service.delete(row.id)),
        );
      case 'failed':
        return (
          icon: RensiIcons.error,
          label: loc.fic_download_retry,
          active: false,
          run: () async {
            await guarded(() => service.delete(row.id));
            if (mounted) await start();
          },
        );
      case 'paused':
        return (
          icon: RensiIcons.download,
          label: loc.fic_download_resume,
          active: true,
          run: () => guarded(() => service.resume(row.id)),
        );
      default:
        return (
          icon: DetailIcons.downloadPause,
          label: loc.fic_download_pause,
          active: true,
          run: () => guarded(() => service.pause(row.id)),
        );
    }
  }
}

/// Filas que hay que volver a escribir y claves que hay que borrar para dejar
/// el historial como estaba.
class HistoryUndo {
  const HistoryUndo({this.restore = const [], this.delete = const []});
  final List<WatchHistory> restore;
  final List<String> delete;
}
