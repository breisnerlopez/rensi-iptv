import 'dart:convert';

import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../database/database.dart';
import '../../models/playlist_model.dart';
import '../../repositories/prefs/copia_prefs.dart';
import '../../repositories/prefs/pref_key.dart';
import '../../repositories/prefs/prefs_registry.dart';
import '../../security/shareable_settings.dart';
import '../../utils/source_privacy.dart';
import '../playlist_service.dart';
import '../service_locator.dart';
import 'backup_format.dart';
import 'backup_tables.dart';
import 'device_fit.dart';
import 'device_model.dart';
import '../drive/drive_link.dart';

/// Una lista cuyo contenido no se puede volver a descargar: se cargó desde un
/// archivo y `url` guarda solo su nombre.
bool isFilePlaylist(Playlist playlist) {
  // La de Drive se vuelve a leer de Drive.
  if (playlist.type != PlaylistType.m3u || DriveLink.isSource(playlist)) {
    return false;
  }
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
        'settings': _settings(prefs, open: true),
        'deviceSettings': _clean(await _deviceSettings(prefs)),
      };
    }
    final playlists = await PlaylistService.getPlaylists();
    return {
      'settings': _settings(prefs, open: !includeSecrets),
      'deviceSettings': includeSecrets
          ? await _deviceSettings(prefs)
          : _clean(await _deviceSettings(prefs)),
      'playlists': [
        for (final p in playlists)
          {
            ...p.toJson(includeSecrets: includeSecrets),
            if (!includeSecrets) ...openPlaylist(p),
          },
      ],
      if (includeSecrets) 'credentials': await _credentials(destination),
    };
  }

  /// Lo que puede ir sin cifrar: ni direcciones ni identificación propia, que
  /// algunos proveedores usan como clave.
  static Map<String, dynamic> openSettings(Map<String, Object> all) =>
      // Dos redes: fuera toda dirección y, además, lo que lleve una cuenta.
      _clean(withoutEmbeddedCredentials(all));

  /// Lo mismo por modelo de aparato: `{modelo: {clave: valor}}`.
  static Map<String, dynamic> openDeviceSettings(Map<String, dynamic> all) =>
      _clean(all);

  /// Lo que cambia en una lista para ir sin cifrar.
  static Map<String, dynamic> openPlaylist(Playlist p) =>
      {'name': openName(p)};

  /// Su nombre sin la cuenta: la de sus campos y la que lleve en la dirección.
  static String openName(Playlist p) {
    final query = Uri.tryParse(p.url?.trim() ?? '');
    Map<String, String> inUrl;
    try {
      inUrl = query?.queryParameters ?? const {};
    } on FormatException {
      inUrl = const {}; // con un % suelto
    }
    return SourcePrivacy.openName(p.name, secrets: [
      p.username,
      p.password,
      ...?query?.userInfo.split(':'),
      for (final k in ['username', 'user', 'password', 'pass', 'token'])
        inUrl[k],
    ]);
  }

  static Map<String, Object> _settings(
    SharedPreferences prefs, {
    required bool open,
  }) {
    final all = PrefsRegistry.exportValues(prefs);
    if (!open) return all;
    return openSettings(all).cast<String, Object>();
  }

  static Map<String, dynamic> _clean(Map<String, dynamic> values) => {
        for (final MapEntry(:key, :value) in values.entries)
          if (!_private.any(key.startsWith) &&
              !(PrefsRegistry.find(key)?.isAccount ?? false))
            if (value is Map<String, dynamic>)
              key: _clean(value)
            else if (value is Object)
              if (SourcePrivacy.setting(value) case final v?) key: v,
      };

  static const _private = ['xmltv_url', 'epg_sources', 'user_agent_'];

  /// Las tablas que viajan, por trozos.
  ///
  /// Sin [includeSecrets] van sin direcciones ([SourcePrivacy]) y sin el catálogo
  /// de las listas de archivo, que está hecho de ellas.
  static Stream<RowPage> pages({bool includeSecrets = true}) async* {
    final tables = BackupTables(getIt<AppDatabase>());
    if (!includeSecrets) {
      for (final name in tables.travelling) {
        await for (final page in tables.pages(name)) {
          yield (
            table: name,
            rows: [
              for (final row in page.rows)
                if (tables.withoutAddresses(name, row) case final clean?)
                  clean,
            ],
          );
        }
      }
      return;
    }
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
    final own = {
      // Para las apps de antes (ver [DeviceFit.formerlyPerModel]).
      for (final e in PrefsRegistry.exportValues(prefs).entries)
        if (DeviceFit.formerlyPerModel.contains(e.key)) e.key: e.value,
      ...PrefsRegistry.exportValues(prefs, scope: PrefScope.backupPerModel),
    };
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
