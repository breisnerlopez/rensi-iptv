import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';
import 'package:rensi_iptv/controllers/watch_history_controller.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/screens/m3u/m3u_data_loader_screen.dart';
import 'package:rensi_iptv/screens/m3u/m3u_home_screen.dart';
import 'package:rensi_iptv/screens/playlist_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_data_loader_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_home_screen.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/catalog_sync.dart';
import 'package:rensi_iptv/services/playlist_problem.dart';
import 'package:rensi_iptv/services/cast/standalone_consent_store.dart';
import 'package:rensi_iptv/services/epg_refresh_service.dart';
import 'package:rensi_iptv/services/m3u_parser.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/recent_searches_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/utils/get_playlist_type.dart';
import 'package:rensi_iptv/utils/picker_helper.dart';
import 'package:rensi_iptv/utils/show_loading_dialog.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';

import 'category_settings_section.dart';
import 'parental_visit_scope.dart';
import 'settings_store.dart';
import 'package:rensi_iptv/services/drive/drive_link.dart';
import 'package:rensi_iptv/screens/drive/drive_library_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_ui.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';

Future<T?> pushSettingsPage<T>(BuildContext context, Widget page) =>
    Navigator.of(context).push<T>(MaterialPageRoute(builder: (_) => page));

/// La app vuelve a empezar en [page]: debajo no queda nada de lo anterior.
void _restartAt(BuildContext context, Widget page) =>
    Navigator.of(context).pushAndRemoveUntil<void>(
        MaterialPageRoute(builder: (_) => page), (_) => false);

/// Pregunta antes de algo que no se puede deshacer. El foco empieza en
/// «Cancelar».
Future<bool> confirmDestructive(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
}) async =>
    await showRensiDialog<bool>(
      context,
      title: title,
      message: message,
      actions: [
        RensiDialogAction(label: context.loc.cancel, value: false),
        RensiDialogAction(
          label: action,
          value: true,
          style: RensiButtonStyle.destructive,
        ),
      ],
    ) ??
    false;

// ── Fuentes ─────────────────────────────────────────────────────────────────

Future<void> openPlaylists(BuildContext context, SettingsStore store) async {
  if (!await parentalAllows(context, ParentalScope.sources)) return;
  if (!context.mounted) return;
  // Encima de Ajustes: ATRÁS vuelve aquí. Elegir otra lista reinicia la app.
  await pushSettingsPage<void>(context, const PlaylistScreen(fromSettings: true));
  await store.load();
}

Future<void> refreshContents(BuildContext context, SettingsStore store) async {
  final playlist = AppState.currentPlaylist;
  if (playlist == null) return;
  if (CatalogSync.instance.isRunning(playlist.id)) {
    RensiToast.show(context, context.loc.dat_refresh_running);
    return;
  }
  if (DriveLink.isSource(playlist)) {
    await _refreshDrive(context, playlist);
  } else if (isXtreamCode) {
    await pushSettingsPage<void>(
      context,
      XtreamCodeDataLoaderScreen(
          playlist: playlist, refreshAll: true, overApp: true),
    );
    await store.load();
  } else if (isM3u) {
    await _refreshM3u(context);
  }
}

/// Vuelve a recorrer las carpetas de Drive. Un fallo deja el catálogo como está.
Future<void> _refreshDrive(BuildContext context, Playlist playlist) async {
  final loc = context.loc;
  final navigator = Navigator.of(context, rootNavigator: true);
  final service = await DriveService.instance();
  await service.library.load();
  if (!context.mounted) return;
  if (!service.libraryReady || service.library.folders.isEmpty) {
    if (!await parentalAllows(context, ParentalScope.sources) ||
        !context.mounted) {
      return;
    }
    await pushSettingsPage<void>(context, const DriveSourceScreen());
    return;
  }
  var open = true;
  unawaited(showLoadingDialog(context, loc.drv_opening)
      .then((_) => open = false));
  await service.library.reindex();
  // Con el aviso cerrado se sigue donde se está: el catálogo ya se ha avisado.
  if (!open) return;
  navigator.pop();
  if (!context.mounted) return;
  final error = service.library.error;
  if (error != null) {
    RensiToast.show(
        context, '${driveErrorText(loc, error.error)} ${loc.dat_catalogue_kept}',
        isError: true);
    return;
  }
  _restartAt(context, M3UHomeScreen(playlist: playlist));
}

