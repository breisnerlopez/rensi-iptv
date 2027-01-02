import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';

import '../repositories/prefs/pref_key.dart';
import '../repositories/prefs/prefs_registry.dart';
import 'backup/backup_collector.dart';
import 'backup/backup_format.dart';
import 'backup/backup_report.dart';
import 'backup/backup_restorer.dart';
import 'backup/device_model.dart';
import 'backup/restore_hooks.dart';
import 'backup/upgrade_guard.dart';
import 'parental_service.dart';

export '../repositories/prefs/pref_key.dart' show BackupDestination;
export 'backup/backup_format.dart' show BackupFormatException, BackupHeader;
export 'backup/backup_report.dart';

/// No se pudo guardar el estado actual: restaurar no tendría vuelta atrás.
class NoUndoException implements Exception {
  const NoUndoException();
}

/// Copia de seguridad: crear, mirar y restaurar.
///
/// Qué viaja lo decide `PrefsRegistry`; el formato del archivo está en
/// `BackupCodec`. Dónde se guarda la copia (archivo, teléfono, Drive) es cosa
/// de quien llama: aquí solo hay bytes.
class BackupService {
  // Una operación cada vez: la copia automática no debe leer un estado a medio
  // restaurar.
  static Future<void>? _last;

  static Future<T> _exclusive<T>(Future<T> Function() work) async {
    final previous = _last;
    final done = Completer<void>();
    final mine = _last = done.future;
    try {
      if (previous != null) await previous;
      return await work();
    } finally {
      if (identical(_last, mine)) _last = null;
      done.complete();
    }
  }

  /// Crea la copia completa. Con [passphrase] sale cifrada. [destination]
  /// deja fuera los secretos que no deben ir a ese destino. Sin
  /// [includeSecrets], el historial y los favoritos solo van si se pide con
  /// [includeActivity]. Con [settingsOnly]
  /// lleva solo los ajustes: ni listas, ni cuentas, ni historial.
  static Future<Uint8List> exportBackupBytes({
    String? passphrase,
    BackupDestination destination = BackupDestination.file,
    bool includeSecrets = true,
    bool? includeActivity,
    bool settingsOnly = false,
    bool automatic = false,
  }) =>
      _exclusive(() => _export(
            passphrase: passphrase,
            destination: destination,
            includeSecrets: includeSecrets,
            includeActivity: includeActivity,
            settingsOnly: settingsOnly,
            automatic: automatic,
          ));

  /// La copia que se queda en este aparato o en la carpeta que elija el usuario,
  /// a mano o automática. Lo lleva todo
  /// (claves de las listas, cuentas y PIN) también sin [passphrase], para poder
  /// recuperarlo tras reinstalar: lo decidió el dueño, y las pantallas avisan de
  /// que entonces va sin cifrar.
  static Future<Uint8List> exportLocal({
    String? passphrase,
    bool automatic = false,
  }) =>
      exportBackupBytes(passphrase: passphrase, automatic: automatic);

  /// Una copia que sale del aparato: a Drive, a otro aparato, a otra app. Sin
  /// [passphrase] no lleva claves, cuentas, PIN ni una sola
  /// dirección de las fuentes; sí ajustes, favoritos e historial.
  static Future<Uint8List> exportOutside({
    String? passphrase,
    BackupDestination destination = BackupDestination.file,
    bool settingsOnly = false,
    bool automatic = false,
  }) =>
      exportBackupBytes(
        passphrase: passphrase,
        destination: destination,
        includeSecrets: passphrase != null && passphrase.isNotEmpty,
        includeActivity: true,
        settingsOnly: settingsOnly,
        automatic: automatic,
      );

