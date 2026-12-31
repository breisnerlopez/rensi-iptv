import 'dart:convert';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../database/database.dart';
import '../../models/playlist_model.dart';
import '../../repositories/prefs/copia_prefs.dart';
import '../../repositories/prefs/pref_key.dart';
import '../../repositories/prefs/prefs_registry.dart';
import '../event_bus.dart';
import '../parental_service.dart';
import '../playlist_secrets_service.dart';
import '../playlist_service.dart';
import '../reminder_service.dart';
import '../service_locator.dart';
import '../tv_home_service.dart';
import 'backup_collector.dart';
import 'backup_format.dart';
import 'backup_report.dart';
import 'backup_tables.dart';
import 'device_model.dart';

/// Contenido de una copia ya validado: todo lo que se escribe pasó por aquí.
class ParsedBackup {
  ParsedBackup._({
    required this.header,
    required this.settings,
    required this.ownModelSettings,
    required this.otherModels,
    required this.secrets,
    required this.playlists,
    required this.tables,
    required this.catalogues,
    required this.ignoredKeys,
    required this.invalidItems,
  });

  final BackupHeader header;
  final Map<String, Object> settings;

  /// Ajustes de este modelo de aparato (null si la copia no los trae).
  final Map<String, Object>? ownModelSettings;
  final Map<String, dynamic> otherModels;
  final Map<String, String> secrets;
  final List<Playlist> playlists;

  /// Tablas que viajan enteras: `{tabla: filas}`. Solo las presentes.
  final Map<String, List<SqlRow>> tables;

  /// Catálogo de las listas cargadas desde un archivo.
  final Map<String, List<SqlRow>> catalogues;
  final List<String> ignoredKeys;
  final int invalidItems;

  /// Las copias antiguas no llevaban todo: lo que falta en ellas no significa
  /// que no existiera, así que no se borra.
  bool get complete => header.formatVersion >= 2 && header.includesSecrets;

  static Future<ParsedBackup> parse(DecodedBackup backup) async {
    final payload = backup.payload;
    final header = backup.header;
    var invalid = 0;

    Map<String, dynamic> map(Object? raw) =>
        raw is Map<String, dynamic> ? raw : const {};

    final settings = PrefsRegistry.parse(map(payload['settings']));
    final ignored = [...settings.unknown];
    invalid += settings.invalid.length;

    final model = await DeviceModel.current();
    final models = {...map(payload['deviceSettings'])};
    final own = models.remove(model);
    ImportedPrefs? ownParsed;
    if (own is Map<String, dynamic>) {
      ownParsed = PrefsRegistry.parse(own, scope: PrefScope.backupPerModel);
      ignored.addAll(ownParsed.unknown);
      invalid += ownParsed.invalid.length;
    }
    models.removeWhere((_, v) => v is! Map<String, dynamic>);

    final secrets = <String, String>{};
    map(payload['credentials']).forEach((name, value) {
      // El formato 1 solo llevaba la clave de TMDb, con nombre corto.
      final real = name == 'tmdb' ? 'tmdb.credential' : name;
      final secret = PrefsRegistry.findSecret(real);
      if (secret == null || !secret.scope.travels) {
        ignored.add(name);
        return;
      }
      final ok = secret.coerce(value);
      if (ok == null) {
        invalid++;
      } else {
        secrets[real] = ok;
      }
    });

    final playlists = <Playlist>[];
    final rawPlaylists = payload['playlists'];
    if (rawPlaylists is List) {
      final seen = <String>{};
      for (final item in rawPlaylists) {
        final playlist =
            item is Map<String, dynamic> ? Playlist.fromJson(item) : null;
        if (playlist == null ||
            playlist.id.isEmpty ||
            !seen.add(playlist.id)) {
          invalid++;
          continue;
        }
        playlists.add(playlist);
      }
    }

    final reader = BackupTables(getIt<AppDatabase>());
    final whole = reader.travelling.toSet();
    final partial = reader.filePlaylistTables.toSet();
    final tables = <String, List<SqlRow>>{};
    final catalogues = <String, List<SqlRow>>{};

    void addRows(String name, Object? raw, SqlRow? Function(Object?) read) {
      if (raw is! List) {
        if (raw != null) invalid++;
        return;
      }
      final target = whole.contains(name)
          ? tables
          : partial.contains(name)
              ? catalogues
              : null;
      if (target == null) {
        ignored.add(name);
        return;
      }
      final rows = target[name] = [];
      for (final item in raw) {
        final row = read(item);
        row == null ? invalid++ : rows.add(row);
      }
    }

    if (header.formatVersion == 1) {
      const names = {'watchHistory': 'watch_histories', 'favorites': 'favorites'};
      names.forEach((section, table) =>
          addRows(table, payload[section], (r) => reader.fromV1(table, r)));
    } else {
      map(payload['tables']).forEach(
          (name, raw) => addRows(name, raw, (r) => reader.validate(name, r)));
    }

    return ParsedBackup._(
      header: header,
      settings: settings.values,
      ownModelSettings: ownParsed?.values,
      otherModels: models,
      secrets: secrets,
      playlists: playlists,
      tables: tables,
      catalogues: catalogues,
      ignoredKeys: ignored,
      invalidItems: invalid,
    );
  }