Future<void> _refreshM3u(BuildContext context) async {
  final loc = context.loc;
  final playlist = AppState.currentPlaylist!;
  final old = AppState.m3uItems ?? const <M3uItem>[];
  final List<M3uItem>? fresh;
  final url = playlist.url ?? '';
  final remote = url.startsWith('http');
  final navigator = Navigator.of(context, rootNavigator: true);
  // ATRÁS cierra el aviso: a partir de ahí, cerrar algo sería cerrar la pantalla
  // de debajo.
  var open = true;
  void showProgress() => unawaited(
      showLoadingDialog(context, loc.loading_m3u).then((_) => open = false));
  if (remote) {
    showProgress();
    fresh = await _parsed(() => compute(
        M3uParser.parseM3uUrl, {'id': playlist.id, 'url': url}));
  } else {
    final Uint8List? bytes;
    try {
      bytes = (await pickFileBytes(
        context: context,
        title: loc.refresh_contents,
        extensions: const ['m3u', 'm3u8'],
      ))
          ?.bytes;
    } catch (_) {
      if (context.mounted) {
        RensiToast.show(context, loc.file_selection_error, isError: true);
      }
      return;
    }
    if (bytes == null || !context.mounted) return;
    showProgress();
    fresh = await _parsed(() => compute(M3uParser.parseM3uBytes,
        <String, Object>{'id': playlist.id, 'bytes': bytes!}));
  }
  final offline = fresh == null && remote && await isDeviceOffline();
  // Con el aviso cerrado se ha cancelado: nada se ha borrado todavía.
  if (!open) return;
  if (fresh == null || fresh.isEmpty) {
    // Una descarga fallida no puede dejar la lista vacía.
    navigator.pop();
    if (!context.mounted) return;
    final why = fresh != null || !remote
        ? loc.dat_m3u_empty
        : offline
            ? loc.dat_offline
            : loc.dat_panel_down;
    RensiToast.show(context, '$why ${loc.dat_catalogue_kept}', isError: true);
    return;
  }
  if (!context.mounted) return;
  final items = keepM3uItemIds(oldItems: old, newItems: fresh);
  await getIt<AppDatabase>().deleteAllM3uItems(playlist.id);
  if (!context.mounted) return;
  _restartAt(
      context, M3uDataLoaderScreen(playlist: playlist, m3uItems: items));
}

/// Null si no se pudo descargar o leer.
Future<List<M3uItem>?> _parsed(Future<List<M3uItem>> Function() parse) async {
  try {
    return await parse();
  } catch (_) {
    return null;
  }
}

/// Da a cada elemento recién leído el id que ya tenía (misma dirección y mismo
/// nombre, en orden de aparición): favoritos e historial apuntan a ese id. Con
/// [byName], también a lo que cambió de dirección: ver [_matchChanged].
List<M3uItem> keepM3uItemIds({
  required List<M3uItem> oldItems,
  required List<M3uItem> newItems,
  bool byName = false,
}) {
  String keyOf(M3uItem i) => '${i.url}|||${i.name}';
  final ids = <String, List<String>>{};
  for (final item in oldItems) {
    (ids[keyOf(item)] ??= []).add(item.id);
  }
  final used = <String, int>{};
  final kept = [
    for (final item in newItems)
      () {
        final key = keyOf(item);
        final n = used[key] ?? 0;
        final known = ids[key];
        if (known == null || n >= known.length) return item;
        used[key] = n + 1;
        return item.copyWith(id: known[n]);
      }(),
  ];
  if (!byName) return kept;

  return _matchChanged(oldItems, newItems, kept);
}

