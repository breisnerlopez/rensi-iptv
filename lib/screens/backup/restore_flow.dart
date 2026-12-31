import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/controllers/active_playlist_controller.dart';
import 'package:rensi_iptv/controllers/locale_provider.dart';
import 'package:rensi_iptv/controllers/playlist_controller.dart';
import 'package:rensi_iptv/controllers/theme_provider.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/settings/settings_app_frame.dart';
import 'package:rensi_iptv/screens/m3u/m3u_data_loader_screen.dart';
import 'package:rensi_iptv/screens/playlist_screen.dart';
import 'package:rensi_iptv/services/backup/backup_collector.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/services/m3u_parser.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/utils/app_themes.dart';

import 'backup_widgets.dart';
import 'restore_preview_screen.dart';
import 'package:rensi_iptv/services/drive/drive_link.dart';

String backupErrorText(AppLocalizations loc, Object error) =>
    switch (error is BackupFormatException ? error.code : '') {
      'backup_passphrase_invalid' => loc.bak_err_password,
      'backup_passphrase_required' => loc.bak_password_needed,
      'backup_invalid_format' => loc.bak_err_format,
      'backup_corrupt' => loc.bak_err_corrupt,
      'backup_schema_unsupported' => loc.bak_err_newer,
      'backup_read_only' => loc.bak_err_read_only,
      'backup_url_invalid' ||
      'backup_url_too_large' ||
      'backup_url_http_error' ||
      'backup_url_fetch_failed' =>
        loc.bak_err_url,
      _ => loc.bak_err_restore,
    };

void showBackupMessage(BuildContext context, String text) =>
    RensiToast.show(context, text);

/// Pide la contraseña si hace falta, comprueba la copia y enseña lo que trae.
/// Desde ahí el usuario restaura o vuelve atrás. Devuelve true si se borró el
/// archivo.
Future<bool> reviewBackup(
  BuildContext context,
  Uint8List bytes, {
  Future<void> Function()? onDelete,
}) async {
  String? password;
  String? error;
  while (true) {
    if (BackupService.looksEncrypted(bytes)) {
      password = await askBackupPassword(context, error: error);
      if (password == null || !context.mounted) return false;
    }
    try {
      final preview = await withBackupProgress(
        context,
        password == null ? context.loc.bak_reading : context.loc.bak_opening,
        () => BackupService.previewBackupBytes(bytes, passphrase: password),
      );
      if (!context.mounted) return false;
      return await Navigator.of(context).push<bool>(
            MaterialPageRoute(
              builder: (_) => RestorePreviewScreen(
                bytes: bytes,
                password: password,
                preview: preview,
                onDelete: onDelete,
              ),
            ),
          ) ??
          false;
    } catch (e) {
      if (!context.mounted) return false;
      error = backupErrorText(context.loc, e);
      if (e is! BackupFormatException ||
          e.code != 'backup_passphrase_invalid') {
        showBackupMessage(context, error);
        return false;
      }
    }
  }
}

/// Descarga una copia de una dirección web y la enseña.
Future<void> restoreFromUrl(BuildContext context) async {
  final url = await askBackupUrl(context);
  if (url == null || !context.mounted) return;
  try {
    final bytes = await withBackupProgress(
      context,
      context.loc.bak_reading,
      () => BackupService.fetchBackupFromUrl(url),
    );
    if (context.mounted) await reviewBackup(context, bytes);
  } catch (e) {
    if (context.mounted) {
      showBackupMessage(context, backupErrorText(context.loc, e));
    }
  }
}

/// Reabre la app con lo restaurado: tema e idioma, lista activa y su catálogo.
/// Ninguna pantalla anterior sobrevive, porque todas tienen en memoria datos de
/// antes.
Future<void> restartAfterRestore(BuildContext context) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final theme = context.read<ThemeProvider>();
  final locale = context.read<LocaleProvider>();
  final playlists = context.read<PlaylistController>();
  final active = context.read<ActivePlaylistController>();

  final accent = await UserPreferences.getAccentId();
  await theme.setTheme(await UserPreferences.getThemeMode());
  await theme.setAmoled(await UserPreferences.getAmoled());
  if (accent.isNotEmpty) {
    await theme.setAccent(AppThemes.accents.firstWhere(
      (a) => a.id == accent,
      orElse: () => AppThemes.defaultAccent,
    ));
  }
  // Se leen una vez al arrancar: sin esto no cambian hasta abrir la app de nuevo.
  await RensiDisplay.instance.load();
  await SettingsAppFrame.reload();
  final language = await UserPreferences.getLocale();
  if (language == null || language.isEmpty) {
    await locale.clearLocale();
  } else {
    await locale.setLocale(Locale(language));
  }

  final id = await UserPreferences.getLastPlaylist();
  final playlist =
      id == null ? null : await PlaylistService.getPlaylistById(id);
  await active.loadPlaylists(forceRefresh: true);
  if (!navigator.mounted) return;
  navigator.popUntil((route) => route.isFirst);
  if (playlist == null) {
    navigator.pushReplacement(
        MaterialPageRoute(builder: (_) => const PlaylistScreen()));
    return;
  }
  await active.selectPlaylist(playlist);
  if (!navigator.mounted) return;
  final items = await _missingM3uCatalogue(navigator.context, playlist);
  if (!navigator.mounted) return;
  if (items != null) {
    navigator.pushReplacement(MaterialPageRoute(
      builder: (_) => M3uDataLoaderScreen(playlist: playlist, m3uItems: items),
    ));
    return;
  }
  // Se encarga también de descargar el catálogo de una lista Xtream vacía.
  await playlists.openPlaylist(navigator.context, playlist);
}

/// La copia lleva la cuenta, no el catálogo: el de una lista M3U por dirección
/// se vuelve a descargar. Null si no hace falta o no se pudo (la lista se abre
/// igual y se puede actualizar desde Ajustes).
Future<List<M3uItem>?> _missingM3uCatalogue(
  BuildContext context,
  Playlist playlist,
) async {
  if (playlist.type != PlaylistType.m3u ||
      DriveLink.isSource(playlist) ||
      isFilePlaylist(playlist)) {
    return null;
  }
  final db = getIt<AppDatabase>();
  if ((await db.getM3uItemsByPlaylist(playlist.id)).isNotEmpty) return null;
  if (!context.mounted) return null;
  try {
    final items = await withBackupProgress(
      context,
      context.loc.loading_m3u,
      () => compute(M3uParser.parseM3uUrl, {
        'id': playlist.id,
        'url': playlist.url ?? '',
      }).timeout(const Duration(seconds: 45)),
    );
    return items.isEmpty ? null : items;
  } catch (_) {
    return null;
  }
}
