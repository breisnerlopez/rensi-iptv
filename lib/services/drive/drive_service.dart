import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:rensi_iptv/repositories/prefs/drive_prefs.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/drive/drive_auth.dart';
import 'package:rensi_iptv/services/drive/drive_backup.dart';
import 'package:rensi_iptv/services/drive/drive_backup_scheduler.dart';
import 'package:rensi_iptv/services/drive/drive_client.dart';
import 'package:rensi_iptv/services/drive/drive_device.dart';
import 'package:rensi_iptv/services/drive/drive_endpoints.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_library.dart';
import 'package:rensi_iptv/services/drive/drive_playback.dart';
import 'package:rensi_iptv/services/drive/drive_source.dart';
import 'package:rensi_iptv/services/drive/drive_sync.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/screens/drive/received_settings.dart';
import 'package:rensi_iptv/services/sync/history_origin.dart';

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
    _restored = EventBus()
        .on<dynamic>('backup_restored')
        .listen((_) => unawaited(_afterRestore()));
  }

  late final StreamSubscription<void> _restored;

  @override
  void dispose() {
    unawaited(_restored.cancel());
    super.dispose();
  }

  /// La copia restaurada puede traer la cuenta, las carpetas y el cliente.
  Future<void> _afterRestore() async {
    try {
      auth.forgetCache();
      await auth.loadDesktopClient();
      await library.reload();
      await backup.markRestored();
      await refresh();
    } catch (_) {
      // Se leerá al volver a abrir la app.
    }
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
      s.library.onIndexed = DriveSource.publish;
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
      unawaited(s.refreshSource());
      // La sincronización fue una vista previa con su propio interruptor:
      // quien la tenía encendida la conserva, y el aviso ya no existe.
      final prefs = await SharedPreferences.getInstance();
      final fromPreview = prefs.containsKey(drivePreview.name);
      final wasOn = await UserPreferences.getDriveSyncEnabled();
      await drivePreview.remove();
      // Quien ya la usaba compartía seis ajustes: los demás no empiezan a
      // viajar sin que lo sepa. Hasta que conteste, sigue con esos seis.
      if (fromPreview && wasOn) {
        await driveSyncSettingsBasic.write(true);
        await driveSyncSettingsAsk.write(true);
      }
      unawaited(ReceivedSettings.askScopeWhenReady());
      await s.sync.load();
      await HistoryOrigin.load();
      ReceivedSettings.listen();
      if (!await UserPreferences.getDriveSyncEnabled()) return;
      await s.setSyncEnabled(true);
    } catch (_) {
      // La copia automática nunca puede impedir el arranque.
    }
  }

  /// Al abrir la app: la lista existe si hay carpetas elegidas, y se pone al día
  /// si lleva más de un día sin mirar. Sin permiso o sin red se queda como está.
  Future<void> refreshSource() async {
    try {
      await library.load();
      if (library.folders.isEmpty) return;
      if (await DriveSource.current() == null) {
        await DriveSource.publish(library);
      }
      if (libraryReady && library.isStale && !library.isIndexing) {
        await library.reindex();
      }
    } catch (_) {
      // Nunca puede impedir el arranque.
    }
  }

  bool _backupConnected = false;
  bool _picksFiles = false;
  bool _libraryConnected = false;
  String _account = '';
  String _rememberedAccount = '';

  bool get isConfigured => config.isConfigured;
  bool get backupConnected => _backupConnected;
  bool get libraryConnected => _libraryConnected;

  /// El permiso alcanza solo a lo que la persona eligió en Google.
  bool get picksFiles => _picksFiles;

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
    _picksFiles = _libraryConnected && !l!.canReadAll;
    _rememberedAccount = await UserPreferences.getDriveAccountLabel();
    _account = [l?.account, b?.account, _rememberedAccount]
        .firstWhere((a) => a != null && a.isNotEmpty, orElse: () => '')!;
    notifyListeners();
  }

  /// Tras conceder un permiso: averigua la cuenta y avisa a las pantallas.
  Future<void> onConnected(DriveGrant grant) async {
    // El servidor local recuerda el testigo anterior, que puede alcanzar menos.
    if (grant == DriveGrant.library) await DrivePlayback.stopProxy();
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

  /// Nombre de ESTE aparato para los demás. Vacío = su modelo. Se publica en
  /// la siguiente sincronización.
  Future<void> renameDevice(String name) async {
    await DriveDevice.rename(name);
    notifyListeners();
    if (await UserPreferences.getDriveSyncEnabled()) unawaited(sync.run());
  }

  /// La contraseña de las copias. La sincronización no depende de ella.
  Future<void> setPassphrase(String? value) =>
      auth.store.writePassphrase(value);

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

  /// Desvincula ESTE aparato. Los demás siguen conectados.
  Future<void> disconnect() async {
    for (final g in DriveGrant.values) {
      await auth.disconnect(g);
    }
    await _forgetAccount();
  }

  /// Retira el acceso de Rensi en Google y desconecta todos los aparatos.
  Future<void> disconnectEverywhere() async {
    await auth.revokeEverywhere();
    await _forgetAccount();
  }

  Future<void> _forgetAccount() async {
    sync.stop();
    await UserPreferences.setDriveSyncEnabled(false);
    await sync.forgetLocal();
    await DrivePlayback.stopProxy();
    await library.forget();
    await backup.clearState();
    await UserPreferences.setDriveAccountLabel('');
    await refresh();
  }
}