/// Empareja lo que cambió de dirección al cambiar la clave, de la pista más
/// segura a la menos. Lo que admita más de una pareja se queda sin enlazar.
List<M3uItem> _matchChanged(
  List<M3uItem> oldItems,
  List<M3uItem> newItems,
  List<M3uItem> kept,
) {
  final oldIds = {for (final o in oldItems) o.id};
  // Posición en la lista nueva → id que ya tenía.
  final ids = {
    for (final (n, i) in kept.indexed)
      if (oldIds.contains(i.id)) n: i.id,
  };
  final taken = ids.values.toSet();

  Map<Object, List<int>> group(
      List<M3uItem> items, Object? Function(M3uItem) keyOf) {
    final out = <Object, List<int>>{};
    for (final (n, item) in items.indexed) {
      if (keyOf(item) case final key?) (out[key] ??= []).add(n);
    }
    return out;
  }

  void match(Object? Function(M3uItem) keyOf, {bool byPosition = false}) {
    final before = group(oldItems, keyOf);
    group(newItems, keyOf).forEach((key, now) {
      final was = before[key];
      if (was == null || was.length != now.length) return;
      if (was.length > 1) {
        if (!byPosition) return;
        // Si a alguno lo distingue su dirección, el orden no dice nada.
        if (now.any(ids.containsKey) ||
            was.any((n) => taken.contains(oldItems[n].id))) {
          return;
        }
      }
      for (final (k, n) in now.indexed) {
        final id = oldItems[was[k]].id;
        if (!ids.containsKey(n) && taken.add(id)) ids[n] = id;
      }
    });
  }

  String? name(M3uItem i) => (i.name ?? '').isEmpty ? null : i.name;
  // Lo que no cambia con la clave: el número del vídeo, al final de la ruta.
  final files = {
    for (final i in oldItems.followedBy(newItems)) i.url: _streamFile(i.url),
  };
  match((i) => switch ((name(i), files[i.url])) {
        (final n?, final f?) => (i.contentType, n, i.groupTitle, f.file),
        _ => null,
      });
  match((i) => switch ((name(i), files[i.url])) {
        (final n?, final f?) => (i.contentType, n, f.file),
        _ => null,
      });
  match((i) => name(i) == null ? null : (i.contentType, i.name));
  // Renombrado: mismo número y mismo servidor; en otro sería otro vídeo.
  match((i) => switch (files[i.url]) {
        final f? => (i.contentType, f.host, f.file),
        _ => null,
      });
  match((i) => name(i) == null ? null : (i.contentType, i.name, i.groupTitle),
      byPosition: true);

  return [
    for (final (n, item) in newItems.indexed)
      ids[n] == null ? item : item.copyWith(id: ids[n]),
  ];
}

final _numbered = RegExp(r'^\d+(\.\w+)?$');

({String host, String file})? _streamFile(String url) {
  final uri = Uri.tryParse(url);
  final file = uri?.pathSegments.lastOrNull;
  return uri == null || file == null || !_numbered.hasMatch(file)
      ? null
      : (host: uri.host.toLowerCase(), file: file);
}

Future<void> openCategories(BuildContext context, SettingsStore store) async {
  final playlist = AppState.currentPlaylist;
  if (playlist == null) return;
  // Mostrar una categoría oculta o quitarle el candado es cosa de quien tiene
  // el PIN: el plazo tras haberlo dado para ver algo no vale.
  if (!await confirmParentalPin(context) || !context.mounted) return;
  final changed = await pushSettingsPage<bool>(
      context, CategorySettingsScreen(playlist: playlist));
  if (changed != true || !context.mounted) return;
  // Avisa antes de irse: si no, volver al inicio parece un fallo.
  RensiToast.show(context, context.loc.aju_categories_applied,
      icon: RensiIcons.check);
  // El catálogo se vuelve a montar con lo guardado; no hace falta descargarlo.
  _restartAt(
    context,
    isM3u
        ? M3UHomeScreen(playlist: playlist)
        : XtreamCodeHomeScreen(playlist: playlist),
  );
}

