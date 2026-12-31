import 'dart:async';

import 'package:flutter/material.dart';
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
    if (found == null) {
      return Scaffold(
        appBar: AppBar(title: Text(loc.bak_restore)),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    return BackupPage(
      title: loc.bak_restore,
      children: [
        BackupGroup(
          title: loc.bak_found_section,
          rows: [
            if (found.isEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(loc.bak_found_none),
                ),
              ),
            for (final (index, backup) in found.indexed)
              ListTile(
                key: ValueKey(backup.file.path),
                autofocus: index == 0,
                leading: Icon(backup.encrypted
                    ? Icons.lock_outline
                    : Icons.inventory_2_outlined),
                title: Text(describeBackup(context, backup)),
                subtitle: Text([
                  backupPlaceName(loc, backup.place),
                  if (backup.automatic) loc.bak_automatic,
                  if (backup.encrypted) loc.bak_protect_yes,
                ].join(' · ')),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _openLocal(backup),
              ),
          ],
        ),
        BackupGroup(
          title: loc.bak_other_sources,
          rows: [
            ListTile(
              autofocus: found.isEmpty,
              leading: const Icon(Icons.phone_android),
              title: Text(loc.bak_from_phone),
              subtitle: Text(loc.bak_to_phone_subtitle),
              trailing: const Icon(Icons.chevron_right),
              onTap: _fromPhone,
            ),
            ListTile(
              leading: const Icon(Icons.folder_open),
              title: Text(loc.bak_from_file),
              trailing: const Icon(Icons.chevron_right),
              onTap: _fromFile,
            ),
            ListTile(
              leading: const Icon(Icons.link),
              title: Text(loc.bak_from_url),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => restoreFromUrl(context),
            ),
          ],
        ),
      ],
    );
  }
}