  int rows(String table) => tables[table]?.length ?? 0;

  Future<BackupPreview> preview({required bool encrypted}) async =>
      BackupPreview(
        header: header,
        encrypted: encrypted,
        playlists: playlists,
        settings: settings.length + (ownModelSettings?.length ?? 0),
        accounts: secrets.keys.where((k) => k != 'parental.pin').length,
        history: rows('watch_histories'),
        favorites: rows('favorites'),
        reminders: rows('reminders'),
        hasParentalPin: secrets.containsKey('parental.pin'),
        sameDevice: header.deviceModel == await DeviceModel.current(),
        invalidItems: invalidItems,
      );
}

/// La restauración falló y tampoco se pudo reponer lo anterior: queda pendiente
/// para el siguiente arranque.
class RollbackFailedException implements Exception {
  const RollbackFailedException(this.cause);
  final Object cause;

  @override
  String toString() => 'RollbackFailedException(${cause.runtimeType})';
}

/// Aplica una copia: o entera o nada.
///
/// La base de datos va en una transacción que se confirma al final; ajustes y
/// secretos, que no tienen transacciones, se anotan antes de cambiarlos y se
/// reponen si algo falla. Si el proceso muere a medias, al siguiente arranque
/// se vuelve a la instantánea (`BackupService.recoverInterruptedRestore`).
class BackupRestorer {
  BackupRestorer(this.backup, this.strategy);

  final ParsedBackup backup;
  final BackupMergeStrategy strategy;

  /// Se llama entre pasos; una prueba puede lanzar aquí para simular un fallo.
  @visibleForTesting
  static void Function(String step)? debugStep;

  /// Reprograma el aviso de un recordatorio restaurado. Devuelve false si el
  /// sistema no lo permite.
  @visibleForTesting
  static Future<bool> Function(ReminderData reminder)? debugScheduleReminder;

  final _db = getIt<AppDatabase>();
  late final _tables = BackupTables(_db);

  final Map<String, Object?> _oldPrefs = {};
  final Map<String, String?> _oldSecrets = {};
  final Map<String, Playlist?> _oldPlaylists = {};

  bool get _replace => strategy == BackupMergeStrategy.replace;
  bool get _keepLocal => strategy == BackupMergeStrategy.keepLocal;