// ── Guía ────────────────────────────────────────────────────────────────────

Future<void> refreshGuide(BuildContext context, SettingsStore store) async {
  if (store.epgRefreshing) return;
  final loc = context.loc;
  final url = store.value('xmltv_url', '') as String;
  final source = AppState.currentPlaylist?.id;
  store
    ..epgRefreshing = true
    ..refresh();
  int? programmes;
  try {
    if (url.isNotEmpty && source != null) {
      programmes = await EpgRefreshService(getIt<AppDatabase>())
          .refreshFromXmltv(url, source);
    }
  } catch (_) {
    // Se dice abajo.
  }
  store
    ..epgRefreshing = false
    ..refresh();
  if (!context.mounted) return;
  RensiToast.show(
    context,
    programmes == null ? loc.epg_refresh_failed : loc.epg_refreshed(programmes),
    isError: programmes == null,
  );
}

// ── Control parental ────────────────────────────────────────────────────────

Future<void> changePin(BuildContext context, SettingsStore store) async {
  if (store.savingPin) return;
  final visit = ParentalVisitScope.of(context);
  if (!await confirmParentalPin(context) || !context.mounted) return;
  final pin = await showNewParentalPinDialog(context);
  if (pin == null) return;
  final since = visit?.stamp;
  await store.savePin(pin);
  if (since != null) await visit!.open(since);
  if (context.mounted) RensiToast.show(context, context.loc.aju_pin_saved);
}

Future<void> removePin(BuildContext context, SettingsStore store) async {
  final loc = context.loc;
  if (!await confirmParentalPin(context) || !context.mounted) return;
  final sure = await confirmDestructive(
    context,
    title: loc.parental_remove_pin,
    message: loc.aju_remove_pin_body,
    action: loc.parental_remove_pin,
  );
  if (!sure) return;
  await ParentalService.instance.clearPin();
  // Un PIN nuevo no debe volver a proteger lo de antes sin preguntar.
  await parentalScopePref.write(const []);
  await store.reloadSecurity();
}

Future<void> lockNow(BuildContext context, SettingsStore store) async {
  ParentalService.instance.relock();
  RensiToast.show(context, context.loc.aju_locked_now);
  store.refresh();
  // Si lo protegido es la app entera, se cierra ya.
  await AppLock.check();
}

// ── Datos ───────────────────────────────────────────────────────────────────

Future<void> clearHistory(BuildContext context, SettingsStore store) async {
  final loc = context.loc;
  final sure = await confirmDestructive(
    context,
    title: loc.clear_all_history,
    message: loc.clear_all_history_confirmation,
    action: loc.aju_delete,
  );
  if (!sure || !context.mounted) return;
  if (!await showParentalPinDialog(context)) return;
  final history = WatchHistoryController();
  // Se dice cuál de las dos cosas pasó: aquí, no borrar en silencio es lo peor.
  var cleared = true;
  try {
    await history.clearAllHistory();
    await RecentSearchesService.clear();
  } catch (_) {
    cleared = false;
  } finally {
    history.dispose();
  }
  if (!context.mounted) return;
  RensiToast.show(
    context,
    cleared ? loc.history_cleared : loc.history_clear_failed,
    isError: !cleared,
  );
}

/// Quita a una TV el permiso para guardar las credenciales de una lista. El
/// borrado en la propia TV se envía la próxima vez que se conecte.
Future<void> forgetGrant(
  BuildContext context,
  SettingsStore store,
  ({String tvId, String providerId}) grant,
) async {
  final loc = context.loc;
  final sure = await confirmDestructive(
    context,
    title: loc.tv_standalone_revoke_action,
    message: loc.aju_forget_tv_body,
    action: loc.aju_forget,
  );
  if (!sure || !context.mounted) return;
  if (!await showParentalPinDialog(context)) return;
  await StandaloneConsentStore.revoke(grant.tvId, grant.providerId);
  await StandaloneConsentStore.markPendingWipe(grant.tvId, grant.providerId);
  await store.load();
}
