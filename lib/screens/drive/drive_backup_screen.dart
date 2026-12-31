import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/drive_connect.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/prefs/drive_prefs.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/backup/backup_widgets.dart';
import 'package:rensi_iptv/screens/drive/drive_connect_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_passphrase.dart';
import 'package:rensi_iptv/screens/drive/drive_restore_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_ui.dart';
import 'package:rensi_iptv/services/backup/old_backups.dart';
import 'package:rensi_iptv/services/drive/drive_backup.dart';
import 'package:rensi_iptv/services/drive/drive_device.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';

/// Copia de seguridad en Drive: estado, copiar ahora, restaurar, automática y
/// contraseña.
class DriveBackupScreen extends StatefulWidget {
  const DriveBackupScreen({super.key, required this.service, this.onRestored});

  final DriveService service;

  /// Qué hacer tras restaurar; por defecto, volver a arrancar la app.
  final VoidCallback? onRestored;

  @override
  State<DriveBackupScreen> createState() => _DriveBackupScreenState();
}

class _DriveBackupScreenState extends State<DriveBackupScreen> {
  DriveBackupState _state = const DriveBackupState();
  ExposedBackups<DriveBackupEntry>? _exposed;
  bool _looked = false;
  bool _auto = false;
  bool _encrypted = false;
  bool _working = false;
  bool _sync = false;
  bool _preview = false;
  bool _loaded = false;
  String _device = '';

  DriveService get _service => widget.service;

  @override
  void initState() {
    super.initState();
    _service.addListener(_load);
    _service.sync.addListener(_load);
    unawaited(_load());
  }

  @override
  void dispose() {
    _service.removeListener(_load);
    _service.sync.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final state = await _service.backup.state();
    final auto = await UserPreferences.getDriveBackupAuto();
    final sync = await UserPreferences.getDriveSyncEnabled();
    final preview = sync || await drivePreview.read();
    final pass = await _service.auth.store.readPassphrase();
    final device = await DriveDevice.current();
    if (!mounted) return;
    setState(() {
      _state = state;
      _auto = auto;
      _sync = sync;
      _preview = preview;
      _encrypted = pass != null;
      _device = device.name;
      _loaded = true;
    });
    if (_service.backupConnected && !_looked) {
      _looked = true;
      await _lookForExposed();
    }
  }

  /// Aparte y sin esperar: pregunta a Drive por cada copia sin contraseña.
  Future<void> _lookForExposed() async {
    try {
      final found = await _service.backup.exposed();
      if (mounted) setState(() => _exposed = found);
    } on DriveException {
      _looked = false; // se mirará al volver
    }
  }

  Future<void> _cleanExposed() async {
    final l = context.loc;
    String message;
    var isError = true;
    try {
      final failed = await withBackupProgress(context, l.bak_working,
          () => _service.backup.cleanExposed(_exposed?.own ?? const []));
      isError = failed > 0;
      message = isError ? l.bak_exposed_failed : l.bak_exposed_done;
    } on DriveException catch (e) {
      message = driveErrorText(l, e.error);
    }
    await _lookForExposed();
    if (mounted) RensiToast.show(context, message, isError: isError);
  }

  Future<void> _keepExposed() async {
    await OldBackups.keep([...?_exposed?.ids]);
    if (mounted) setState(() => _exposed = null);
  }

