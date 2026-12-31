import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show md5, sha256;
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/services/drive/drive_auth.dart';
import 'package:rensi_iptv/services/drive/drive_client.dart';
import 'package:rensi_iptv/services/drive/drive_device.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/playlist_service.dart';

/// Una copia guardada en Drive.
class DriveBackupEntry {
  DriveBackupEntry(this.file);

  final DriveFile file;

  static const kindKey = 'rensi_kind';
  static const kindValue = 'backup';
  static const deviceIdKey = 'rensi_device';
  static const deviceNameKey = 'rensi_device_name';
  static const playlistsKey = 'rensi_playlists';
  static const historyKey = 'rensi_history';

  String get id => file.id;
  String get deviceId => file.properties[deviceIdKey] ?? '';
  String get deviceName => file.properties[deviceNameKey] ?? '';
  DateTime get date =>
      file.modified ?? DateTime.fromMillisecondsSinceEpoch(0);
  int get size => file.size;
  bool get encrypted => file.name.endsWith('.aipbak');
  int? get playlists => int.tryParse(file.properties[playlistsKey] ?? '');
  int? get history => int.tryParse(file.properties[historyKey] ?? '');
}

/// Lo último que se sabe de la copia de ESTE aparato (no viaja en la copia).
class DriveBackupState {
  const DriveBackupState({
    this.lastAt,
    this.lastSize = 0,
    this.lastError,
    this.fingerprint = '',
  });

  final DateTime? lastAt;
  final int lastSize;
  final DriveError? lastError;

  /// Huella de fuentes y ajustes en la última copia, para saber si cambiaron.
  final String fingerprint;

  Map<String, dynamic> toJson() => {
        if (lastAt != null) 'at': lastAt!.toUtc().toIso8601String(),
        'size': lastSize,
        if (lastError != null) 'error': lastError!.name,
        'fp': fingerprint,
      };

  factory DriveBackupState.parse(String raw) {
    try {
      final j = jsonDecode(raw) as Map;
      return DriveBackupState(
        lastAt: DateTime.tryParse('${j['at']}')?.toLocal(),
        lastSize: (j['size'] as num?)?.toInt() ?? 0,
        lastError: DriveError.values
            .where((e) => e.name == j['error'])
            .firstOrNull,
        fingerprint: '${j['fp'] ?? ''}',
      );
    } catch (_) {
      return const DriveBackupState();
    }
  }
}

typedef BackupExport = Future<Uint8List> Function({String? passphrase});
typedef BackupImport = Future<BackupImportResult> Function(
  Uint8List bytes, {
  String? passphrase,
});

/// Copias de la app en la carpeta «Rensi IPTV» del Drive del usuario.
///
/// Cada copia es un archivo nuevo: dos aparatos nunca se pisan. Se conservan
/// [keepPerDevice] por aparato.
class DriveBackup {
  DriveBackup({
    required this.auth,
    BackupExport? export,
    BackupImport? import,
    Future<DriveDevice> Function()? device,
    this.retryDelay = const Duration(seconds: 1),
  })  : _export = export ?? _defaultExport,
        _import = import ?? _defaultImport,
        _device = device ?? DriveDevice.current;

  static Future<Uint8List> _defaultExport({String? passphrase}) =>
      BackupService.exportBytes(passphrase: passphrase);
  static Future<BackupImportResult> _defaultImport(
    Uint8List bytes, {
    String? passphrase,
  }) =>
      BackupService.importBytes(bytes, passphrase: passphrase);

  final DriveAuth auth;
  final BackupExport _export;
  final BackupImport _import;
  final Future<DriveDevice> Function() _device;
  final Duration retryDelay;

  static const keepPerDevice = 10;
  static const folderName = 'Rensi IPTV';
  static const _folderKind = 'backups';

  Future<DriveClient> _client() async {
    final grant = await auth.backupGrant();
    if (grant == null) throw const DriveException(DriveError.notConnected);
    return DriveClient(auth: auth, grant: grant, retryDelay: retryDelay);
  }

  static String _byKind(String kind) =>
      "properties has { key='${DriveBackupEntry.kindKey}' and value='$kind' } "
      'and trashed = false';

  /// Todas las copias de todos los aparatos, la más reciente primero. Se buscan
  /// por marca y no por carpeta: si el usuario las mueve, siguen apareciendo.
  Future<List<DriveBackupEntry>> list() async {
    final client = await _client();
    final files = await client.listAll(
      _byKind(DriveBackupEntry.kindValue),
      orderBy: 'modifiedTime desc',
      limit: 500,
    );
    return [for (final f in files) DriveBackupEntry(f)]
      ..sort((a, b) => b.date.compareTo(a.date));
  }

  Future<DriveBackupEntry>? _running;

  /// Hace una copia ahora. Dos llamadas a la vez comparten la misma.
  Future<DriveBackupEntry> backupNow() =>
      _running ??= _backupNow().whenComplete(() => _running = null);