  Future<BackupReport> run() async {
    final prefs = await SharedPreferences.getInstance();
    PlaylistService.invalidateCache();
    final local = {
      for (final p in await PlaylistService.getPlaylists()) p.id: p,
    };

    final create = <Playlist>[];
    final update = <Playlist>[];
    var skipped = 0;
    for (final playlist in backup.playlists) {
      final existing = local[playlist.id];
      if (existing == null) {
        create.add(playlist);
      } else if (_keepLocal) {
        skipped++;
      } else {
        // Una copia sin credenciales no borra las que hay aquí.
        update.add(backup.header.includesSecrets
            ? playlist
            : playlist.copyWith(
                url: existing.url,
                username: existing.username,
                password: existing.password,
              ));
      }
    }
    final incoming = {for (final p in backup.playlists) p.id};
    final remove = _replace && backup.header.includesSecrets
        ? local.keys.where((id) => !incoming.contains(id)).toList()
        : const <String>[];
    final orphans = remove.isEmpty
        ? const <Download>[]
        : await (_db.select(_db.downloads)
              ..where((d) => d.playlistId.isIn(remove)))
            .get();

    var settings = 0;
    var accounts = 0;
    final rows = <String, int>{};
    try {
      await _db.transaction(() async {
        settings = await _applyPrefs(prefs);
        debugStep?.call('settings');
        accounts = await _applySecrets();
        debugStep?.call('secrets');

        for (final id in remove) {
          _oldPlaylists[id] = local[id];
          await PlaylistSecretsService.delete(id);
          await _db.deletePlaylistById(id);
        }
        for (final playlist in [...create, ...update]) {
          _oldPlaylists[playlist.id] = local[playlist.id];
          await PlaylistSecretsService.save(playlist);
          final bare = playlist.withoutSecrets();
          await (local.containsKey(playlist.id)
              ? _db.updatePlaylist(bare)
              : _db.insertPlaylist(bare));
        }
        debugStep?.call('playlists');

        for (final entry in backup.tables.entries) {
          rows[entry.key] = await _applyTable(entry.key, entry.value);
          debugStep?.call(entry.key);
        }
        await _applyCatalogues([...create, ...update]);
        debugStep?.call('done');
      });
    } catch (e) {
      try {
        await _rollBack(prefs);
      } catch (_) {
        throw RollbackFailedException(e);
      }
      rethrow;
    } finally {
      PlaylistService.invalidateCache();
    }

    await _deleteFiles(orphans);
    final reminders = await _scheduleReminders();
    _announce();

    return BackupReport(
      header: backup.header,
      created: create.length,
      updated: update.length,
      skipped: skipped,
      removed: remove.length,
      settings: settings,
      accounts: accounts,
      history: rows.remove('watch_histories') ?? 0,
      favorites: rows.remove('favorites') ?? 0,
      reminders: reminders ?? rows['reminders'] ?? 0,
      otherRows: (rows..remove('reminders')).values.fold(0, (a, b) => a + b),
      ignoredKeys: backup.ignoredKeys,
      invalidItems: backup.invalidItems,
      waitingForModels: backup.otherModels.keys.toList(),
    );
  }

  Future<int> _applyPrefs(SharedPreferences prefs) async {
    final values = {...backup.settings, ...?backup.ownModelSettings};
    if (_keepLocal) values.removeWhere((name, _) => prefs.containsKey(name));

    final drop = <String>[];
    if (_replace && backup.complete) {
      for (final name in prefs.getKeys()) {
        final scope = PrefsRegistry.find(name)?.scope;
        final covered = scope == PrefScope.backup ||
            // Los ajustes de este modelo solo se quitan si la copia es de él.
            (scope == PrefScope.backupPerModel &&
                (backup.ownModelSettings != null ||
                    backup.header.deviceModel == await DeviceModel.current()));
        if (covered && !values.containsKey(name)) drop.add(name);
      }
    }

    final others = backup.complete && _replace
        ? backup.otherModels
        : {
            ...BackupCollector.otherModels(prefs),
            if (!_keepLocal) ...backup.otherModels,
            if (_keepLocal)
              for (final e in backup.otherModels.entries)
                if (!BackupCollector.otherModels(prefs).containsKey(e.key))
                  e.key: e.value,
          };

    for (final name in drop) {
      _oldPrefs[name] = prefs.get(name);
      await prefs.remove(name);
    }
    for (final entry in values.entries) {
      _oldPrefs[entry.key] = prefs.get(entry.key);
      await PrefKey.writeRaw(prefs, entry.key, entry.value);
    }
    _oldPrefs[backupOtherModels.name] = prefs.get(backupOtherModels.name);
    if (others.isEmpty) {
      await prefs.remove(backupOtherModels.name);
    } else {
      await prefs.setString(backupOtherModels.name, jsonEncode(others));
    }
    return values.length;
  }

  Future<int> _applySecrets() async {
    final current = Map.of(await SecretPref.storage.readAll());
    var written = 0;
    if (_replace && backup.complete) {
      for (final name in current.keys) {
        final secret = PrefsRegistry.findSecret(name);
        if (secret == null || !secret.scope.travels) continue;
        // La copia de Drive no lleva la sesión de Drive: que falte no es que
        // no la hubiera.
        if (secret.excludedFrom.isNotEmpty) continue;
        if (backup.secrets.containsKey(name)) continue;
        _oldSecrets[name] = current[name];
        await SecretPref.storage.delete(key: name);
      }
    }
    for (final entry in backup.secrets.entries) {
      if (_keepLocal && (current[entry.key] ?? '').isNotEmpty) continue;
      _oldSecrets[entry.key] = current[entry.key];
      await SecretPref.storage.write(key: entry.key, value: entry.value);
      written++;
    }
    return written;
  }

