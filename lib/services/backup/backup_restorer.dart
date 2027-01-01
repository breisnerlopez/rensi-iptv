import 'dart:convert';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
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
import '../history_received.dart';
import 'device_fit.dart';
import 'device_model.dart';
import 'same_account.dart';
import 'source_references.dart';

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
    required this.withCatalogue,
    required this.ignoredKeys,
    required this.invalidItems,
    required DecodedBackup source,
  }) : _source = source;

  final DecodedBackup _source;

  final BackupHeader header;
  final Map<String, Object> settings;

  /// Ajustes de este modelo de aparato (null si la copia no los trae).
  final Map<String, Object>? ownModelSettings;
  final Map<String, dynamic> otherModels;
  final Map<String, String> secrets;
  final List<Playlist> playlists;

  /// Tablas que viajan enteras: `{tabla: filas}`. Solo las presentes.
  final Map<String, List<SqlRow>> tables;

  /// Tablas de catálogo que trae la copia y listas (cargadas desde un archivo)
  /// de las que hay títulos. Las filas pueden ser decenas de miles: se
  /// comprueban al abrir la copia y se vuelven a leer, por trozos, al
  /// restaurar ([cataloguePages]).
  final Set<String> catalogues;
  final Set<String> withCatalogue;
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

    final model = await DeviceModel.current();
    final models = {...map(payload['deviceSettings'])}
      ..removeWhere((_, v) => v is! Map<String, dynamic>);
    // Hasta la 2.24.2 los ajustes de vídeo, sonido y pantalla viajaban
    // etiquetados con el modelo y solo volvían a él. Hoy son ajustes de la
    // aplicación: los de este modelo y, si no, los del aparato que hizo la
    // copia, se aplican. Lo que la copia ya trae entre los generales manda.
    final tagged = <String, dynamic>{
      if (header.deviceModel != model) ...map(models[header.deviceModel]),
      ...map(models[model]),
    }..removeWhere(
        (name, _) => PrefsRegistry.find(name)?.scope != PrefScope.backup);
    final general = {...tagged, ...map(payload['settings'])};
    // El formato 1 llevaba el volumen entre los demás, sin decir de qué
    // aparato era: se da por elegido en este.
    final untaggedVolume =
        header.formatVersion == 1 && general.containsKey(_volume)
            ? {_volume: general.remove(_volume)}
            : null;
    final untrusted = header.formatVersion == 1 &&
        general.containsKey(_decoderMode) &&
        !_decoderTravels(general);
    if (untrusted) general.remove(_decoderMode);
    final settings = PrefsRegistry.parse(general);
    final ignored = [...settings.unknown, if (untrusted) _decoderMode];
    invalid += settings.invalid.length;

    // Lo que sigue siendo de cada aparato (rutas, nombre en la red).
    final own = models.remove(model) ?? untaggedVolume;
    ImportedPrefs? ownParsed;
    if (own is Map<String, dynamic>) {
      ownParsed = PrefsRegistry.parse(
        {...own}..removeWhere((name, _) => tagged.containsKey(name)),
        scope: PrefScope.backupPerModel,
      );
      ignored.addAll(ownParsed.unknown);
      invalid += ownParsed.invalid.length;
    }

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
    final catalogues = <String>{};
    final withCatalogue = <String>{};

    void addRows(String name, Object? raw, SqlRow? Function(Object?) read) {
      if (raw is! List) {
        if (raw != null) invalid++;
        return;
      }
      final keep = whole.contains(name);
      if (!keep && !partial.contains(name)) {
        if (!ignored.contains(name)) ignored.add(name);
        return;
      }
      final rows = keep ? tables.putIfAbsent(name, () => []) : null;
      if (!keep) catalogues.add(name);
      for (final item in raw) {
        final row = read(item);
        if (row == null) {
          invalid++;
        } else if (rows != null) {
          rows.add(row);
        } else if (name == 'm3u_items') {
          withCatalogue.add('${row['playlist_id']}');
        }
      }
    }

    if (header.formatVersion == 1) {
      const names = {'watchHistory': 'watch_histories', 'favorites': 'favorites'};
      names.forEach((section, table) =>
          addRows(table, payload[section], (r) => reader.fromV1(table, r)));
    } else {
      for (final page in _pages(backup)) {
        final known = _columns(page.rows);
        addRows(page.table, page.rows,
            (r) => reader.validate(page.table, r, known: known));
        // Cede el hilo: una copia grande no congela la pantalla de espera.
        await Future<void>.delayed(Duration.zero);
      }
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
      withCatalogue: withCatalogue,
      ignoredKeys: ignored,
      invalidItems: invalid,
      source: backup,
    );
  }

  static const _decoderMode = 'video_decoder_mode';
  static const _volume = 'volume';

  /// El decodificador de una copia de formato 1. `hw_copy` no: ninguna versión
  /// publicada con ese formato lo ofrecía, y en algunas TV deja la imagen
  /// corrupta sin que la app pueda notarlo.
  static bool _decoderTravels(Map<String, dynamic> settings) =>
      settings[_decoderMode] != 'hw_copy' &&
      // Versión de pruebas que anotaba el aparato: no se sabe si es este.
      !settings.containsKey('video_decoder_mode_device');

  static Iterable<({String table, Object? rows})> _pages(
    DecodedBackup backup,
  ) sync* {
    final inline = backup.payload['tables'];
    if (inline is Map<String, dynamic>) {
      for (final e in inline.entries) {
        yield (table: e.key, rows: e.value);
      }
    }
    yield* backup.pages();
  }

  static Set<String> _columns(Object? rows) => {
        for (final row in rows is List ? rows : const [])
          if (row is Map) ...row.keys.whereType<String>(),
      };

  /// Las filas válidas de [catalogues], trozo a trozo.
  Iterable<RowPage> cataloguePages(BackupTables reader) sync* {
    for (final page in _pages(_source)) {
      final rows = page.rows;
      if (!catalogues.contains(page.table) || rows is! List) continue;
      final known = _columns(rows);
      yield (
        table: page.table,
        rows: [
          for (final raw in rows)
            if (reader.validate(page.table, raw, known: known)
                case final row?)
              row,
        ],
      );
    }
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
  BackupRestorer(this.backup, this.strategy, {this.fromHere = false});

  final ParsedBackup backup;
  final BackupMergeStrategy strategy;

  /// Se vuelve a un estado anterior de este mismo aparato.
  final bool fromHere;

  /// Se llama entre pasos; una prueba puede lanzar aquí para simular un fallo.
  @visibleForTesting
  static void Function(String step)? debugStep;

  /// Reprograma el aviso de un recordatorio restaurado. Devuelve false si el
  /// sistema no lo permite.
  @visibleForTesting
  static Future<bool> Function(ReminderData reminder)? debugScheduleReminder;

  /// Quita del sistema el aviso de un recordatorio que ya no existe.
  @visibleForTesting
  static Future<void> Function(int notificationId)? debugCancelReminder;

  final _db = getIt<AppDatabase>();
  late final _tables = BackupTables(_db);

  final Map<String, Object?> _oldPrefs = {};
  final Map<String, String?> _oldSecrets = {};
  final Map<String, Playlist?> _oldPlaylists = {};

  bool get _replace => strategy == BackupMergeStrategy.replace;
  bool get _keepLocal => strategy == BackupMergeStrategy.keepLocal;

  List<Download> _orphans = const [];

  /// Ajustes de vídeo de otro aparato que aquí se han dejado en «Automático».
  List<String> _adjusted = const [];

  /// Modelos de la copia con algo suyo que aquí queda guardado sin aplicar.
  List<String> _waiting = const [];

  /// Listas de la copia que aquí ya están dadas de alta con otro id (se
  /// volvieron a añadir a mano). Se queda el de aquí y todo lo que la copia
  /// dice de ellas pasa a él: si no, la lista saldría dos veces.
  IdRemap _ids = const IdRemap({});

  Future<BackupReport> run() async {
    final prefs = await SharedPreferences.getInstance();
    PlaylistService.invalidateCache();
    final local = {
      for (final p in await PlaylistService.getPlaylists()) p.id: p,
    };

    _ids = IdRemap.between(backup.playlists, local.values,
        open: !backup.header.includesSecrets);
    final playlists = [
      for (final p in backup.playlists) p.copyWith(id: _ids.id(p.id)),
    ];

    final create = <Playlist>[];
    final update = <Playlist>[];
    var skipped = 0;
    for (final playlist in playlists) {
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
    final incoming = {for (final p in playlists) p.id};
    final remove = _replace && backup.header.includesSecrets
        ? local.keys.where((id) => !incoming.contains(id)).toList()
        : const <String>[];
    _orphans = remove.isEmpty
        ? const <Download>[]
        : await (_db.select(_db.downloads)
              ..where((d) => d.playlistId.isIn(remove)))
            .get();

    final oldReminders = await _db.getAllReminders();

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
          rows[entry.key] = await _applyTable(
              entry.key, [for (final row in entry.value) _ids.row(row)]);
          debugStep?.call(entry.key);
        }
        await _applyCatalogues([...create, ...update]);
        if (!backup.header.includesSecrets) {
          await SourceReferences(_db).relink();
        }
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

    await _cancelReminders(oldReminders);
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
      waitingForModels: _waiting,
      adjustedForDevice: _adjusted,
    );
  }

  /// Lo que no tiene vuelta atrás: borrar los archivos descargados de las listas
  /// quitadas. Se llama cuando la restauración ya no se puede deshacer sola.
  Future<void> finish() => _deleteFiles(_orphans);

  Future<int> _applyPrefs(SharedPreferences prefs) async {
    final values = {
      for (final e in backup.settings.entries)
        _ids.settingName(e.key): _ids.settingValue(e.value),
      ...?backup.ownModelSettings,
    };
    // Hasta la 2.24.0 no había «Enviar a Trakt lo que veo»: quien apagó
    // «Registrar lo que veo» no quería enviar. Si lo trae, manda lo que diga.
    if (values['trakt_sync_scrobble'] == false) {
      values.putIfAbsent('trakt_send', () => false);
    }
    if (_keepLocal) {
      values.removeWhere((name, _) => prefs.containsKey(name));
      // Lo mismo con el registro apagado aquí: la copia no enciende el envío.
      if (prefs.get('trakt_sync_scrobble') == false &&
          values.containsKey('trakt_send')) {
        values['trakt_send'] = false;
      }
    }

    // El volumen de la app no tiene mando propio en el aparato: restaurar un
    // 0 lo dejaría mudo sin forma de subirlo.
    final volume = values['volume'];
    if (volume is num && volume <= 0) values.remove('volume');

    // Lo elegido a mano en otro aparato puede dejar este sin imagen.
    if (backup.header.deviceModel != await DeviceModel.current()) {
      _adjusted = await DeviceFit.apply(values, current: {
        for (final key in DeviceFit.keys) key: prefs.get(key),
      });
    }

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
        ? {...backup.otherModels}
        : {
            ...BackupCollector.otherModels(prefs),
            if (!_keepLocal) ...backup.otherModels,
            if (_keepLocal)
              for (final e in backup.otherModels.entries)
                if (!BackupCollector.otherModels(prefs).containsKey(e.key))
                  e.key: e.value,
          };

    // Lo que hoy es un ajuste de la aplicación ya no se guarda «para otro
    // modelo»: una copia antigua lo dejaría ahí para siempre y volvería, ya
    // viejo, en cada copia nueva.
    for (final entry in others.entries.toList()) {
      final kept = entry.value is Map<String, dynamic>
          ? ({...entry.value as Map<String, dynamic>}..removeWhere((name, _) =>
              PrefsRegistry.find(name)?.scope == PrefScope.backup))
          : const <String, dynamic>{};
      if (kept.isEmpty) {
        others.remove(entry.key);
      } else {
        others[entry.key] = kept;
      }
    }
    _waiting = [
      for (final model in backup.otherModels.keys)
        if (others.containsKey(model)) model,
    ];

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

  /// Lo que se vio en otro sitio, o antes de la copia, no es de ahora.
  Future<void> _noteReceived(List<SqlRow> incoming) async {
    String key(SqlRow r) => '${r['playlist_id']}|${r['stream_id']}';
    final here = {
      for (final r in await _tables.read('watch_histories'))
        key(r): r['last_watched'],
    };
    HistoryReceived([
      for (final r in incoming)
        if (r['last_watched'] case final int at when here[key(r)] != at)
          (
            playlistId: '${r['playlist_id']}',
            at: DateTime.fromMillisecondsSinceEpoch(at * 1000),
          ),
    ]).emit();
  }

  Future<int> _applyTable(String name, List<SqlRow> incoming) async {
    if (name == 'watch_histories' && !fromHere) await _noteReceived(incoming);
    if (_replace && backup.complete) {
      await _tables.deleteAll(name);
      await _tables.insert(name, incoming);
      return incoming.length;
    }
    return _tables.merge(name, incoming,
        keepLocal: _keepLocal,
        newerHistoryWins: !_keepLocal,
        open: !backup.header.includesSecrets);
  }

  Future<void> _applyCatalogues(List<Playlist> written) async {
    final ids = written.where(isFilePlaylist).map((p) => p.id).toSet();
    // Una lista sin su catálogo en la copia conserva el que tenga aquí.
    final carried = ids.intersection(backup.withCatalogue);
    if (carried.isEmpty) return;
    for (final name in backup.catalogues) {
      await _tables.deleteAll(name, playlists: carried);
    }
    for (final page in backup.cataloguePages(_tables)) {
      await _tables.insert(page.table, [
        for (final row in page.rows)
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

  /// Un recordatorio que ya no está no debe sonar.
  Future<void> _cancelReminders(List<ReminderData> before) async {
    if (before.isEmpty) return;
    final kept = {
      for (final r in await _db.getAllReminders()) r.notificationId,
    };
    for (final old in before) {
      if (kept.contains(old.notificationId)) continue;
      try {
        await (debugCancelReminder?.call(old.notificationId) ??
            FlutterLocalNotificationsPlugin().cancel(old.notificationId));
      } catch (_) {/* sin avisos en este aparato */}
    }
  }

  /// Los avisos los tiene el sistema, no la base de datos: hay que volver a
  /// programarlos. Los que ya pasaron, o los que el sistema no deja programar,
  /// se quitan para no enseñar una campana que no va a sonar.
  /// Null si la copia no traía recordatorios.
  Future<int?> _scheduleReminders() async {
    final incoming = {
      for (final r in backup.tables['reminders'] ?? const <SqlRow>[])
        _ids.row(r)['id'],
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
      ..emit('playlists_changed', null)
      ..emit('backup_restored', null);
  }
}