  static Future<Uint8List> _export({
    String? passphrase,
    BackupDestination destination = BackupDestination.file,
    bool includeSecrets = true,
    bool? includeActivity,
    bool settingsOnly = false,
    bool automatic = false,
  }) async =>
      BackupCodec.encode(
        await BackupCollector.header(
          includeSecrets: includeSecrets,
          settingsOnly: settingsOnly,
          automatic: automatic,
        ),
        await BackupCollector.payload(
          includeSecrets: includeSecrets,
          settingsOnly: settingsOnly,
          destination: destination,
        ),
        pages: (includeActivity ?? includeSecrets) && !settingsOnly
            ? BackupCollector.pages(includeSecrets: includeSecrets)
            : const Stream.empty(),
        passphrase: passphrase,
      );

  /// Lo que contiene una copia, comprobada entera y sin tocar nada. Lanza
  /// [BackupFormatException] si no se puede restaurar.
  static Future<BackupPreview> previewBackupBytes(
    Uint8List bytes, {
    String? passphrase,
  }) async {
    final backup = await ParsedBackup.parse(
        await BackupCodec.decode(bytes, passphrase: passphrase));
    return backup.preview(encrypted: looksEncrypted(bytes));
  }

  /// Restaura una copia (formato 1 o 2), entera o nada: si algo falla se
  /// lanza el error y el aparato queda como estaba. Antes guarda una
  /// instantánea a la que se vuelve con [undoLastRestore].
  ///
  /// Si no cabe, lanza [NoUndoException] sin tocar nada; tras avisar al
  /// usuario se puede repetir con [withoutUndo], salvo al reemplazarlo todo.
  ///
  /// Después hay que reabrir la app desde cero (`restartAfterRestore`).
  static Future<BackupReport> importBackupBytes(
    Uint8List bytes, {
    String? passphrase,
    BackupMergeStrategy strategy = BackupMergeStrategy.overwrite,
    bool withoutUndo = false,
  }) async {
    final report = await _exclusive(() async {
      // Lo que se escribiera ahora se perdería al terminar la actualización.
      if (UpgradeGuard.failure.value != null) {
        throw BackupFormatException('backup_read_only');
      }
      final backup = await ParsedBackup.parse(
          await BackupCodec.decode(bytes, passphrase: passphrase));
      // La copia cambia el PIN y lo que protege: hace falta el actual.
      await ParentalService.instance.checkRestoreAllowed();
      final undo = await _saveRestorePoint();
      if (undo == null &&
          (!withoutUndo || strategy == BackupMergeStrategy.replace)) {
        throw const NoUndoException();
      }
      return _run(backup, strategy, undo);
    });
    await RestoreHooks.notify();
    return report;
  }

  static Future<BackupReport> _run(
    ParsedBackup backup,
    BackupMergeStrategy strategy,
    File? undo, {
    bool fromHere = false,
  }) async {
    final marker = undo == null ? null : File('${undo.parent.path}/$_marker');
    if (marker != null) {
      // Entera o nada también aquí: una marca vacía dejaría a medias la
      // recuperación.
      final draft = File('${marker.path}.tmp');
      await draft.writeAsString(undo!.uri.pathSegments.last, flush: true);
      await draft.rename(marker.path);
    }
    final restorer = BackupRestorer(backup, strategy, fromHere: fromHere);
    var settled = true;
    final BackupReport report;
    try {
      report = (await restorer.run()).withUndo(undo != null);
      await RestoreHooks.markRestored();
    } on RollbackFailedException {
      settled = false; // la marca se queda: se repondrá al arrancar
      rethrow;
    } finally {
      if (settled) await marker?.delete();
    }
    await restorer.finish();
    // Los interruptores de «Detalles con alma» se pintan con lo último leído.
    // La restauración ya está hecha: que esto falle no la da por fallida ni
    // deja sin avisar a `RestoreHooks`.
    try {
      await AlmaSwitches.read();
    } catch (e) {
      debugPrint('AlmaSwitches tras restaurar: ${e.runtimeType}');
    }
    return report;
  }

  // ── Instantánea previa ───────────────────────────────────────────────────

  static const _marker = 'pending';
  static const _restorePointsKept = 2;

