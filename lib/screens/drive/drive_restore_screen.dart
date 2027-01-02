import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/backup/restore_flow.dart';
import 'package:rensi_iptv/screens/backup/restore_preview_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_ui.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/services/drive/drive_backup.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';
import '../../widgets/tv_only_guard.dart';

/// Copias de todos los aparatos; elegir una enseña lo que trae.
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
  bool _opening = false;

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

  /// Descarga la copia y la enseña con la misma vista previa que las de
  /// archivo: ahí se elige cómo combinarla y se confirma.
  Future<void> _restore(DriveBackupEntry entry) async {
    if (_opening) return;
    setState(() => _opening = true);
    var deleted = false;
    try {
      final bytes = await widget.service.backup.download(entry);
      if (mounted) deleted = await _review(entry, bytes);
    } on DriveException catch (e) {
      if (mounted) {
        RensiToast.show(context, driveErrorText(context.loc, e.error),
            isError: true);
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
    if (deleted && mounted) await _load();
  }

  Future<bool> _review(DriveBackupEntry entry, Uint8List bytes) async {
    Future<void> delete() => widget.service.backup.delete(entry);
    // Con la contraseña guardada en este aparato no hay que teclearla.
    final password = BackupService.looksEncrypted(bytes)
        ? await widget.service.auth.store.readPassphrase()
        : null;
    if (!mounted) return false;
    final BackupPreview preview;
    try {
      preview =
          await BackupService.previewBackupBytes(bytes, passphrase: password);
    } catch (_) {
      // Pide la contraseña o explica por qué no se puede abrir.
      return mounted && await reviewBackup(context, bytes, onDelete: delete);
    }
    if (!mounted) return false;
    final after = widget.onRestored;
    return await Navigator.of(context).push<bool>(MaterialPageRoute(
          builder: (_) => RestorePreviewScreen(
            bytes: bytes,
            preview: preview,
            password: password,
            onDelete: delete,
            restart: after == null
                ? restartAfterRestore
                : (_) async => after(),
          ),
        )) ??
        false;
  }

  @override
  Widget build(BuildContext context) =>
      TvOnlyGuard(reason: 'restaurar de Drive', child: _guarded(context));

  Widget _guarded(BuildContext context) {
    final l = context.loc;
    final m = RensiMetrics.of(context);
    final entries = _entries, error = _error;
    final Widget body;
    if (_opening) {
      body = DriveBusy(label: l.drv_opening_backup);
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
    return DrivePage(title: l.drv_restore, child: body);
  }
}