  Future<void> _connect() async {
    await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => DriveConnectScreen(service: _service),
    ));
  }

  Future<void> _backup() async {
    if (_working) return;
    setState(() => _working = true);
    DriveError? error;
    try {
      await _service.backup.backupNow();
    } on DriveException catch (e) {
      error = e.error;
    } catch (_) {
      error = DriveError.server;
    }
    if (!mounted) return;
    setState(() => _working = false);
    // Un permiso retirado cambia toda la pantalla.
    await _service.refresh();
    await _load();
    if (!mounted) return;
    final l = context.loc;
    RensiToast.show(
      context,
      error == null ? l.drv_backup_done : driveErrorText(l, error),
      isError: error != null,
      icon: error == null ? RensiIcons.check : null,
    );
  }

  Future<void> _toggleEncryption(bool on) async {
    if (!on) {
      await _service.setPassphrase(null);
    } else {
      final value = await askNewDrivePassphrase(context);
      if (value == null) return;
      await _service.setPassphrase(value);
    }
    await _load();
  }

  Future<void> _restore() async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => DriveRestoreScreen(
        service: _service,
        onRestored: widget.onRestored,
      ),
    ));
    await _load();
  }

  Future<void> _syncNow() async {
    final run = _service.sync.run();
    setState(() {});
    await run;
  }

  String? _syncStatus(BuildContext context) {
    final sync = _service.sync, at = sync.lastAt;
    if (sync.error != null) return driveErrorText(context.loc, sync.error!);
    return at == null ? null : driveDate(context, at);
  }

  String _status(BuildContext context) {
    final l = context.loc;
    final at = _state.lastAt;
    if (at == null) return l.drv_backup_never;
    return l.drv_backup_last(
        driveDate(context, at), _device, driveBytes(_state.lastSize));
  }

  @override
  Widget build(BuildContext context) {
    final l = context.loc;
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final error = _state.lastError;
    final Widget body;
    if (!_loaded) {
      body = const SizedBox.shrink();
    } else if (!_service.backupConnected) {
      final lost = _service.lostAccount;
      body = RensiStateView.empty(
        icon: RensiIcons.backup,
        title: lost.isEmpty ? l.drv_backup_title : l.drv_reconnect,
        message: lost.isEmpty
            ? '${l.drv_backup_intro}\n${l.aju_drive_no_password}'
                '\n${l.aju_drive_auto_off}'
            : l.drv_lost_account(lost),
        // Lo que NO lleva la copia se lee entero antes de conectar.
        messageLines: 16,
        actionLabel: lost.isEmpty ? l.drv_connect_action : l.drv_reconnect,
        onAction: _connect,
      );
    } else {
      body = DriveSettingsList(children: [
        Padding(
          padding: const EdgeInsets.only(bottom: RensiSpace.s4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_status(context), style: t.bodyLarge),
              if (_service.account.isNotEmpty)
                Text(l.drv_account(_service.account),
                    style: t.label.copyWith(color: c.text2)),
              if (!_encrypted)
                Padding(
                  padding: const EdgeInsets.only(top: RensiSpace.s2),
                  child: Text(l.aju_drive_no_password, style: t.label),
                ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: RensiSpace.s2),
                  child: Text(
                    l.drv_backup_last_failed(driveErrorText(l, error)),
                    style: t.label.copyWith(color: c.errorText),
                  ),
                ),
            ],
          ),
        ),
        if (_exposed case final exposed? when !exposed.isEmpty)
          ExposedBackupsNotice(
            exposed: exposed,
            title: l.bak_exposed_drive,
            onClean: _cleanExposed,
            onKeep: _keepExposed,
          ),
        RensiRowGroup(children: [
          RensiListRow(
            key: const ValueKey('f:drive-copia:ahora'),
            title: _working ? l.drv_backup_working : l.drv_backup_now,
            icon: RensiIcons.backup,
            autofocus: true,
            trailing: _working ? const RensiLoadingDots() : null,
            onPressed: _backup,
          ),
          RensiListRow(
            key: const ValueKey('f:drive-copia:restaurar'),
            title: l.drv_restore,
            icon: RensiIcons.history,
            chevron: true,
            onPressed: _restore,
          ),
        ]),
        const SizedBox(height: RensiSpace.s4),
        RensiRowGroup(children: [
          RensiListRow.toggle(
            key: const ValueKey('f:drive-copia:auto'),
            title: l.drv_backup_auto,
            subtitle: l.drv_backup_auto_help,
            icon: RensiIcons.refresh,
            on: _auto,
            onChanged: (v) async {
              await UserPreferences.setDriveBackupAuto(v);
              await _load();
            },
          ),
          RensiListRow.toggle(
            key: const ValueKey('f:drive-copia:cifrar'),
            title: l.drv_backup_encrypt,
            subtitle: l.drv_backup_encrypt_help,
            icon: RensiIcons.lock,
            on: _encrypted,
            onChanged: _toggleEncryption,
          ),
        ]),
        const SizedBox(height: RensiSpace.s4),
        RensiRowGroup(children: [
          RensiListRow.toggle(
            key: const ValueKey('f:drive-copia:vista-previa'),
            title: l.drv_preview,
            subtitle: l.aju_drive_preview_help,
            icon: RensiIcons.warning,
            on: _preview,
            onChanged: _service.setPreview,
          ),
          if (_preview)
            RensiListRow.toggle(
              key: const ValueKey('f:drive-copia:sincronizar'),
              title: l.drv_sync,
              subtitle: _encrypted ? l.drv_sync_help : l.aju_drive_sync_locked,
              icon: DriveIcons.sync,
              on: _sync && _encrypted,
              onChanged: _encrypted ? _service.setSyncEnabled : null,
            ),
          if (_sync && _encrypted)
            RensiListRow(
              key: const ValueKey('f:drive-copia:sincronizar-ahora'),
              title: l.drv_sync_now,
              subtitle: _syncStatus(context),
              icon: RensiIcons.refresh,
              trailing: _service.sync.isRunning
                  ? const RensiLoadingDots()
                  : null,
              onPressed: _syncNow,
            ),
        ]),
        // El mando no se detiene en un interruptor apagado: el motivo, entero.
        if (_preview && !_encrypted)
          Padding(
            padding: const EdgeInsets.only(top: RensiSpace.s2),
            child: Text(l.aju_drive_sync_locked, style: t.label),
          ),
        const SizedBox(height: RensiSpace.s3),
        Text(l.drv_backup_where, style: t.label.copyWith(color: c.text2)),
      ]);
    }
    return DrivePage(title: l.drv_backup_title, child: body);
  }
}