  static Future<Directory> _restorePoints() async => Directory(
      '${(await getApplicationSupportDirectory()).path}/restore-points');

  /// Hace fallar la instantánea, como en una TV sin espacio.
  @visibleForTesting
  static bool debugNoSpace = false;

  /// Null si no se pudo escribir (sin espacio).
  static Future<File?> _saveRestorePoint() async {
    File? file;
    try {
      if (debugNoSpace) throw const FileSystemException('sin espacio');
      final dir = await (await _restorePoints()).create(recursive: true);
      final stamp = DateTime.now().millisecondsSinceEpoch;
      file = File('${dir.path}/restore-$stamp.json');
      await file.writeAsBytes(await _export(), flush: true);
      final all = await _listRestorePoints(dir);
      for (final old in all.skip(_restorePointsKept)) {
        await old.delete();
      }
      return file;
    } catch (e) {
      debugPrint('BackupService: sin instantánea previa (${e.runtimeType})');
      try {
        await file?.delete(); // a medias no sirve para volver
      } catch (_) {}
      return null;
    }
  }

  /// De la más reciente a la más antigua.
  static Future<List<File>> _listRestorePoints(Directory dir) async {
    if (!await dir.exists()) return const [];
    final files = await dir
        .list()
        .where((e) => e is File && e.path.endsWith('.json'))
        .cast<File>()
        .toList();
    return files..sort((a, b) => b.path.compareTo(a.path));
  }

  static Future<File?> _latestRestorePoint() async {
    try {
      return (await _listRestorePoints(await _restorePoints())).firstOrNull;
    } catch (_) {
      return null;
    }
  }

