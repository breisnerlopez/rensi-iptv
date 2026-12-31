import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/copia_parts.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/backup/backup_local_store.dart';
import 'package:rensi_iptv/utils/picker_helper.dart';

import 'backup_widgets.dart';
import 'lan_link_dialog.dart';
import 'restore_flow.dart';

/// Las copias que hay en este aparato y las demás formas de traer una.
class RestoreScreen extends StatefulWidget {
  const RestoreScreen({super.key});

  @override
  State<RestoreScreen> createState() => _RestoreScreenState();
}

class _RestoreScreenState extends State<RestoreScreen> {
  List<LocalBackup>? _found;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    var found = const <LocalBackup>[];
    try {
      found = await LocalBackupStore.instance.list();
    } catch (_) {/* sin almacenamiento: quedan las otras formas */}
    if (mounted) setState(() => _found = found);
  }

  Future<void> _openLocal(LocalBackup backup) async {
    try {
      final bytes = await backup.file.readAsBytes();
      if (!mounted) return;
      final deleted = await reviewBackup(
        context,
        bytes,
        onDelete: backup.file.delete,
      );
      if (deleted) await _load();
    } catch (_) {
      if (!mounted) return;
      showBackupMessage(context, context.loc.bak_err_corrupt);
      await _load();
    }
  }

  Future<void> _fromPhone() async {
    final bytes = await showReceiveFromPhone(context);
    if (bytes != null && mounted) await reviewBackup(context, bytes);
  }

  Future<void> _fromFile() async {
    try {
      final picked = await pickFileBytes(
        context: context,
        title: context.loc.bak_from_file,
        extensions: const ['json', 'aipbak'],
      );
      if (picked != null && mounted) await reviewBackup(context, picked.bytes);
    } catch (_) {
      if (mounted) showBackupMessage(context, context.loc.bak_err_format);
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final found = _found;
    if (found == null) return BackupPage(title: loc.bak_restore);
    return BackupPage(
      title: loc.bak_restore,
      children: [
        BackupGroup(
          title: loc.bak_found_section,
          rows: [
            if (found.isEmpty)
              Padding(
                padding: const EdgeInsets.all(RensiSpace.s3),
                child: Text(loc.bak_found_none),
              ),
            for (final (index, backup) in found.indexed)
              BackupRow(
                key: ValueKey(backup.file.path),
                autofocus: index == 0,
                icon: backup.encrypted ? RensiIcons.lock : CopiaIcons.archive,
                title: describeBackup(context, backup),
                subtitle: [
                  backupPlaceName(loc, backup.place),
                  if (backup.automatic) loc.bak_automatic,
                  if (backup.encrypted) loc.bak_protect_yes,
                  if (backup.header?.settingsOnly ?? false)
                    loc.bak_settings_only_note,
                ].join(' · '),
                chevron: true,
                onPressed: () => _openLocal(backup),
              ),
          ],
        ),
        BackupGroup(
          title: loc.bak_other_sources,
          rows: [
            BackupRow(
              autofocus: found.isEmpty,
              icon: CopiaIcons.phone,
              title: loc.bak_from_phone,
              subtitle: loc.bak_to_phone_subtitle,
              chevron: true,
              onPressed: _fromPhone,
            ),
            BackupRow(
              icon: CopiaIcons.folder,
              title: loc.bak_from_file,
              chevron: true,
              onPressed: _fromFile,
            ),
            BackupRow(
              icon: CopiaIcons.link,
              title: loc.bak_from_url,
              chevron: true,
              onPressed: () => restoreFromUrl(context),
            ),
          ],
        ),
      ],
    );
  }
}
