import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/controllers/catalog_load.dart';
import 'package:rensi_iptv/controllers/iptv_controller.dart';
import 'package:rensi_iptv/controllers/m3u_controller.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/api_configuration_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/iptv_repository.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/backup/backup_collector.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/m3u_parser.dart';
import 'package:rensi_iptv/services/player_state.dart' as app;
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/drive/drive_link.dart';

/// Primera sincronización que sigue mientras ya se usa la app.
///
/// La pantalla de carga entrega aquí su descarga con [adopt]. Al terminar, el
/// Inicio registrado con [addListener] recarga sus filas; si no hay ninguno, un
/// aviso ofrece abrirlo de nuevo. Si la app se cierra a medias, [resume] la
/// repite en el siguiente arranque.
class CatalogSync {
  CatalogSync._();
  static final CatalogSync instance = CatalogSync._();

  final Set<Future<void> Function(String playlistId)> _homes = {};
  String? _running;

  /// Reabre el Inicio de la lista; lo pone la pantalla de carga.
  void Function(Playlist playlist)? reopenHome;

  bool isRunning(String playlistId) => _running == playlistId;

  /// Lista cuyo catálogo está llegando, hasta que el Inicio ya lo ha leído.
  final ValueNotifier<String?> pending = ValueNotifier(null);

  /// La última que no se pudo completar. Se fija antes de avisar [pending].
  String? _failed;
  bool hasFailed(String playlistId) => _failed == playlistId;

  /// Un Inicio que sabe recargarse solo cuando llega el catálogo completo.
  void addListener(Future<void> Function(String playlistId) onReady) =>
      _homes.add(onReady);
  void removeListener(Future<void> Function(String playlistId) onReady) =>
      _homes.remove(onReady);

  /// Las M3U de archivo no se pueden repetir si la app se cierra a medias.
  static bool canContinue(Playlist playlist) => !isFilePlaylist(playlist);

  /// Sigue con [result], ya en marcha, sin pantalla. Se queda con [load].
  Future<void> adopt(
    Playlist playlist,
    CatalogLoad load,
    Future<bool> result,
  ) async {
    _running = playlist.id;
    _failed = null;
    pending.value = playlist.id;
    await UserPreferences.setFirstSyncPending(playlist.id);
    await UserPreferences.setLastPlaylist(playlist.id);
    // Cuenta como fresca desde ya: el refresco automático del Inicio bajaría lo
    // mismo a la vez. Si se corta, [resume] o ese refresco la completan.
    await UserPreferences.setLastSync(playlist.id, DateTime.now());
    unawaited(_finish(playlist, load, result));
  }

  Future<void> _finish(
    Playlist playlist,
    CatalogLoad load,
    Future<bool> result,
  ) async {
    try {
      await _settle(playlist, load, result);
    } finally {
      if (pending.value == playlist.id && _running != playlist.id) {
        pending.value = null;
      }
    }
  }

  Future<void> _settle(
    Playlist playlist,
    CatalogLoad load,
    Future<bool> result,
  ) async {
    var complete = false;
    try {
      complete = await result;
    } catch (_) {
      // Se trata como cualquier descarga cortada.
    }
    load.dispose();
    if (_running == playlist.id) _running = null;
    if (!complete) _failed = playlist.id;
    await UserPreferences.setLastSync(
      playlist.id,
      complete ? DateTime.now() : DateTime.fromMillisecondsSinceEpoch(0),
    );
    if (complete) {
      if (await UserPreferences.getFirstSyncPending() == playlist.id) {
        await UserPreferences.setFirstSyncPending('');
      }
    }
    // Recargar filas o avisar encima de un vídeo daría un tirón.
    while (app.PlayerState.isPlayerActive) {
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    if (AppState.currentPlaylist?.id != playlist.id) return;
    if (!complete) return _tell((loc) => loc.dia_sync_failed, isError: true);
    // El controlador de M3U ya lo avisa por su cuenta.
    if (playlist.type == PlaylistType.xtream) {
      EventBus().emit('catalogue_changed', null);
    }
    if (_homes.isEmpty) {
      return _tell((loc) => loc.dia_sync_done, open: playlist);
    }
    for (final home in _homes.toList()) {
      await home(playlist.id);
    }
    _tell((loc) => loc.dia_sync_done);
  }

  void _tell(
    String Function(AppLocalizations loc) message, {
    bool isError = false,
    Playlist? open,
  }) {
    final context = appNavigatorKey.currentState?.overlay?.context;
    final loc = context == null || !context.mounted
        ? null
        : AppLocalizations.of(context);
    if (loc == null) return;
    final reopen = reopenHome;
    RensiToast.show(
      context!,
      message(loc),
      isError: isError,
      icon: isError ? null : RensiIcons.check,
      actionLabel: open == null || reopen == null ? null : loc.dia_view,
      onAction: open == null || reopen == null ? null : () => reopen(open),
    );
  }

  /// Al arrancar con [playlist]: repite la sincronización que quedó a medias.
  Future<void> resume(Playlist playlist) async {
    if (_running != null ||
        await UserPreferences.getFirstSyncPending() != playlist.id) {
      return;
    }
    final load = await _loadFor(playlist);
    if (load != null) await adopt(playlist, load, load.loadAllData());
  }

  Future<CatalogLoad?> _loadFor(Playlist playlist) async {
    if (playlist.lacksAccess) return null;
    if (playlist.type == PlaylistType.xtream) {
      return IptvController(
        IptvRepository(
          ApiConfig(
            baseUrl: playlist.url ?? '',
            username: playlist.username ?? '',
            password: playlist.password ?? '',
          ),
          playlist.id,
        ),
        true,
      );
    }
    if (DriveLink.isSource(playlist) || !canContinue(playlist)) return null;
    try {
      final items = await compute(M3uParser.parseM3uUrl, {
        'id': playlist.id,
        'url': playlist.url ?? '',
      });
      if (items.isEmpty) return null;
      // Lo guardado a medias se sustituye, ya con lo nuevo en la mano. De las
      // categorías y series se ocupa el controlador, que conserva sus ids.
      await getIt<AppDatabase>().deleteAllM3uItems(playlist.id);
      return M3uController(
        playlistId: playlist.id,
        m3uItems: items,
        refreshAll: true,
      );
    } catch (_) {
      return null; // Sin red: se intentará en el próximo arranque.
    }
  }
}
