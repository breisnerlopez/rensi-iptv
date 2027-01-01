import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/copia_parts.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/backup/same_account.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';

import 'backup_widgets.dart';
import 'restore_flow.dart';

/// Lo que trae una copia y qué hacer con lo que ya hay. Nada cambia hasta
/// pulsar «Restaurar».
class RestorePreviewScreen extends StatefulWidget {
  const RestorePreviewScreen({
    super.key,
    required this.bytes,
    required this.preview,
    this.password,
    this.onDelete,
    this.restart = restartAfterRestore,
  });

  final Uint8List bytes;
  final BackupPreview preview;
  final String? password;

  /// Borra el archivo de la copia; null si no es de este aparato.
  final Future<void> Function()? onDelete;
  final Future<void> Function(BuildContext context) restart;

  @override
  State<RestorePreviewScreen> createState() => _RestorePreviewScreenState();
}

class _RestorePreviewScreenState extends State<RestorePreviewScreen> {
  var _strategy = BackupMergeStrategy.overwrite;

  /// Alguna lista de la copia se quedará sin sus claves: ni vienen ni están ya
  /// en este aparato.
  bool _asksAccess = false;

  @override
  void initState() {
    super.initState();
    if (!_open) return;
    unawaited(() async {
      final local = await PlaylistService.getPlaylists();
      final here = {
        for (final p in local)
          if (!p.lacksAccess) p.id,
      };
      final lists = widget.preview.playlists;
      final ids = IdRemap.between(lists, local, open: true);
      if (mounted && lists.any((p) => !here.contains(ids.id(p.id)))) {
        setState(() => _asksAccess = true);
      }
    }());
  }

  /// La copia se hizo sin contraseña: no lleva claves.
  bool get _open =>
      !widget.preview.header.includesSecrets &&
      !widget.preview.header.settingsOnly;

  Future<void> _restore({bool withoutUndo = false}) async {
    final loc = context.loc;
    if (!withoutUndo && !await parentalAllowsRestore(context)) return;
    if (!mounted) return;
    final BackupReport report;
    try {
      report = await withBackupProgress(
        context,
        loc.bak_restoring,
        () => BackupService.importBackupBytes(
          widget.bytes,
          passphrase: widget.password,
          strategy: _strategy,
          withoutUndo: withoutUndo,
        ),
      );
    } on NoUndoException {
      if (mounted) await _withoutSpace();
      return;
    } catch (e) {
      if (mounted) showBackupMessage(context, backupErrorText(loc, e));
      return;
    }
    if (!mounted) return;
    await showRensiDialog<void>(
      context,
      dismissible: false,
      title: loc.bak_done_title,
      message: [
        [
          '${loc.bak_lists}: ${report.total}',
          '${loc.bak_settings}: ${report.settings}',
          '${loc.bak_favorites}: ${report.favorites}',
          '${loc.bak_history}: ${report.history}',
        ].join(' · '),
        if (_asksAccess) loc.bak_no_access_note,
        if (report.invalidItems > 0) loc.bak_damaged(report.invalidItems),
        if (report.adjustedForDevice.isNotEmpty) loc.bak_fit_note,
        if (report.canUndo) loc.bak_done_undo,
      ].join('\n\n'),
      actions: [
        RensiDialogAction(
          label: loc.bak_open,
          value: null,
          style: RensiButtonStyle.primary,
        ),
      ],
    );
    if (mounted) await widget.restart(context);
  }

  /// No cabe el estado actual: seguir es cosa del usuario, y reemplazarlo todo
  /// sin poder volver atrás no se ofrece.
  Future<void> _withoutSpace() async {
    final loc = context.loc;
    if (_strategy == BackupMergeStrategy.replace) {
      await showRensiDialog<void>(
        context,
        title: loc.bak_no_undo_title,
        message: loc.bak_no_undo_replace,
        actions: [RensiDialogAction(label: loc.bak_close, value: null)],
      );
      return;
    }
    final ok = await confirmBackupAction(
      context,
      title: loc.bak_no_undo_title,
      body: loc.bak_no_undo_body,
      action: loc.bak_no_undo_action,
      destructive: true,
    );
    if (ok && mounted) await _restore(withoutUndo: true);
  }

