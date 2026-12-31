import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/app_initializer_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_passphrase.dart';
import 'package:rensi_iptv/screens/drive/drive_ui.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/services/drive/drive_backup.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';

/// Copias de todos los aparatos; elegir una pide confirmación y la aplica.
class DriveRestoreScreen extends StatefulWidget {
  const DriveRestoreScreen({super.key, required this.service, this.onRestored});

  final DriveService service;
  final VoidCallback? onRestored;

  @override
  State<DriveRestoreScreen> createState() => _DriveRestoreScreenState();
}

class _DriveRestoreScreenState extends State<DriveRestoreScreen> {
  List<DriveBackupEntry>? _entries;
  DriveError? _error;
  bool _restoring = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() => _entries = _error = null);
    try {
      final entries = await widget.service.backup.list();
      if (mounted) setState(() => _entries = entries);
    } on DriveException catch (e) {
      if (mounted) setState(() => _error = e.error);
    }
  }

  String _summary(DriveBackupEntry e) {
    final l = context.loc;
    return [
      if (e.playlists != null) l.drv_n_lists(e.playlists!),
      if (e.history != null) l.drv_n_history(e.history!),
      driveBytes(e.size),
      if (e.encrypted) l.drv_with_password,
    ].join(' · ');
  }

  Future<void> _restore(DriveBackupEntry entry) async {
    final l = context.loc;
    final device =
        entry.deviceName.isEmpty ? l.drv_unknown_device : entry.deviceName;
    final ok = await showRensiDialog<bool>(
      context,
      title: l.drv_restore_confirm_title,
      message: '$device · ${driveDate(context, entry.date)}\n'
          '${_summary(entry)}\n\n${l.drv_restore_confirm_body}',
      actions: [
        RensiDialogAction(label: l.drv_cancel, value: false, autofocus: true),
        RensiDialogAction(
          label: l.drv_restore_confirm,
          value: true,
          style: RensiButtonStyle.destructive,
        ),
      ],
    );
    if (ok != true || !mounted) return;
    setState(() => _restoring = true);
    try {
      final done = await _apply(entry);
      if (!mounted) return;
      if (!done) return setState(() => _restoring = false);
      await widget.service.sync.forgetLocal();
      await widget.service.refresh();
      if (!mounted) return;
      RensiToast.show(context, l.drv_restore_done, icon: RensiIcons.check);
      final after = widget.onRestored;
      if (after != null) return after();
      // Todo pudo cambiar (fuentes, última lista): se vuelve a arrancar.
      await Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => const AppInitializerScreen()),
        (_) => false,
      );
    } on DriveException catch (e) {
      _failed(driveErrorText(l, e.error));
    } on BackupFormatException catch (e) {
      _failed(e.code == 'backup_schema_unsupported'
          ? l.drv_restore_newer
          : l.drv_restore_invalid);
    } catch (_) {
      _failed(l.drv_restore_invalid);
    }
  }

  void _failed(String message) {
    if (!mounted) return;
    setState(() => _restoring = false);
    RensiToast.show(context, message, isError: true);
  }

  /// Devuelve false si se canceló al pedir la contraseña.
  Future<bool> _apply(DriveBackupEntry entry) async {
    final backup = widget.service.backup;
    final Uint8List bytes = await backup.download(entry);
    if (!BackupService.looksEncrypted(bytes)) {
      await backup.restore(bytes);
      return true;
    }
    // Primero la contraseña guardada: en el mismo aparato no hay que teclear.
    var pass = await widget.service.auth.store.readPassphrase();
    var asked = false;
    while (true) {
      if (pass == null) {
        if (!mounted) return false;
        pass = await askDrivePassphrase(context, wrong: asked);
        asked = true;
        if (pass == null) return false;
      }
      try {
        await backup.restore(bytes, passphrase: pass);
        return true;
      } on BackupFormatException catch (e) {
        if (e.code != 'backup_passphrase_invalid') rethrow;
        pass = null;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.loc;
    final m = RensiMetrics.of(context);
    final entries = _entries, error = _error;
    final Widget body;
    if (_restoring) {
      body = DriveBusy(label: l.drv_restoring);
    } else if (error != null) {
      body = RensiStateView.error(
          message: driveErrorText(l, error), onAction: _load);
    } else if (entries == null) {
      body = DriveBusy(label: l.drv_loading_backups);
    } else if (entries.isEmpty) {
      body = RensiStateView.empty(
        icon: RensiIcons.backup,
        title: l.drv_no_backups_title,
        message: l.drv_no_backups_body,
        actionLabel: l.drv_back,
        onAction: () => Navigator.of(context).pop(),
      );
    } else {
      body = ListView.builder(
        padding: EdgeInsets.fromLTRB(m.marginH, 0, m.marginH, m.marginV),
        itemCount: entries.length,
        itemBuilder: (context, i) {
          final e = entries[i];
          final device =
              e.deviceName.isEmpty ? l.drv_unknown_device : e.deviceName;
          return RensiListRow(
            key: ValueKey('f:drive-restaurar:${e.id}'),
            autofocus: i == 0,
            icon: e.encrypted ? RensiIcons.lock : RensiIcons.backup,
            title: '$device · ${driveDate(context, e.date)}',
            subtitle: _summary(e),
            onPressed: () => _restore(e),
          );
        },
      );
    }
    return PopScope(
      // Interrumpir a medias dejaría la configuración mezclada.
      canPop: !_restoring,
      child: DrivePage(title: l.drv_restore, child: body),
    );
  }
}
