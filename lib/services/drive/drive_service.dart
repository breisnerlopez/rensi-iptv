import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/drive/drive_auth.dart';
import 'package:rensi_iptv/services/drive/drive_backup.dart';
import 'package:rensi_iptv/services/drive/drive_backup_scheduler.dart';
import 'package:rensi_iptv/services/drive/drive_client.dart';
import 'package:rensi_iptv/services/drive/drive_endpoints.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_library.dart';
import 'package:rensi_iptv/services/drive/drive_sync.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';

/// Punto de entrada único a Google Drive: qué está configurado, qué está
/// conectado, la copia y la biblioteca de vídeos.
class DriveService extends ChangeNotifier {
  DriveService({
    required this.auth,
    DriveBackup? backup,
    DriveLibrary? library,
    DriveSync? sync,
  })  : backup = backup ?? DriveBackup(auth: auth),
        library = library ?? DriveLibrary(auth: auth),
        sync = sync ?? DriveSync(auth: auth) {
    scheduler = DriveBackupScheduler(backup: this.backup);
  }

  /// La de [auth]: cambia si el usuario pone su propio cliente.
  DriveConfig get config => auth.config;
  final DriveAuth auth;
  final DriveBackup backup;
  final DriveLibrary library;
  final DriveSync sync;
  late final DriveBackupScheduler scheduler;

  static DriveService? _instance;
  static Future<DriveService>? _creating;

  static Future<DriveService> instance() async {
    final ready = _instance;
    if (ready != null) return ready;
    return _creating ??= () async {
      final config = await DriveConfig.load();
      final s = DriveService(
        auth: DriveAuth(config: config, client: http.Client()),
      );
      await s.auth.loadDesktopClient();
      await s.refresh();
      return _instance ??= s;
    }();
  }

  @visibleForTesting
  static set debugInstance(DriveService? value) {
    _instance = value;
    _creating = null;
  }

  /// Arranca la copia automática. Se llama una vez al iniciar la app; no hace
  /// nada si no hay identificadores o no hay cuenta conectada.
  static Future<void> startAutoBackup() async {
    try {
      final s = await instance();
      if (!s.config.isConfigured) return;
      s.scheduler.start();
      if (await UserPreferences.getDriveSyncEnabled()) s.sync.start();
    } catch (_) {
      // La copia automática nunca puede impedir el arranque.
    }
  }

  bool _backupConnected = false;
  bool _libraryConnected = false;
  String _account = '';
  String _rememberedAccount = '';

  bool get isConfigured => config.isConfigured;
  bool get backupConnected => _backupConnected;
  bool get libraryConnected => _libraryConnected;

  /// Hay vídeos que enseñar: con cuenta o solo por enlaces.
  bool get libraryReady => _libraryConnected || library.hasLinks;
  bool get isConnected => _backupConnected || _libraryConnected;

  /// Cuenta conectada ahora.
  String get account => _account;

  /// Hubo una cuenta (en este aparato o en el de la copia restaurada) y ya no
  /// hay permiso: se ofrece «Reconectar».
  String get lostAccount => isConnected ? '' : _rememberedAccount;

  Future<void> refresh() async {
    final b = await auth.tokens(DriveGrant.backup);
    final l = await auth.tokens(DriveGrant.library);
    _backupConnected = await auth.backupGrant() != null;
    _libraryConnected = l?.canReadLibrary ?? false;
    _rememberedAccount = await UserPreferences.getDriveAccountLabel();
    _account = [l?.account, b?.account, _rememberedAccount]
        .firstWhere((a) => a != null && a.isNotEmpty, orElse: () => '')!;
    notifyListeners();
  }

  /// Tras conceder un permiso: averigua la cuenta y avisa a las pantallas.
  Future<void> onConnected(DriveGrant grant) async {
    try {
      final about = await DriveClient(auth: auth, grant: grant).about();
      final t = await auth.tokens(grant);
      if (t != null && about.account.isNotEmpty) {
        await auth.save(grant, t.copyWith(account: about.account));
        await UserPreferences.setDriveAccountLabel(about.account);
      }
    } on DriveException {
      // Sin nombre de cuenta se sigue: el permiso ya está guardado.
    }
    await refresh();
    scheduler.start();
  }

  Future<void> setSyncEnabled(bool on) async {
    await UserPreferences.setDriveSyncEnabled(on);
    if (on) {
      sync.start();
      unawaited(sync.run());
    } else {
      sync.stop();
    }
    notifyListeners();
  }

  Future<void> disconnect() async {
    sync.stop();
    await sync.forgetLocal();
    await UserPreferences.setDriveSyncEnabled(false);
    for (final g in DriveGrant.values) {
      await auth.disconnect(g);
    }
    await library.forget();
    await backup.clearState();
    await UserPreferences.setDriveAccountLabel('');
    await refresh();
  }
}