  Future<void> _delete() async {
    final loc = context.loc;
    final ok = await confirmBackupAction(
      context,
      title: loc.bak_delete,
      body: loc.bak_delete_confirm,
      action: loc.bak_delete_action,
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await widget.onDelete!();
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) showBackupMessage(context, loc.bak_delete_failed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final p = widget.preview;
    final date = p.header.createdAt;
    return BackupPage(
      title: loc.bak_preview_title,
      children: [
        if (RensiFormFactor.of(context).isTv)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _contents(context, date)),
              const SizedBox(width: RensiSpace.s4),
              Expanded(child: _actions(context)),
            ],
          )
        else ...[
          _contents(context, date),
          _actions(context),
        ],
      ],
    );
  }

  Widget _contents(BuildContext context, DateTime? date) {
    final loc = context.loc;
    final p = widget.preview;
    final onlySettings = p.header.settingsOnly;
    final device = backupDeviceName(p.header.deviceModel ?? '');
    final facts = <(String, String)>[
      (loc.bak_date, date == null ? loc.bak_unknown : backupDate(context, date)),
      (loc.bak_device, device.isEmpty ? loc.bak_unknown : device),
      (loc.bak_version, p.header.appVersion ?? loc.bak_unknown),
      if (!onlySettings)
        (
          loc.bak_lists,
          p.playlists.isEmpty
              ? '0'
              : p.playlists.map((l) => l.name).take(4).join(', ') +
                  (p.playlists.length > 4 ? ' +${p.playlists.length - 4}' : ''),
        ),
      (loc.bak_settings, '${p.settings}'),
      if (!onlySettings) (loc.bak_favorites, '${p.favorites}'),
      if (!onlySettings) (loc.bak_history, '${p.history}'),
      if (p.reminders > 0) (loc.bak_reminders, '${p.reminders}'),
      if (p.accounts > 0) (loc.bak_accounts, '${p.accounts}'),
      if (p.hasParentalPin) (loc.bak_pin, loc.bak_included),
    ];
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final notes = [
      if (_asksAccess) loc.bak_no_access_note,
      if (onlySettings) loc.bak_settings_only_note,
      if (p.header.formatVersion == 1) loc.bak_old_format_note,
      if (p.invalidItems > 0) loc.bak_damaged(p.invalidItems),
      if (!p.sameDevice && p.header.deviceModel != null)
        loc.bak_other_model_note,
    ];
    return BackupGroup(
      rows: [
        Padding(
          padding: const EdgeInsets.all(RensiSpace.s3),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (label, value) in facts)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: RensiSpace.s1),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 2,
                        child: Text(label,
                            style: t.body.copyWith(color: c.text2)),
                      ),
                      const SizedBox(width: RensiSpace.s3),
                      Expanded(
                        flex: 3,
                        child: Text(
                          value,
                          textAlign: TextAlign.end,
                          style: t.bodyStrong,
                        ),
                      ),
                    ],
                  ),
                ),
              for (final note in notes)
                Padding(
                  padding: const EdgeInsets.only(top: RensiSpace.s3),
                  child: Text(note,
                      style: t.label.copyWith(color: c.text2)),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _actions(BuildContext context) {
    final loc = context.loc;
    final modes = {
      BackupMergeStrategy.overwrite: (loc.bak_mode_merge, loc.bak_mode_merge_sub),
      BackupMergeStrategy.keepLocal: (loc.bak_mode_keep, loc.bak_mode_keep_sub),
      // Una copia de solo ajustes no sabe qué más había: no reemplaza nada.
      if (!widget.preview.header.settingsOnly)
        BackupMergeStrategy.replace: (
        loc.bak_mode_replace,
        _open ? loc.bak_mode_replace_open : loc.bak_mode_replace_sub,
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RensiButton.primary(
          autofocus: true,
          expand: true,
          icon: CopiaIcons.restore,
          label: loc.bak_restore_now,
          onPressed: _restore,
        ),
        const SizedBox(height: RensiSpace.s4),
        BackupGroup(
          title: loc.bak_mode_title,
          rows: [
            for (final MapEntry(key: mode, value: (title, subtitle))
                in modes.entries)
              BackupRow(
                key: ValueKey(mode),
                chosen: _strategy == mode,
                title: title,
                subtitle: subtitle,
                onPressed: () => setState(() => _strategy = mode),
              ),
          ],
        ),
        if (widget.onDelete != null)
          BackupGroup(
            rows: [
              BackupRow(
                icon: RensiIcons.delete,
                destructive: true,
                title: loc.bak_delete,
                onPressed: _delete,
              ),
            ],
          ),
      ],
    );
  }
}