  Future<DriveBackupEntry> _backupNow() async {
    final before = await state();
    try {
      final fingerprint = await sourcesFingerprint();
      final client = await _client();
      final device = await _device();
      final passphrase = await auth.store.readPassphrase();
      final plain = await _export();
      final bytes =
          passphrase == null ? plain : await _export(passphrase: passphrase);
      final counts = _counts(plain);
      final now = auth.now();
      String two(int n) => '$n'.padLeft(2, '0');
      final stamp = '${now.year}-${two(now.month)}-${two(now.day)}'
          '-${two(now.hour)}${two(now.minute)}';
      final slug = device.name
          .toLowerCase()
          .replaceAll(RegExp('[^a-z0-9]+'), '-')
          .replaceAll(RegExp(r'^-+|-+$'), '');
      final file = await client.upload(
        name: 'rensi-backup-$slug-$stamp.${passphrase == null ? 'json' : 'aipbak'}',
        bytes: bytes,
        mimeType: passphrase == null
            ? 'application/json'
            : 'application/octet-stream',
        parentId: await folderIn(client),
        properties: {
          DriveBackupEntry.kindKey: DriveBackupEntry.kindValue,
          DriveBackupEntry.deviceIdKey: device.id,
          DriveBackupEntry.deviceNameKey: _clip(device.name),
          if (counts.$1 != null) DriveBackupEntry.playlistsKey: '${counts.$1}',
          if (counts.$2 != null) DriveBackupEntry.historyKey: '${counts.$2}',
        },
      );
      if (file.md5.isNotEmpty && file.md5 != md5.convert(bytes).toString()) {
        throw const DriveException(DriveError.invalidResponse, 'md5');
      }
      await _save(DriveBackupState(
        lastAt: now,
        lastSize: bytes.length,
        fingerprint: fingerprint,
      ));
      await _rotate(client, device.id, keep: file.id);
      return DriveBackupEntry(file);
    } on DriveException catch (e) {
      await _save(DriveBackupState(
        lastAt: before.lastAt,
        lastSize: before.lastSize,
        lastError: e.error,
        fingerprint: before.fingerprint,
      ));
      rethrow;
    }
  }

  /// Drive limita cada propiedad a 124 bytes entre clave y valor.
  static String _clip(String s) => s.length <= 30 ? s : s.substring(0, 30);

  /// La carpeta «Rensi IPTV» de Drive; la crea si falta.
  static Future<String> folderIn(DriveClient client) async {
    final found = await client.listAll(_byKind(_folderKind), limit: 10);
    for (final f in found) {
      if (f.isFolder) return f.id;
    }
    final made = await client.createFolder(
      folderName,
      properties: const {DriveBackupEntry.kindKey: _folderKind},
    );
    return made.id;
  }

  /// Borra las copias viejas de este aparato. Nunca las de otros, y un fallo
  /// aquí no estropea una copia que ya está a salvo.
  Future<void> _rotate(
    DriveClient client,
    String deviceId, {
    required String keep,
  }) async {
    try {
      final mine = (await list()).where((b) => b.deviceId == deviceId);
      for (final old in mine.skip(keepPerDevice)) {
        if (old.id != keep) await client.delete(old.id);
      }
    } on DriveException {
      // Se reintenta en la próxima copia.
    }
  }

  Future<void> delete(DriveBackupEntry entry) async =>
      (await _client()).delete(entry.id);

  Future<Uint8List> download(DriveBackupEntry entry) async {
    final bytes = await (await _client()).download(entry.id);
    if (entry.file.md5.isNotEmpty &&
        entry.file.md5 != md5.convert(bytes).toString()) {
      throw const DriveException(DriveError.invalidResponse, 'md5');
    }
    return bytes;
  }

  /// Aplica una copia ya descargada. Lanza [BackupFormatException] si la
  /// contraseña no es correcta o el archivo no es una copia.
  Future<BackupImportResult> restore(
    Uint8List bytes, {
    String? passphrase,
  }) async {
    final result = await _import(bytes, passphrase: passphrase);
    // Lo recién restaurado no es un cambio del usuario: sin esto, a los diez
    // minutos subiría una copia idéntica.
    final s = await state();
    await _save(DriveBackupState(
      lastAt: s.lastAt,
      lastSize: s.lastSize,
      lastError: s.lastError,
      fingerprint: await sourcesFingerprint(),
    ));
    return result;
  }

  Future<DriveBackupState> state() async =>
      DriveBackupState.parse(await UserPreferences.getDriveBackupState());

  Future<void> _save(DriveBackupState s) =>
      UserPreferences.setDriveBackupState(jsonEncode(s.toJson()));

  /// Al desvincular la cuenta, su estado deja de tener sentido.
  Future<void> clearState() => UserPreferences.setDriveBackupState('');

  static (int?, int?) _counts(Uint8List plain) {
    try {
      final j = jsonDecode(utf8.decode(plain)) as Map;
      int? len(Object? v) => v is List ? v.length : null;
      return (len(j['playlists']), len(j['watchHistory']));
    } catch (_) {
      return (null, null);
    }
  }

  /// Claves que cambian solas al usar la app; no cuentan como «ajustes
  /// cambiados».
  static const _volatile = {'last_playlist', 'volume', 'recent.searches'};

  /// Huella de fuentes y ajustes. Vacía si no hay ninguna fuente: una app
  /// recién instalada no debe subir copias vacías sola.
  static Future<String> sourcesFingerprint() async {
    final playlists = await PlaylistService.getPlaylists();
    if (playlists.isEmpty) return '';
    final settings = await UserPreferences.exportSettings();
    final keys = settings.keys.where((k) => !_volatile.contains(k)).toList()
      ..sort();
    final lists = [for (final p in playlists) jsonEncode(p.toJson())]..sort();
    final text = jsonEncode([
      lists,
      for (final k in keys) [k, settings[k]],
    ]);
    return sha256.convert(utf8.encode(text)).toString();
  }
}
