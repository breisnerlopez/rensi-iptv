import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/tv/focus_highlight.dart';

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

  Future<void> _restore() async {
    final loc = context.loc;
    final BackupReport report;
    try {
      report = await withBackupProgress(
        context,
        loc.bak_restoring,
        () => BackupService.importBackupBytes(
          widget.bytes,
          passphrase: widget.password,
          strategy: _strategy,
        ),
      );
    } catch (e) {
      if (mounted) showBackupMessage(context, backupErrorText(loc, e));
      return;
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Text(loc.bak_done_title),
        content: Text([
          [
            '${loc.bak_lists}: ${report.total}',
            '${loc.bak_settings}: ${report.settings}',
            '${loc.bak_favorites}: ${report.favorites}',
            '${loc.bak_history}: ${report.history}',
          ].join(' · '),
          if (report.invalidItems > 0) loc.bak_damaged(report.invalidItems),
          if (report.canUndo) loc.bak_done_undo,
        ].join('\n\n')),
        actions: [
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context),
            child: Text(loc.bak_open),
          ),
        ],
      ),
    );
    if (mounted) await widget.restart(context);
  }

  Future<void> _delete() async {
    final loc = context.loc;
    final ok = await confirmBackupAction(
      context,
      title: loc.bak_delete,
      body: loc.bak_delete_confirm,
      action: loc.bak_delete_action,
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
        if (ResponsiveHelper.isDesktopOrTV(context))
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _contents(context, date)),
              const SizedBox(width: 16),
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
    final facts = <(String, String)>[
      (loc.bak_date, date == null ? loc.bak_unknown : backupDate(context, date)),
      (loc.bak_device, p.header.deviceModel ?? loc.bak_unknown),
      (loc.bak_version, p.header.appVersion ?? loc.bak_unknown),
      (
        loc.bak_lists,
        p.playlists.isEmpty
            ? '0'
            : p.playlists.map((l) => l.name).take(4).join(', ') +
                (p.playlists.length > 4 ? ' +${p.playlists.length - 4}' : ''),
      ),
      (loc.bak_settings, '${p.settings}'),
      (loc.bak_favorites, '${p.favorites}'),
      (loc.bak_history, '${p.history}'),
      if (p.reminders > 0) (loc.bak_reminders, '${p.reminders}'),
      if (p.accounts > 0) (loc.bak_accounts, '${p.accounts}'),
      if (p.hasParentalPin) (loc.bak_pin, loc.bak_included),
    ];
    final notes = [
      if (p.invalidItems > 0) loc.bak_damaged(p.invalidItems),
      if (!p.sameDevice && p.header.deviceModel != null)
        loc.bak_other_model_note,
    ];
    return BackupGroup(
      rows: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (label, value) in facts)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 2, child: Text(label)),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 3,
                        child: Text(
                          value,
                          textAlign: TextAlign.end,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ),
              for (final note in notes)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(note),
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
      BackupMergeStrategy.replace: (
        loc.bak_mode_replace,
        loc.bak_mode_replace_sub,
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FocusHighlight(
          shape: const StadiumBorder(),
          scale: 1,
          child: FilledButton.icon(
            autofocus: true,
            icon: const Icon(Icons.settings_backup_restore),
            onPressed: _restore,
            label: Text(loc.bak_restore_now),
          ),
        ),
        const SizedBox(height: 8),
        BackupGroup(
          title: loc.bak_mode_title,
          rows: [
            for (final MapEntry(key: mode, value: (title, subtitle))
                in modes.entries)
              Semantics(
                inMutuallyExclusiveGroup: true,
                checked: _strategy == mode,
                child: ListTile(
                  key: ValueKey(mode),
                  leading: Icon(_strategy == mode
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off),
                  title: Text(title),
                  subtitle: Text(subtitle),
                  onTap: () => setState(() => _strategy = mode),
                ),
              ),
          ],
        ),
        if (widget.onDelete != null)
          BackupGroup(
            rows: [
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: Text(loc.bak_delete),
                onTap: _delete,
              ),
            ],
          ),
      ],
    );
  }
}