  Future<int> _applyTable(String name, List<SqlRow> incoming) async {
    var rows = incoming;
    if (_replace && backup.complete) {
      await _tables.deleteAll(name);
    } else {
      final local = await _tables.read(name);
      final keys = {for (final r in local) _tables.keyOf(name, r)};
      final favorites = name == 'favorites'
          ? {for (final r in local) _favoriteTarget(r)}
          : const <String>{};
      rows = [
        for (final row in rows)
          if (keys.contains(_tables.keyOf(name, row))
              ? !_keepLocal
              // El mismo título marcado aquí y en el otro aparato tiene dos
              // ids distintos: no se repite en «Mi lista».
              : !favorites.contains(_favoriteTarget(row)))
            row,
      ];
    }
    await _tables.insert(name, rows);
    return rows.length;
  }

  static String _favoriteTarget(SqlRow row) => [
        for (final c in const [
          'playlist_id',
          'content_type',
          'stream_id',
          'episode_id',
          'm3u_item_id',
        ])
          '${row[c]}',
      ].join('\u0000');

  Future<void> _applyCatalogues(List<Playlist> written) async {
    final ids = written.where(isFilePlaylist).map((p) => p.id).toSet();
    // Una lista sin su catálogo en la copia conserva el que tenga aquí.
    final carried = {
      for (final row in backup.catalogues['m3u_items'] ?? const <SqlRow>[])
        if (ids.contains(row['playlist_id'])) '${row['playlist_id']}',
    };
    if (carried.isEmpty) return;
    for (final entry in backup.catalogues.entries) {
      await _tables.deleteAll(entry.key, playlists: carried);
      await _tables.insert(entry.key, [
        for (final row in entry.value)
          if (carried.contains(row['playlist_id'])) row,
      ]);
    }
  }

  Future<void> _rollBack(SharedPreferences prefs) async {
    for (final entry in _oldPrefs.entries) {
      final value = entry.value;
      if (value == null) {
        await prefs.remove(entry.key);
      } else {
        await PrefKey.writeRaw(
          prefs,
          entry.key,
          value is List ? List<String>.from(value) : value,
        );
      }
    }
    for (final entry in _oldSecrets.entries) {
      final value = entry.value;
      await (value == null
          ? SecretPref.storage.delete(key: entry.key)
          : SecretPref.storage.write(key: entry.key, value: value));
    }
    for (final entry in _oldPlaylists.entries) {
      final playlist = entry.value;
      await (playlist == null
          ? PlaylistSecretsService.delete(entry.key)
          : PlaylistSecretsService.save(playlist));
    }
  }

  /// Archivos descargados de las listas que se han quitado.
  static Future<void> _deleteFiles(List<Download> rows) async {
    for (final row in rows) {
      try {
        final task = row.taskId;
        if (task != null && row.status != 'complete') {
          await FileDownloader().cancelTaskWithId(task);
        }
      } catch (_) {/* sin tarea viva */}
      try {
        final path = row.filePath;
        if (path != null) await File(path).delete();
      } catch (_) {/* ya no estaba */}
    }
  }

  /// Los avisos los tiene el sistema, no la base de datos: hay que volver a
  /// programarlos. Los que ya pasaron, o los que el sistema no deja programar,
  /// se quitan para no enseñar una campana que no va a sonar.
  /// Null si la copia no traía recordatorios.
  Future<int?> _scheduleReminders() async {
    final incoming = {
      for (final r in backup.tables['reminders'] ?? const <SqlRow>[]) r['id'],
    };
    if (incoming.isEmpty) return null;
    var active = 0;
    for (final row in await _db.getAllReminders()) {
      if (!incoming.contains(row.id)) continue;
      var ok = false;
      try {
        ok = await (debugScheduleReminder?.call(row) ??
            ReminderService(_db).schedule(
              playlistId: row.playlistId,
              channelId: row.channelId,
              title: row.title,
              start: row.start,
            ));
      } catch (_) {/* sin avisos en este aparato */}
      if (ok) {
        active++;
      } else {
        await _db.deleteReminderById(row.id);
      }
    }
    return active;
  }

  static void _announce() {
    // Un PIN restaurado vuelve a pedirse aunque la sesión estuviera abierta.
    ParentalService.instance.relock();
    TvHomeService.instance.scheduleSync();
    EventBus()
      ..emit('favorites_changed', null)
      ..emit('tmdb_wishlist_changed', null)
      ..emit('backup_restored', null);
  }
}
