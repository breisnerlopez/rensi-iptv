import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/database/database.dart' show Download;
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/fichas_icons.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/navigation/mobile/share_title.dart';
import 'package:rensi_iptv/redesign/search_redesign.dart';
import 'package:rensi_iptv/repositories/favorites_repository.dart';
import 'package:rensi_iptv/screens/detail/detail_match.dart';
import 'package:rensi_iptv/screens/detail/detail_services.dart';
import 'package:rensi_iptv/screens/detail/detail_widgets.dart';
import 'package:rensi_iptv/screens/series/series_screen.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/download_service.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';
import 'package:rensi_iptv/utils/get_playlist_type.dart';
import 'package:rensi_iptv/utils/navigate_by_content_type.dart';
import 'package:rensi_iptv/widgets/download_button.dart';
import 'package:rensi_iptv/widgets/groups/group_detail_hook.dart';

/// Acciones que comparten la ficha de película y la de serie: Mi lista,
/// tráiler, reproductor externo, descargas, reparto y deshacer.
mixin DetailActions<T extends StatefulWidget> on State<T> {
  ContentItem get detailItem;
  String get detailTitle;

  bool favorite = false;

  /// Claves de YouTube por orden, con lo que se sepa hasta ahora.
  List<String> get trailerKeys;
  bool get trailersLoading;
  int? get trailerYear;

  static const _trailerTooShort = Duration(seconds: 30);
  bool _trailerBusy = false;
  final Set<String> _badTrailers = {};
  ({String key, Stopwatch since})? _trailerOpened;

  StreamSubscription<dynamic>? _favoritesSub;

  /// Filas del historial tal como estaban antes del último cambio en bloque.
  /// Null = no hay nada que deshacer. Reproducir lo anula: lo que se vea después
  /// ya no es de aquel cambio.
  HistoryUndo? undo;

  /// «Mi grupo»: este título puede recomendarse (hay grupo y no es privado).
  bool _groupAllowed = false;
  VoidCallback? _groupWatch;

  Future<bool> _refreshGroup() async {
    final ok = await groupAllows(detailItem);
    if (mounted && ok != _groupAllowed) setState(() => _groupAllowed = ok);
    return ok;
  }

  void initDetailActions() {
    _refreshFavorite();
    unawaited(_refreshGroup());
    _groupWatch = watchGroupAllows(_refreshGroup);
    _favoritesSub = EventBus()
        .on<dynamic>('favorites_changed')
        .listen((_) => _refreshFavorite());
  }

  void disposeDetailActions() {
    _favoritesSub?.cancel();
    _groupWatch?.call();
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

  /// Corrige a mano con qué título de TMDb se rellena la ficha. Cierto si cambió.
  Future<bool> fixMatch(TmdbMediaType type, int? current) async {
    final services = DetailServices.instance;
    final manual = await services.manualMatch(detailItem);
    if (!mounted) return false;
    final choice = await showFixMatch(
      context,
      title: detailTitle,
      type: type,
      current: current,
      manual: manual != null,
    );
    if (choice == null || !mounted) return false;
    try {
      await services.setManualMatch(detailItem, choice.tmdbId);
    } catch (_) {
      if (mounted) toast(context.loc.fic_action_failed, error: true);
      return false;
    }
    if (mounted) toast(context.loc.fic_fix_done);
    return mounted;
  }

  /// Prueba los vídeos por orden y, si ninguno sirve, busca el título en YouTube.
  /// La app de YouTube no avisa de un vídeo bloqueado por región o edad: quien
  /// vuelve enseguida y pulsa otra vez recibe el siguiente.
  Future<void> openTrailer() async {
    if (_trailerBusy) return;
    _trailerBusy = true;
    try {
      final services = DetailServices.instance;
      final tv = RensiFormFactor.of(context).isTv;
      final last = _trailerOpened;
      _trailerOpened = null;
      if (last != null && last.since.elapsed < _trailerTooShort) {
        _badTrailers.add(last.key);
      }
      // Recién abierta la ficha, TMDb aún puede estar contestando: antes de
      // rendirse se le espera un poco.
      var waits = 15; // de 200 ms: 3 s
      while (true) {
        final key = trailerKeys
            .where((k) => !_badTrailers.contains(k))
            .firstOrNull;
        if (key == null) {
          if (!trailersLoading || waits-- == 0) break;
          await Future<void>.delayed(const Duration(milliseconds: 200));
          if (!mounted) return;
          continue;
        }
        final gone = await services.trailerGone(key);
        if (!mounted) return;
        if (!gone && await services.openTrailer(key, tv: tv)) {
          _trailerOpened = (key: key, since: Stopwatch()..start());
          return;
        }
        if (!mounted) return;
        _badTrailers.add(key);
      }
      _badTrailers.clear();
      final query = [detailTitle, ?trailerYear, context.loc.trailer].join(' ');
      final ok = await services.searchTrailer(query, tv: tv);
      if (!ok && mounted) toast(context.loc.fic_trailer_failed, error: true);
    } finally {
      _trailerBusy = false;
    }
  }

  Future<void> openExternal(ContentItem item, String title) async {
    try {
      await DetailServices.instance.openExternal(item, title);
    } catch (e) {
      debugPrint('Reproductor externo: ${scrubCredentials(e)}');
      if (mounted) toast(context.loc.external_player_failed, error: true);
    }
  }

  /// «Compartir» del menú Más. En TV no hay con quién.
  List<DetailMenuItem> shareItem({
    required int? year,
    required bool series,
    required int? tmdbId,
  }) => [
    if (!RensiFormFactor.of(context).isTv)
      DetailMenuItem(
        id: 'compartir',
        icon: RensiIcons.share,
        label: context.loc.mov_share,
        onSelected: () => shareTitle(
          context,
          title: detailTitle,
          year: year,
          series: series,
          tmdbId: tmdbId,
        ),
      ),
  ];

  /// «Recomendar al grupo» del menú Más. Vacío sin grupo o con la función
  /// apagada: ver `lib/widgets/groups/group_detail_hook.dart`.
  List<DetailMenuItem> groupItem({
    required bool series,
    required int? tmdbId,
    required int? year,
    TmdbDetailResult? tmdb,
  }) {
    // Para la próxima vez que se abra el menú: un bloqueo pudo cambiar.
    unawaited(_refreshGroup());
    return groupMenuItems(
    context,
    recheck: _refreshGroup,
    allowed: _groupAllowed,
    series: series,
    tmdbId: tmdbId,
    year: year,
    fallbackTitle: detailTitle,
    tmdb: tmdb,
  );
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

  /// Abre un título parecido u otra versión, con el mismo control parental que
  /// cualquier otra entrada.
  Future<void> openSimilar(ContentItem item) async {
    if (!isM3u || item.contentType != ContentType.series) {
      return navigateByContentType(context, item);
    }
    // Una serie M3U no trae su `m3uItem`: el enrutador la trataría como un
    // archivo y no sabría su categoría, que está en la base.
    final category = await DetailServices.instance.m3uSeriesCategory(item.id);
    if (!mounted || !await parentalAllowsCategory(context, category)) return;
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => SeriesScreen(contentItem: item)),
    );
  }

  /// Cambia el historial, guarda cómo deshacerlo y avisa.
  Future<bool> changeHistory({
    List<WatchHistory> save = const [],
    List<String> delete = const [],
    required HistoryUndo undoTo,
    required String message,
    HistoryChange change = HistoryChange.mark,
    bool inTrakt = false,
  }) async {
    try {
      await DetailServices.instance
          .applyHistory(
              save: save, delete: delete, change: change, inTrakt: inTrakt);
      undoTo.written.addAll({for (final h in save) h.streamId: h});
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
      // Otra pantalla (o el móvil, por sincronización) pudo escribir después:
      // solo se tocan las filas que siguen como las dejó el cambio.
      final now = await DetailServices.instance.historyOf({
        ...u.delete,
        for (final h in u.restore) h.streamId,
      });
      bool untouched(String key) => sameHistory(now[key], u.written[key]);
      await DetailServices.instance.applyHistory(
        save: [
          for (final h in u.restore)
            if (untouched(h.streamId)) h,
        ],
        delete: [
          for (final key in u.delete)
            if (untouched(key)) key,
        ],
        change: HistoryChange.undo,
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
  HistoryUndo({this.restore = const [], this.delete = const []});
  final List<WatchHistory> restore;
  final List<String> delete;

  /// Lo que escribió el cambio, por clave. Sin entrada = la borró.
  final Map<String, WatchHistory> written = {};
}

/// Misma fila, con la precisión de segundos con que la base guarda las fechas.
bool sameHistory(WatchHistory? a, WatchHistory? b) {
  if (a == null || b == null) return a == null && b == null;
  int seconds(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;
  return a.watchDuration == b.watchDuration &&
      a.totalDuration == b.totalDuration &&
      seconds(a.lastWatched) == seconds(b.lastWatched);
}
