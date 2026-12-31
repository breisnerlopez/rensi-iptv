import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../database/database.dart';
import '../../models/playlist_model.dart';
import '../../repositories/prefs/copia_prefs.dart';
import '../service_locator.dart';
import 'backup_collector.dart';
import 'backup_format.dart';
import 'backup_restorer.dart';
import 'backup_tables.dart';
import 'device_model.dart';

/// Copias de Drive sin contraseña hechas por versiones que subían en ellas la
/// dirección, el usuario y la clave de las listas. Las de este aparato las llevan
/// a propósito (`BackupService.exportLocal`): aquí no se tocan ni se cuentan.
abstract final class OldBackups {
  /// ¿Dice su cabecera que lleva claves a la vista?
  static bool exposes({required bool encrypted, BackupHeader? header}) =>
      !encrypted && (header?.includesSecrets ?? false);

  /// La misma copia tal como se haría hoy sin contraseña, o null si no hay nada
  /// que quitarle (o va cifrada). Lanza [BackupFormatException] si no se puede
  /// leer.
  static Future<Uint8List?> cleaned(Uint8List bytes) async {
    if (BackupCodec.looksEncrypted(bytes)) return null;
    final backup = await ParsedBackup.parse(await BackupCodec.decode(bytes));
    final old = backup.header;
    final db = getIt<AppDatabase>();
    final tables = BackupTables(db);

    var dirty = old.includesSecrets || backup.secrets.isNotEmpty;
    final settings = BackupCollector.openSettings(backup.settings);
    final models = {
      ...backup.otherModels,
      if (backup.ownModelSettings case final own? when own.isNotEmpty)
        await DeviceModel.current(): own,
    };
    final openModels = BackupCollector.openDeviceSettings(models);
    final playlists = [
      for (final p in backup.playlists)
        {
          ...p.toJson(includeSecrets: false),
          ...BackupCollector.openPlaylist(p),
        },
    ];
    final rows = <RowPage>[];
    for (final MapEntry(key: name, value: all) in backup.tables.entries) {
      final open = <SqlRow>[];
      for (final row in all) {
        final clean = tables.withoutAddresses(name, row);
        dirty = dirty || clean == null || !mapEquals(clean, row);
        if (clean != null) open.add(clean);
      }
      for (var i = 0; i == 0 || i < open.length; i += BackupTables.pageSize) {
        final end = i + BackupTables.pageSize;
        rows.add((
          table: name,
          rows: open.sublist(i, end > open.length ? open.length : end),
        ));
      }
      await Future<void>.delayed(Duration.zero);
    }
    dirty = dirty ||
        settings.length != backup.settings.length ||
        !_same(settings, backup.settings) ||
        !_same(openModels, models) ||
        [
          for (final p in backup.playlists)
            if (_exposed(p)) p,
        ].isNotEmpty;
    if (!dirty) return null;

    return BackupCodec.encode(
      BackupHeader(
        formatVersion: BackupCodec.formatVersion,
        appVersion: old.appVersion,
        appId: old.appId,
        // El formato 1 no lo decía, y sus filas ya se han pasado al de ahora.
        schemaVersion:
            old.formatVersion < 2 ? db.schemaVersion : old.schemaVersion,
        deviceModel: old.deviceModel,
        createdAt: old.createdAt,
        includesSecrets: false,
        automatic: old.automatic,
        settingsOnly: old.settingsOnly,
      ),
      {
        'settings': settings,
        'deviceSettings': openModels,
        if (!old.settingsOnly) 'playlists': playlists,
      },
      pages: Stream.fromIterable(rows),
    );
  }

  static bool _exposed(Playlist p) {
    final open = p.toJson(includeSecrets: false);
    return p.toJson().entries.any((e) => e.value != null && open[e.key] == null) ||
        BackupCollector.openPlaylist(p)['name'] != p.name;
  }

  static bool _same(Map<String, dynamic> a, Map<String, dynamic> b) =>
      a.length == b.length &&
      a.entries.every((e) {
        final other = b[e.key], mine = e.value;
        return mine is Map<String, dynamic> && other is Map<String, dynamic>
            ? _same(mine, other)
            : mine is List && other is List
                ? listEquals(mine, other)
                : mine == other;
      });

  /// ¿La hizo este mismo paquete? La versión de prueba y la de verdad pueden
  /// compartir Drive.
  static Future<bool> isOwn(BackupHeader? header) async {
    final id = header?.appId;
    if (id == null) return false;
    try {
      return id == (await PackageInfo.fromPlatform()).packageName;
    } catch (_) {
      return false;
    }
  }

  /// «Dejar»: no se vuelve a avisar de estas.
  static Future<void> keep(Iterable<String> ids) async => backupExposedKept
      .write({...await backupExposedKept.read(), ...ids}.toList());
}

/// Lo que cuenta el aviso de copias antiguas.
class ExposedBackups<T> {
  const ExposedBackups({
    this.own = const [],
    this.foreign = const [],
    this.unreadable = const [],
    required this.idOf,
  });

  /// Las hizo esta app: «Limpiar» las reescribe.
  final List<T> own;

  /// De otra app (o no dicen de cuál): solo se cuentan.
  final List<T> foreign;

  /// Id de las que no se pueden leer: quizá lleven claves.
  final List<String> unreadable;

  final String Function(T) idOf;

  bool get isEmpty => own.isEmpty && foreign.isEmpty && unreadable.isEmpty;

  Iterable<String> get ids =>
      [...own.map(idOf), ...foreign.map(idOf), ...unreadable];
}
