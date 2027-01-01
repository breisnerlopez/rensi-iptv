import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/navigation/home/home_rows.dart' show displayName;
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/repositories/favorites_repository.dart';
import 'package:rensi_iptv/screens/trakt/trakt_unmark.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/tmdb_wishlist_service.dart';

enum _Pick { list, watched, first }

/// «Más opciones» de un título fuera del catálogo (OK mantenido, MENU o toque
/// largo): Mi lista y visto. Lo mismo que ofrece la rejilla del catálogo.
abstract final class TitleMenu {
  static bool _open = false;

  /// [origin] es la lista del título; null = la activa. [favoriteIds]: si ya
  /// está en Mi lista, TODAS sus filas (el mismo título puede estar guardado
  /// desde dos listas, y quitar una sola lo dejaría a la vista). [onMoveFirst]:
  /// ofrece «Mover al principio».
  static Future<void> show(
    BuildContext tile,
    ContentItem item, {
    Playlist? origin,
    List<String>? favoriteIds,
    Future<void> Function()? onMoveFirst,
  }) =>
      _once(() async {
        final playlist = origin ?? AppState.currentPlaylist;
        if (playlist == null) return;
        final favorites = FavoritesRepository();
        final series = item.contentType == ContentType.series;
        CatalogRepository? catalog;
        var watched = false;
        var saved = favoriteIds != null;
        try {
          if (!saved) {
            saved = await _as(playlist,
                () => favorites.isFavorite(item.id, item.contentType));
          }
          if (item.contentType != ContentType.liveStream) {
            final repo = CatalogRepository(playlist: playlist, series: series);
            final entry = (await repo.entriesById([item.id]))[item.id];
            // Sin fila en el catálogo no hay dónde marcarlo.
            if (entry != null) {
              catalog = repo;
              watched = entry.watched;
            }
          }
        } catch (_) {
          // Sin estado se ofrece lo básico.
        }
        if (!tile.mounted) return;
        final loc = tile.loc;
        final overlay = Navigator.of(tile).overlay!.context;
        final pick = await remoteNavigable(tile, () => showRensiMenu<_Pick>(tile, title: displayName(item), items: [
          _listItem(tile, saved),
          if (catalog != null)
            RensiMenuItem(
              label: watched ? loc.cat_mark_unwatched : loc.cat_mark_watched,
              icon: watched ? RensiIcons.watchedOn : RensiIcons.watched,
              value: _Pick.watched,
            ),
          if (onMoveFirst != null)
            RensiMenuItem(
              label: loc.nav_move_first,
              icon: RensiIcons.sort,
              value: _Pick.first,
            ),
        ]));
        if (pick == null) return;
        var inTrakt = false;
        if (pick == _Pick.watched && watched) {
          // Desde el navegador: la tarjeta pudo irse al recargarse el Inicio.
          if (!overlay.mounted) return;
          final answer = await askTraktUnmark(
              overlay,
              () => series
                  ? catalog!.seriesRows(item.id)
                  : catalog!.movieRows(item));
          if (answer == null) return;
          inTrakt = answer.inTrakt;
        }
        var ok = true;
        try {
          switch (pick) {
            case _Pick.list when favoriteIds != null:
              await favorites.removeFavorites(favoriteIds);
            case _Pick.list:
              await _as(playlist, () => favorites.toggleFavorite(item));
            case _Pick.watched:
              if (series) {
                ok = await catalog!.setSeriesWatched(item.id, !watched,
                    inTrakt: inTrakt);
              } else {
                await catalog!.setMovieWatched(item, !watched,
                    inTrakt: inTrakt);
              }
              EventBus().emit('history_changed', null);
            case _Pick.first:
              await onMoveFirst!();
              return; // se ve en la propia lista
          }
        } catch (_) {
          ok = false;
        }
        if (!overlay.mounted) return;
        _report(
            overlay,
            !ok
                ? null
                : switch (pick) {
                    _Pick.list =>
                      saved ? loc.cat_toast_removed : loc.cat_toast_added,
                    _Pick.watched => watched
                        ? loc.cat_toast_unwatched
                        : loc.cat_toast_watched,
                    _Pick.first => '',
                  });
      });

  /// Un título de TMDb que no está en ninguna lista: solo se guarda o se quita.
  static Future<void> showWish(
    BuildContext tile,
    TmdbSearchResult title, {
    Future<bool> Function()? toggle,
  }) =>
      _once(() async {
        final saved = await TmdbWishlistService.contains(title);
        if (!tile.mounted) return;
        final loc = tile.loc;
        final overlay = Navigator.of(tile).overlay!.context;
        final pick = await remoteNavigable(tile, () => showRensiMenu<_Pick>(tile,
            title: title.title, items: [_listItem(tile, saved)]));
        if (pick == null) return;
        bool? now;
        try {
          now = await (toggle ?? () => TmdbWishlistService.toggle(title))();
        } catch (_) {
          // Se avisa abajo.
        }
        if (!overlay.mounted) return;
        _report(overlay,
            now == null || now == saved
                ? null
                : now
                    ? loc.cat_toast_added
                    : loc.cat_toast_removed);
      });

  static RensiMenuItem<_Pick> _listItem(BuildContext context, bool saved) =>
      RensiMenuItem(
        label: saved ? context.loc.cat_remove_list : context.loc.cat_add_list,
        icon: saved ? RensiIcons.myListOn : RensiIcons.myList,
        value: _Pick.list,
      );

  static void _report(BuildContext context, String? done) => RensiToast.show(
      context, done ?? context.loc.cat_toast_failed,
      isError: done == null);

  static Future<void> _once(Future<void> Function() action) async {
    if (_open) return;
    _open = true;
    try {
      await action();
    } finally {
      _open = false;
    }
  }

  /// Los favoritos se guardan en la lista activa: se presta la de este título
  /// mientras se consulta o se escribe.
  static Future<T> _as<T>(
      Playlist playlist, Future<T> Function() action) async {
    final active = AppState.currentPlaylist;
    if (active?.id == playlist.id) return action();
    AppState.currentPlaylist = playlist;
    try {
      return await action();
    } finally {
      if (identical(AppState.currentPlaylist, playlist)) {
        AppState.currentPlaylist = active;
      }
    }
  }
}
