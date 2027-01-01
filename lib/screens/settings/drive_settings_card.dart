import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/drive/drive_backup_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_devices_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_library_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_ui.dart';
import 'package:rensi_iptv/services/drive/drive_backup.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';

/// Ajustes → «Google Drive»: copia de seguridad, vídeos propios y cuenta. No
/// ocupa nada si la app se compiló sin identificadores de Google.
class DriveSettingsCard extends StatefulWidget {
  const DriveSettingsCard({super.key, this.service});

  /// Sustituible en los tests; por defecto, el de la app.
  final DriveService? service;

  @override
  State<DriveSettingsCard> createState() => _DriveSettingsCardState();
}

class _DriveSettingsCardState extends State<DriveSettingsCard> {
  DriveService? _service;
  DriveBackupState _backup = const DriveBackupState();
  bool _syncOn = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _service?.removeListener(_refresh);
    _service?.sync.removeListener(_refresh);
    super.dispose();
  }

  Future<void> _load() async {
    final s = widget.service ?? await DriveService.instance();
    await s.library.load();
    if (!mounted) return;
    _service = s..addListener(_refresh);
    s.sync.addListener(_refresh);
    await s.sync.load();
    await _refresh();
  }

  Future<void> _refresh() async {
    final state = await _service!.backup.state();
    final sync = await UserPreferences.getDriveSyncEnabled();
    if (!mounted) return;
    setState(() {
      _backup = state;
      _syncOn = sync;
    });
  }

  Future<void> _open(Widget Function(DriveService) screen) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => screen(_service!)),
    );
    if (mounted) await _refresh();
  }

  Future<void> _disconnect() async {
    final l = context.loc;
    final ok = await showRensiDialog<bool>(
      context,
      title: l.drv_disconnect_title,
      message: l.drv_disconnect_body,
      actions: [
        RensiDialogAction(label: l.drv_cancel, value: false, autofocus: true),
        RensiDialogAction(
          label: l.drv_disconnect,
          value: true,
          style: RensiButtonStyle.destructive,
        ),
      ],
    );
    if (ok == true) await _service!.disconnect();
  }

  Future<void> _revoke() async {
    final l = context.loc;
    final ok = await showRensiDialog<bool>(
      context,
      title: l.drv_revoke_title,
      message: l.drv_revoke_body,
      actions: [
        RensiDialogAction(label: l.drv_cancel, value: false, autofocus: true),
        RensiDialogAction(
          label: l.drv_revoke_confirm,
          value: true,
          style: RensiButtonStyle.destructive,
        ),
      ],
    );
    if (ok != true) return;
    try {
      await _service!.disconnectEverywhere();
      if (mounted) {
        RensiToast.show(context, l.drv_revoke_done, icon: RensiIcons.check);
      }
    } on DriveException catch (e) {
      if (mounted) {
        RensiToast.show(context, driveErrorText(l, e.error), isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _service;
    if (s == null || !s.isConfigured) return const SizedBox.shrink();
    final l = context.loc;
    final last = _backup.lastAt;
    return RensiRowGroup(title: 'Google Drive', flat: true, children: [
        if (s.config.backupAvailable || s.backupConnected)
          RensiListRow(
            key: const ValueKey('f:ajustes:drive-copia'),
            title: l.drv_backup_title,
            subtitle: !s.backupConnected
                ? (s.lostAccount.isEmpty
                    ? l.drv_not_connected
                    : l.drv_reconnect)
                : _backup.lastError != null
                    ? driveErrorText(l, _backup.lastError!)
                    : last == null
                        ? l.drv_backup_never
                        : driveDate(context, last),
            chevron: true,
            onPressed: () => _open((s) => DriveBackupScreen(service: s)),
          ),
        if (s.config.backupAvailable || s.backupConnected)
          RensiListRow(
            key: const ValueKey('f:ajustes:drive-aparatos'),
            title: l.drv_devices_title,
            subtitle: s.backupConnected
                ? driveSyncSummary(context, s.sync, on: _syncOn)
                : l.drv_dev_off_short,
            chevron: true,
            onPressed: () => _open((s) => DriveDevicesScreen(service: s)),
          ),
        if (s.config.libraryAvailable)
          RensiListRow(
            key: const ValueKey('f:ajustes:drive-videos'),
            title: l.drv_library_title,
            subtitle: s.libraryConnected
                ? l.drv_n_videos(s.library.videos.length)
                : l.drv_not_connected,
            chevron: true,
            onPressed: () => _open((s) => DriveLibraryScreen(service: s)),
          ),
        if (s.isConnected)
          RensiListRow(
            key: const ValueKey('f:ajustes:drive-desvincular'),
            title: l.drv_disconnect,
            subtitle: s.account.isEmpty ? null : l.drv_account(s.account),
            destructive: true,
            onPressed: _disconnect,
          ),
        if (s.isConnected)
          RensiListRow(
            key: const ValueKey('f:ajustes:drive-retirar'),
            title: l.drv_revoke_all,
            subtitle: l.drv_revoke_all_help,
            destructive: true,
            onPressed: _revoke,
          ),
      ]);
  }
}