  /// Fecha del estado al que volvería [undoLastRestore], o null si no hay.
  static Future<DateTime?> undoPoint() async {
    final file = await _latestRestorePoint();
    if (file == null) return null;
    final stamp =
        RegExp(r'restore-(\d+)').firstMatch(file.path)?.group(1) ?? '';
    final ms = int.tryParse(stamp);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  /// Vuelve al estado anterior a la última restauración. Null si no hay
  /// ninguno guardado.
  static Future<BackupReport?> undoLastRestore() async {
    final report = await _exclusive(() async {
      final file = await _latestRestorePoint();
      if (file == null) return null;
      await ParentalService.instance.checkRestoreAllowed();
      final backup = await ParsedBackup.parse(
          await BackupCodec.decode(await file.readAsBytes()));
      final report = await _run(backup, BackupMergeStrategy.replace, file,
          fromHere: true);
      await file.delete();
      return report.withUndo(false);
    });
    if (report != null) await RestoreHooks.notify();
    return report;
  }

  /// Al arrancar: si la app murió a mitad de una restauración, vuelve al
  /// estado anterior. Devuelve true si hubo que hacerlo.
  static Future<bool> recoverInterruptedRestore() => _exclusive(() async {
        final dir = await _restorePoints();
        final marker = File('${dir.path}/$_marker');
        if (!await marker.exists()) return false;
        final name = (await marker.readAsBytes()).map(String.fromCharCode).join();
        var file = File('${dir.path}/$name');
        // Marca ilegible: la restauración a medias es siempre la última.
        if (!RegExp(r'^restore-\d+\.json$').hasMatch(name) ||
            !await file.exists()) {
          final latest = await _latestRestorePoint();
          if (latest == null) {
            await marker.delete();
            return false;
          }
          file = latest;
        }
        final backup = await ParsedBackup.parse(
            await BackupCodec.decode(await file.readAsBytes()));
        await _run(backup, BackupMergeStrategy.replace, file,
          fromHere: true);
        return true;
      });

  // ── Nombres anteriores ───────────────────────────────────────────────────

  static Future<Uint8List> exportBytes({
    String? passphrase,
    bool includeSecrets = true,
  }) =>
      exportBackupBytes(
        passphrase: passphrase,
        includeSecrets: includeSecrets,
      );

  static Future<BackupReport> importBytes(
    Uint8List bytes, {
    String? passphrase,
    BackupMergeStrategy strategy = BackupMergeStrategy.overwrite,
  }) =>
      importBackupBytes(bytes, passphrase: passphrase, strategy: strategy);

  static bool looksEncrypted(Uint8List bytes) =>
      BackupCodec.looksEncrypted(bytes);

  // ── Archivos ─────────────────────────────────────────────────────────────

  /// La copia llevaría la sesión de alguna cuenta (Trakt, Drive…).
  static Future<bool> hasAccounts() async {
    final stored = await SecretPref.storage.readAll();
    return stored.keys.any((k) {
      final secret = PrefsRegistry.findSecret(k);
      return secret != null && secret.isAccount && secret.scope.travels;
    });
  }

  /// `rensi-backup-<aparato>-<fecha>.json`, o `.aipbak` si va cifrada.
  static Future<String> suggestedFileName({
    bool encrypted = false,
    bool automatic = false,
    DateTime? now,
  }) async {
    final device = (await DeviceModel.current())
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final t = now ?? DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final stamp = '${t.year}${two(t.month)}${two(t.day)}'
        '-${two(t.hour)}${two(t.minute)}${two(t.second)}';
    return 'rensi-backup-$device-$stamp'
        '${automatic ? '-auto' : ''}${encrypted ? '.aipbak' : '.json'}';
  }

  /// Guarda con el selector de documentos del sistema (móvil). False si el
  /// usuario lo cierra.
  static Future<bool> exportToFile({
    String? passphrase,
  }) async {
    final bytes = await exportLocal(passphrase: passphrase);
    // Same FileType.any rationale as the import picker — the SAF picker on
    // some Android TV firmwares (Mi Box, certain Realtek boxes) rejects
    // the MIME-constrained intent and would otherwise throw here.
    final path = await FilePicker.platform.saveFile(
      fileName:
          await suggestedFileName(encrypted: passphrase?.isNotEmpty ?? false),
      type: FileType.any,
      bytes: bytes,
    );
    return path != null;
  }

  /// Maximum size we will accept for a remote backup file. Matches the
  /// M3U URL fetcher's cap so a buggy or malicious URL can't OOM the app.
  static const int _maxRemoteBackupBytes = 50 * 1024 * 1024;

  /// Downloads a backup file from an http(s) URL and returns the raw bytes.
  ///
  /// Intended as an SAF-less alternative for Android TV boxes (Mi Box,
  /// etc.) whose stripped DocumentsUI rejects the file picker. The caller
  /// keeps using [importBytes] on the result, so the encryption /
  /// schema / merge logic stays in one place.
  ///
  /// Throws [BackupFormatException] with codes:
  ///   - `backup_url_invalid`    — scheme / parse error
  ///   - `backup_url_too_large`  — content-length exceeds [_maxRemoteBackupBytes]
  ///   - `backup_url_http_error` — non-2xx response
  ///   - `backup_url_fetch_failed` — network / IO failure
  static Future<Uint8List> fetchBackupFromUrl(String url) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !(uri.isScheme('http') || uri.isScheme('https'))) {
      throw BackupFormatException('backup_url_invalid', url);
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 60));
      final response =
          await request.close().timeout(const Duration(seconds: 60));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw BackupFormatException(
          'backup_url_http_error',
          'HTTP ${response.statusCode}',
        );
      }
      if (response.contentLength > _maxRemoteBackupBytes) {
        throw BackupFormatException(
          'backup_url_too_large',
          '${response.contentLength}',
        );
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response) {
        builder.add(chunk);
        if (builder.length > _maxRemoteBackupBytes) {
          throw BackupFormatException('backup_url_too_large', '${builder.length}');
        }
      }
      return builder.takeBytes();
    } on BackupFormatException {
      rethrow;
    } catch (e) {
      throw BackupFormatException('backup_url_fetch_failed', scrubCredentials(e));
    } finally {
      client.close(force: true);
    }
  }
}
