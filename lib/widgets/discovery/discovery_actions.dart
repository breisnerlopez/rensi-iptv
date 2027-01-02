import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/utils/provider_title.dart';
import 'package:rensi_iptv/controllers/watch_history_controller.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/discovery/discovery_service.dart';
import 'package:rensi_iptv/services/global_search_service.dart';
import 'package:rensi_iptv/utils/navigate_by_content_type.dart';

/// Lo que pasa al pulsar una tarjeta de descubrimiento, igual desde el Inicio de
/// la TV, el del móvil y las fichas. Vuelve cuando se cierra lo que se abrió.
class DiscoveryActions {
  DiscoveryActions({DiscoveryService? service})
      : service = service ?? DiscoveryService.instance;
  final DiscoveryService service;

  /// Reproduce el episodio, o abre la ficha si no se conocen los episodios.
  Future<void> openUpNext(BuildContext context, UpNextItem item) async {
    final history = item.toWatchHistory();
    if (history == null) return openSeries(context, item.version);
    if (!await _allowed(context, item.version.categoryId)) return;
    await service.preparePlayback(item);
    if (!context.mounted) return;
    final ok = await _within(item.version.playlist,
        () => WatchHistoryController().playContent(context, history));
    if (!ok && context.mounted) {
      _gone(context);
      service.refresh();
    }
  }

  /// El primer episodio nuevo si se sabe cuál es; si no, la ficha. Mirarlo quita
  /// la tarjeta de «Actualizada»: ya se sabe qué había.
  Future<void> openNew(BuildContext context, NewEpisodesItem item) async {
    await openSeries(context, item.version);
    if (item.episodes.isEmpty) await service.dismissNew(item);
  }

  Future<void> openSeries(BuildContext context, SeriesVersion v) =>
      _open(context, v.playlist, () => service.resolveSeries(v));

  Future<void> openEntry(BuildContext context, CatalogEntry e,
          {required bool series}) =>
      _open(context, e.playlist, () => service.resolve(e, series: series));

  /// Pulsación larga en «Siguiente por ver».
  Future<void> upNextMenu(BuildContext context, UpNextItem item) async {
    final l = context.loc;
    final choice = await remoteNavigable(context, () => showRensiMenu<int>(context, title: catalogTitle(item.version.name, item.title), items: [
      if (item.episode != null)
        RensiMenuItem(value: 0, label: l.dsc_play, icon: RensiIcons.play),
      RensiMenuItem(value: 1, label: l.dsc_go_to_series, icon: RensiIcons.info),
      RensiMenuItem(value: 2, label: l.dsc_remove, icon: RensiIcons.close),
    ]));
    if (!context.mounted) return;
    switch (choice) {
      case 0:
        await openUpNext(context, item);
      case 1:
        await openSeries(context, item.version);
      case 2:
        // Antes de quitarla: la tarjeta, y con ella este contexto, desaparece.
        // En la TV un aviso no puede llevar acción.
        final tv = RensiMetrics.of(context).isTv;
        RensiToast.show(
          context,
          l.dsc_removed(catalogTitle(item.version.name, item.title)),
          actionLabel: tv ? null : l.dsc_undo,
          onAction: tv ? null : () => service.undoDismiss(item),
        );
        await service.dismiss(item);
    }
  }

  Future<void> newMenu(BuildContext context, NewEpisodesItem item) async {
    final l = context.loc;
    final choice = await remoteNavigable(context, () => showRensiMenu<int>(context, title: catalogTitle(item.version.name, item.title), items: [
      RensiMenuItem(value: 1, label: l.dsc_go_to_series, icon: RensiIcons.info),
      RensiMenuItem(value: 2, label: l.dsc_remove, icon: RensiIcons.close),
    ]));
    if (choice == 2) await service.dismissNew(item);
    if (choice == 1 && context.mounted) await openNew(context, item);
  }

  /// «Avisarme»: aquí, y no al arrancar, es donde se pide el permiso.
  Future<void> enableNotifications(BuildContext context) async {
    final ok = await service.setNotifications(true);
    if (!context.mounted) return;
    RensiToast.show(
        context, ok ? context.loc.dsc_notify_on : context.loc.dsc_notify_denied,
        isError: !ok);
  }

  // ── Interno ───────────────────────────────────────────────────────────────

  Future<bool> _allowed(BuildContext context, String? category) =>
      parentalAllowsCategory(context, category);

  Future<void> _open(
    BuildContext context,
    Playlist playlist,
    Future<ContentItem?> Function() resolve,
  ) =>
      _within(playlist, () async {
        final item = await resolve();
        if (!context.mounted) return;
        if (item == null) return _gone(context);
        await navigateByContentType(context, item);
      });

  /// Las pantallas leen la lista activa de [AppState]. Lo de otra lista se abre
  /// apuntando allí y, al volver, se deja como estaba, salvo que el usuario haya
  /// cambiado de lista entre tanto.
  Future<T> _within<T>(Playlist playlist, Future<T> Function() body) async {
    final active = AppState.currentPlaylist;
    if (active?.id == playlist.id) return body();
    final search = GlobalSearchService()..repointTo(playlist);
    try {
      return await body();
    } finally {
      if (active != null && AppState.currentPlaylist?.id == playlist.id) {
        search.repointTo(active);
      }
    }
  }

  void _gone(BuildContext context) =>
      RensiToast.show(context, context.loc.dsc_gone, isError: true);
}
