import 'dart:convert';

import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../database/database.dart';
import '../../models/playlist_model.dart';
import '../../repositories/prefs/copia_prefs.dart';
import '../../repositories/prefs/pref_key.dart';
import '../../repositories/prefs/prefs_registry.dart';
import '../../security/shareable_settings.dart';
import '../playlist_service.dart';
import '../service_locator.dart';
import 'backup_format.dart';
import 'backup_tables.dart';
import 'device_model.dart';

/// Una lista cuyo contenido no se puede volver a descargar: se cargó desde un
/// archivo y `url` guarda solo su nombre.
bool isFilePlaylist(Playlist playlist) {
  if (playlist.type != PlaylistType.m3u) return false;
  final scheme = Uri.tryParse(playlist.url ?? '')?.scheme.toLowerCase();
  return scheme != 'http' && scheme != 'https';
}

/// Reúne el estado del aparato en el contenido de una copia.
abstract final class BackupCollector {
  static Future<BackupHeader> header({
    bool includeSecrets = true,
    bool automatic = false,
    bool settingsOnly = false,
  }) async {
    PackageInfo? info;
    try {
      info = await PackageInfo.fromPlatform();
    } catch (_) {/* sin plugin (pruebas): la copia sale igual */}
    return BackupHeader(
      formatVersion: BackupCodec.formatVersion,
      appVersion:
          info == null ? null : '${info.version}+${info.buildNumber}',
      appId: info?.packageName,
      schemaVersion: getIt<AppDatabase>().schemaVersion,
      deviceModel: await DeviceModel.current(),
      createdAt: DateTime.now(),
      includesSecrets: includeSecrets && !settingsOnly,
      automatic: automatic,
      settingsOnly: settingsOnly,
    );
  }

  /// Todo menos las tablas, que salen de [pages].
  static Future<Map<String, dynamic>> payload({
    bool includeSecrets = true,
    bool settingsOnly = false,
    BackupDestination destination = BackupDestination.file,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    if (settingsOnly) {
      return {
        'settings':
            withoutEmbeddedCredentials(PrefsRegistry.exportValues(prefs)),
        'deviceSettings': await _deviceSettings(prefs),
      };
    }
    final playlists = await PlaylistService.getPlaylists();
    final settings = PrefsRegistry.exportValues(prefs);
    // Las direcciones de la guía suelen llevar el usuario y la clave.
    if (!includeSecrets) _withAddresses.forEach(settings.remove);
    return {
      // Y lo que quede con cuenta dentro: `xmltv.php?username=…` es un ajuste.
      'settings':
          includeSecrets ? settings : withoutEmbeddedCredentials(settings),
      'deviceSettings': await _deviceSettings(prefs),
      'playlists': [
        for (final p in playlists) p.toJson(includeSecrets: includeSecrets),
      ],
      // Sin secretos la copia es para dársela a otra persona: tampoco lleva
      // los hábitos de uso (historial, favoritos) ni las cuentas.
      if (includeSecrets) 'credentials': await _credentials(destination),
    };
  }

  static const _withAddresses = ['xmltv_url', 'epg_sources'];

  /// Las tablas que viajan, por trozos.
  static Stream<RowPage> pages() async* {
    final tables = BackupTables(getIt<AppDatabase>());
    for (final name in tables.travelling) {
      yield* tables.pages(name);
    }
    final fromFile = [
      for (final p in await PlaylistService.getPlaylists())
        if (isFilePlaylist(p)) p.id,
    ];
    if (fromFile.isEmpty) return;
    for (final name in tables.filePlaylistTables) {
      yield* tables.pages(name, playlists: fromFile);
    }
  }

  static Future<Map<String, String>> _credentials(
    BackupDestination destination,
  ) async {
    final out = <String, String>{};
    // Se leen todos de una vez: las familias no se pueden pedir por nombre.
    final all = await SecretPref.storage.readAll();
    for (final name in all.keys.toList()..sort()) {
      final secret = PrefsRegistry.findSecret(name);
      if (secret == null ||
          !secret.scope.travels ||
          secret.excludedFrom.contains(destination)) {
        continue;
      }
      final value = secret.coerce(all[name]);
      if (value != null) out[name] = value;
    }
    return out;
  }

  /// Ajustes por modelo: los de este aparato y los que llegaron de otros.
  static Future<Map<String, dynamic>> _deviceSettings(
    SharedPreferences prefs,
  ) async {
    final model = await DeviceModel.current();
    final own =
        PrefsRegistry.exportValues(prefs, scope: PrefScope.backupPerModel);
    return {
      ...otherModels(prefs)..remove(model),
      if (own.isNotEmpty) model: own,
    };
  }

  static Map<String, dynamic> otherModels(SharedPreferences prefs) {
    try {
      final raw = jsonDecode(prefs.getString(backupOtherModels.name) ?? '{}');
      return raw is Map<String, dynamic> ? raw : {};
    } catch (_) {
      return {};
    }
  }
}
