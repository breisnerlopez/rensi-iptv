import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/copia_parts.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/backup/backup_local_store.dart';
import 'package:rensi_iptv/services/shared_files.dart';
import 'package:rensi_iptv/utils/picker_helper.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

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
  FileAccess _access = FileAccess.granted;
  bool _canPick = false;

  /// Hay un selector de Android que funciona: con él se abre cualquier copia
  /// sin dar ningún permiso.
  bool _systemPicks = false;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // El permiso puede haberse dado en los ajustes de Android.
    _lifecycle = AppLifecycleListener(onResume: () {
      if (_access == FileAccess.blocked) unawaited(_load());
    });
    unawaited(_load());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    var found = const <LocalBackup>[];
    try {
      found = await LocalBackupStore.instance.list();
    } catch (_) {/* sin almacenamiento: quedan las otras formas */}
    final files = SharedFiles.instance;
    final canPick = await hasFileChoice();
    final systemPicks = !ResponsiveHelper.isTelevisionDevice &&
        await files.hasSystemPicker() == true;
    var access = await files.access();
    // Android no dice que ya no va a preguntar hasta que se le pide.
    if (access == FileAccess.askable && _access == FileAccess.blocked) {
      access = FileAccess.blocked;
    }
    if (!mounted) return;
    setState(() {
      _found = found;
      _access = access;
      _canPick = canPick;
      _systemPicks = systemPicks;
    });
  }

  /// Las copias de antes de reinstalar son, para Android, de otra app: sin
  /// permiso no salen en la lista ni se sabe que están.
  Future<void> _findOld() async {
    final files = SharedFiles.instance;
    if (_access == FileAccess.blocked) {
      if (!await files.openSettings() && mounted) {
        showBackupMessage(context, context.loc.bak_access_denied);
      }
      return;
    }
    // Android lo pide por un nombre que no hace pensar en copias.
    final go = await showRensiDialog<bool>(
      context,
      title: context.loc.bak_access_title,
      message: context.loc.bak_access_why,
      actions: [
        RensiDialogAction(
          label: context.loc.bak_continue,
          value: true,
          autofocus: true,
        ),
        RensiDialogAction(label: context.loc.cancel, value: false),
      ],
    );
    if (go != true || !mounted) return;
    final access = await files.request();
    if (!mounted) return;
    if (access != FileAccess.granted) {
      setState(() => _access = access);
      showBackupMessage(context, context.loc.bak_access_denied);
      return;
    }
    // La fila enfocada va a desaparecer: se vuelve a montar la lista para que
    // el foco caiga en la primera copia.
    setState(() => _found = null);
    await WidgetsBinding.instance.endOfFrame;
    await _load();
  }

  Future<void> _openLocal(LocalBackup backup) async {
    try {
      final bytes = await backup.file.readAsBytes();
      if (!mounted) return;
      final deleted = await reviewBackup(
        context,
        bytes,
        onDelete: () => LocalBackupStore.instance.delete(backup),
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
        extensions: const ['json', 'aipbak', 'json.srt', 'aipbak.srt'],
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
            if (_systemPicks)
              BackupRow(
                autofocus: found.isEmpty,
                icon: CopiaIcons.folder,
                title: loc.bak_from_file,
                subtitle: loc.bak_from_file_sub,
                chevron: true,
                onPressed: _fromFile,
              )
            else if (_access != FileAccess.granted)
              BackupRow(
                autofocus: found.isEmpty,
                icon: RensiIcons.search,
                title: loc.bak_find_old,
                subtitle: loc.bak_find_old_sub,
                onPressed: _findOld,
              ),
          ],
        ),
        BackupGroup(
          title: loc.bak_other_sources,
          rows: [
            BackupRow(
              autofocus: found.isEmpty &&
                  _access == FileAccess.granted &&
                  !_systemPicks,
              icon: CopiaIcons.phone,
              title: loc.bak_from_phone,
              subtitle: loc.bak_to_phone_subtitle,
              chevron: true,
              onPressed: _fromPhone,
            ),
            if (_canPick && !_systemPicks)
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
