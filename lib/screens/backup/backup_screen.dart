import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/prefs/copia_prefs.dart';
import 'package:rensi_iptv/services/backup/auto_backup.dart';
import 'package:rensi_iptv/services/backup/backup_local_store.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:share_plus/share_plus.dart';

import 'backup_widgets.dart';
import 'lan_link_dialog.dart';
import 'restore_flow.dart';
import 'restore_screen.dart';

Future<void> openBackupScreen(BuildContext context) => Navigator.of(context)
    .push<void>(MaterialPageRoute(builder: (_) => const BackupScreen()));

/// Ajustes → Copia de seguridad.
class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key, this.restart = restartAfterRestore});

  final Future<void> Function(BuildContext context) restart;

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  bool _loading = true;
  LocalBackup? _latest;
  DateTime? _undo;
  bool _auto = true;
  bool _autoFailed = false;
  BackupPlace _autoPlace = BackupPlace.app;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    LocalBackup? latest;
    try {
      latest = (await LocalBackupStore.instance.list()).firstOrNull;
    } catch (_) {/* sin almacenamiento: se dirá al intentar guardar */}
    final undo = await BackupService.undoPoint();
    final auto = await backupAuto.read();
    final failed = await backupLastFailed.read();
    final place = await backupAutoTarget.read();
    if (!mounted) return;
    setState(() {
      _latest = latest;
      _undo = undo;
      _auto = auto;
      _autoFailed = failed;
      _autoPlace = BackupPlace.values.byName(place);
      _loading = false;
    });
  }

  Future<String?> _askPassword() async {
    final accounts = await BackupService.hasAccounts();
    if (!mounted) return null;
    return askNewBackupPassword(context, recommended: accounts);
  }

  /// Contraseña y bytes de una copia nueva, o null si se cancela o falla.
  Future<Uint8List?> _build() async {
    final password = await _askPassword();
    if (password == null || !mounted) return null;
    return withBackupProgress(
      context,
      context.loc.bak_working,
      () => BackupService.exportBackupBytes(passphrase: password),
    );
  }

  /// Ejecuta una de las acciones de crear; un fallo se dice y no pasa nada más.
  Future<void> _guard(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      if (mounted) showBackupMessage(context, context.loc.bak_failed_create);
    }
  }

  Future<void> _create() => _guard(() async {
        final loc = context.loc;
        final store = LocalBackupStore.instance;
        final locations = await store.locations();
        if (!mounted) return;
        if (locations.isEmpty) return showBackupMessage(context, loc.bak_no_place);
        final location = locations.length == 1
            ? locations.single
            : await askBackupLocation(context, locations);
        if (location == null || !mounted) return;
        final bytes = await _build();
        if (bytes == null) return;
        await store.save(bytes, location);
        await _load();
        if (!mounted) return;
        showBackupMessage(
            context, loc.bak_saved(backupPlaceName(loc, location.place)));
      });

  Future<String> _nameFor(Uint8List bytes) => BackupService.suggestedFileName(
      encrypted: BackupService.looksEncrypted(bytes));

  Future<void> _toPhone() => _guard(() async {
        final bytes = await _build();
        if (bytes == null) return;
        final name = await _nameFor(bytes);
        if (mounted) {
          await showSendToPhone(context, bytes: bytes, fileName: name);
        }
      });

  Future<void> _share() => _guard(() async {
        final bytes = await _build();
        if (bytes == null) return;
        final name = await _nameFor(bytes);
        await SharePlus.instance.share(ShareParams(
          files: [XFile.fromData(bytes, mimeType: 'application/octet-stream')],
          fileNameOverrides: [name],
        ));
      });

  Future<void> _saveAs() => _guard(() async {
        final password = await _askPassword();
        if (password == null) return;
        await BackupService.exportToFile(passphrase: password);
      });

  Future<void> _openRestore() async {
    await Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => const RestoreScreen()));
    if (mounted) await _load();
  }

  Future<void> _undoRestore() async {
    final loc = context.loc;
    final ok = await confirmBackupAction(
      context,
      title: loc.bak_undo,
      body: loc.bak_undo_confirm,
      action: loc.bak_undo_action,
    );
    if (!ok || !mounted) return;
    try {
      await withBackupProgress(
          context, loc.bak_restoring, BackupService.undoLastRestore);
      if (mounted) await widget.restart(context);
    } catch (e) {
      if (mounted) showBackupMessage(context, backupErrorText(loc, e));
    }
  }

  Future<void> _setAuto(bool value) async {
    setState(() => _auto = value);
    await backupAuto.write(value);
    if (!value) return;
    await AutoBackup.runIfDue();
    if (mounted) await _load();
  }

  Future<void> _chooseAutoPlace() async {
    final locations = await LocalBackupStore.instance.locations();
    if (!mounted || locations.isEmpty) return;
    final chosen =
        await askBackupLocation(context, locations, selected: _autoPlace);
    if (chosen == null) return;
    await backupAutoTarget.write(chosen.place.name);
    if (mounted) setState(() => _autoPlace = chosen.place);
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    if (_loading) {
      return Scaffold(
        appBar: AppBar(title: Text(loc.bak_title)),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    final latest = _latest;
    final undo = _undo;
    final touch = !ResponsiveHelper.isDesktopOrTV(context);
    const chevron = Icon(Icons.chevron_right);
    return BackupPage(
      title: loc.bak_title,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 0, 6, 12),
          child: Text(
            '${latest == null ? loc.bak_status_none : loc.bak_status_latest(describeBackup(context, latest))}\n'
            '${loc.bak_local_warning}',
          ),
        ),
        BackupGroup(
          title: loc.bak_create_section,
          rows: [
            ListTile(
              autofocus: true,
              leading: const Icon(Icons.backup_outlined),
              title: Text(loc.bak_create),
              subtitle: Text(loc.bak_create_subtitle),
              trailing: chevron,
              onTap: _create,
            ),
            if (touch)
              ListTile(
                leading: const Icon(Icons.share_outlined),
                title: Text(loc.bak_share),
                trailing: chevron,
                onTap: _share,
              ),
            if (touch)
              ListTile(
                leading: const Icon(Icons.drive_folder_upload_outlined),
                title: Text(loc.bak_save_as),
                trailing: chevron,
                onTap: _saveAs,
              ),
            ListTile(
              leading: const Icon(Icons.qr_code_2),
              title: Text(touch ? loc.bak_to_device : loc.bak_to_phone),
              subtitle: Text(loc.bak_to_phone_subtitle),
              trailing: chevron,
              onTap: _toPhone,
            ),
          ],
        ),
        BackupGroup(
          title: loc.bak_restore_section,
          rows: [
            ListTile(
              leading: const Icon(Icons.settings_backup_restore),
              title: Text(loc.bak_restore),
              subtitle: Text(loc.bak_restore_subtitle),
              trailing: chevron,
              onTap: _openRestore,
            ),
            if (undo != null)
              ListTile(
                leading: const Icon(Icons.undo),
                title: Text(loc.bak_undo),
                subtitle: Text(loc.bak_undo_subtitle(backupDate(context, undo))),
                onTap: _undoRestore,
              ),
          ],
        ),
        BackupGroup(
          title: loc.bak_auto_section,
          rows: [
            SwitchListTile(
              secondary: const Icon(Icons.event_repeat),
              title: Text(loc.bak_auto_title),
              subtitle: Text(_auto && _autoFailed
                  ? loc.bak_auto_failed
                  : loc.bak_auto_subtitle),
              value: _auto,
              onChanged: _setAuto,
            ),
            if (_auto)
              ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: Text(loc.bak_auto_target),
                subtitle: Text(backupPlaceName(loc, _autoPlace)),
                trailing: chevron,
                onTap: _chooseAutoPlace,
              ),
          ],
        ),
      ],
    );
  }
}
