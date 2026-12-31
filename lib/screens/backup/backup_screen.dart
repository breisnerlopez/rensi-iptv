import 'dart:async';
import 'dart:io' show exit;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/copia_parts.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/prefs/copia_prefs.dart';
import 'package:rensi_iptv/services/backup/auto_backup.dart';
import 'package:rensi_iptv/services/backup/backup_defaults.dart';
import 'package:rensi_iptv/services/backup/backup_local_store.dart';
import 'package:rensi_iptv/services/backup/upgrade_guard.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/shared_files.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';
import 'package:share_plus/share_plus.dart';

import 'backup_widgets.dart';
import 'lan_link_dialog.dart';
import 'restore_flow.dart';
import 'restore_screen.dart';

Future<void> openBackupScreen(BuildContext context) => Navigator.of(context)
    .push<void>(MaterialPageRoute(builder: (_) => const BackupScreen()));

/// Ajustes → Copia de seguridad.
class BackupScreen extends StatefulWidget {
  const BackupScreen({
    super.key,
    this.restart = restartAfterRestore,
    this.closeApp = _exitApp,
  });

  final Future<void> Function(BuildContext context) restart;

  /// Termina el proceso: la base de datos se sustituye al volver a abrir.
  final void Function() closeApp;

  static void _exitApp() => exit(0);

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  bool _loading = true;
  LocalBackup? _latest;
  DateTime? _undo;
  PreUpgradeState? _before;
  bool _auto = true;
  bool _autoFailed = false;
  BackupPlace _autoPlace = BackupPlace.app;
  bool _autoKept = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    LocalBackup? latest;
    BackupLocation? target;
    try {
      latest = (await LocalBackupStore.instance.list()).firstOrNull;
      // El sitio de verdad: el elegido puede no estar o necesitar permiso.
      target = await LocalBackupStore.instance
          .locationFor((await AutoBackup.target()).name);
    } catch (_) {/* sin almacenamiento: se dirá al intentar guardar */}
    final undo = await BackupService.undoPoint();
    final before = await UpgradeGuard.available();
    final auto = await backupAuto.read();
    final failed = await backupLastFailed.read();
    final place = target?.place ?? await AutoBackup.target();
    if (!mounted) return;
    setState(() {
      _latest = latest;
      _undo = undo;
      _before = before;
      _auto = auto;
      _autoFailed = failed;
      _autoPlace = place;
      _autoKept = target?.public ?? false;
      _loading = false;
    });
  }

  Future<String?> _askPassword({bool local = false}) async {
    // Sin ella, las claves y las cuentas van a la vista o no van.
    final secrets = await BackupService.hasAccounts() ||
        (await PlaylistService.getPlaylists()).isNotEmpty;
    if (!mounted) return null;
    return askNewBackupPassword(context, recommended: secrets, local: local);
  }

  /// Contraseña y bytes de una copia nueva, o null si se cancela o falla.
  /// [settingsOnly] no lleva secretos: no hace falta protegerla. [local]: se
  /// queda en este aparato y lo lleva todo. [asked]: la contraseña, si ya se
  /// preguntó.
  Future<Uint8List?> _build({
    bool settingsOnly = false,
    bool local = false,
    String? asked,
  }) async {
    final password =
        settingsOnly ? '' : asked ?? await _askPassword(local: local);
    if (password == null || !mounted) return null;
    return withBackupProgress(
      context,
      password.isEmpty ? context.loc.bak_working : context.loc.bak_encrypting,
      () => local && !settingsOnly
          ? BackupService.exportLocal(passphrase: password)
          : BackupService.exportOutside(
              passphrase: password,
              settingsOnly: settingsOnly,
            ),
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

  /// Los sitios donde guardar. En Android 10 y anteriores Descargas solo está si
  /// hay permiso: se pide ahora, que es cuando se entiende para qué.
  Future<List<BackupLocation>> _locations() async {
    final files = SharedFiles.instance;
    if (await files.writingNeedsAccess() &&
        await files.access() == FileAccess.askable) {
      await files.request();
    }
    return LocalBackupStore.instance.locations();
  }

  Future<void> _create({bool settingsOnly = false}) => _guard(() async {
        final loc = context.loc;
        final store = LocalBackupStore.instance;
        final locations = await _locations();
        if (!mounted) return;
        if (locations.isEmpty) return showBackupMessage(context, loc.bak_no_place);
        String? password;
        if (!settingsOnly && BackupDefaults.byProtection) {
          password = await _askPassword(local: true);
          if (password == null || !mounted) return;
        }
        final location = locations.length == 1
            ? locations.single
            : await askBackupLocation(context, locations,
                selected: BackupDefaults.place(plain: password == ''));
        if (location == null || !mounted) return;
        final bytes = await _build(
            settingsOnly: settingsOnly, local: true, asked: password);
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
        final password = await _askPassword(local: true);
        if (password == null || !mounted) return;
        // El selector también enseña carpetas de la nube.
        if (password.isEmpty) {
          final loc = context.loc;
          final ok = await confirmBackupAction(
            context,
            title: loc.bak_plain_title,
            body: loc.bak_plain_confirm,
            action: loc.bak_plain_action,
          );
          if (!ok || !mounted) return;
        }
        await withBackupProgress(
          context,
          password.isEmpty
              ? context.loc.bak_working
              : context.loc.bak_encrypting,
          () => BackupService.exportToFile(passphrase: password),
        );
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
    if (!await parentalAllowsRestore(context) || !mounted) return;
    try {
      await withBackupProgress(
          context, loc.bak_restoring, BackupService.undoLastRestore);
      if (mounted) await widget.restart(context);
    } catch (e) {
      if (mounted) showBackupMessage(context, backupErrorText(loc, e));
    }
  }

  Future<void> _rollBackUpgrade(PreUpgradeState state) async {
    final loc = context.loc;
    final ok = await confirmBackupAction(
      context,
      title: loc.bak_rollback,
      body: loc.bak_rollback_confirm,
      action: loc.bak_rollback_action,
    );
    if (!ok || !mounted) return;
    if (!await parentalAllowsRestore(context)) return;
    try {
      await UpgradeGuard.request(state);
      widget.closeApp();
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
    final locations = await _locations();
    if (!mounted || locations.isEmpty) return;
    final chosen =
        await askBackupLocation(context, locations, selected: _autoPlace);
    if (chosen == null) return;
    await backupAutoTarget.write(chosen.place.name);
    if (!mounted) return;
    setState(() {
      _autoPlace = chosen.place;
      _autoKept = chosen.public;
    });
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    if (_loading) return BackupPage(title: loc.bak_title);
    final latest = _latest;
    final undo = _undo;
    final before = _before;
    final touch = !RensiFormFactor.of(context).isTv;
    return BackupPage(
      title: loc.bak_title,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(
              start: RensiSpace.s3, end: RensiSpace.s3, bottom: RensiSpace.s4),
          child: Text(
            '${latest == null ? loc.bak_status_none : loc.bak_status_latest(describeBackup(context, latest))}\n'
            '${loc.bak_local_warning}',
            style: RensiType.of(context)
                .label
                .copyWith(color: RensiColors.of(context).text2),
          ),
        ),
        BackupGroup(
          title: loc.bak_create_section,
          rows: [
            BackupRow(
              autofocus: true,
              icon: CopiaIcons.create,
              title: loc.bak_create,
              subtitle: loc.bak_create_subtitle,
              chevron: true,
              onPressed: _create,
            ),
            if (touch)
              BackupRow(
                icon: RensiIcons.share,
                title: loc.bak_share,
                chevron: true,
                onPressed: _share,
              ),
            if (touch)
              BackupRow(
                icon: CopiaIcons.saveAs,
                title: loc.bak_save_as,
                chevron: true,
                onPressed: _saveAs,
              ),
            BackupRow(
              icon: CopiaIcons.qr,
              title: touch ? loc.bak_to_device : loc.bak_to_phone,
              subtitle: loc.bak_to_phone_subtitle,
              chevron: true,
              onPressed: _toPhone,
            ),
            BackupRow(
              icon: CopiaIcons.settingsOnly,
              title: loc.bak_settings_only,
              subtitle: loc.bak_settings_only_sub,
              chevron: true,
              onPressed: () => _create(settingsOnly: true),
            ),
          ],
        ),
        BackupGroup(
          title: loc.bak_restore_section,
          rows: [
            BackupRow(
              icon: CopiaIcons.restore,
              title: loc.bak_restore,
              subtitle: loc.bak_restore_subtitle,
              chevron: true,
              onPressed: _openRestore,
            ),
            if (undo != null)
              BackupRow(
                icon: CopiaIcons.undo,
                title: loc.bak_undo,
                subtitle: loc.bak_undo_subtitle(backupDate(context, undo)),
                onPressed: _undoRestore,
              ),
            if (before != null)
              BackupRow(
                icon: CopiaIcons.rollback,
                title: loc.bak_rollback,
                subtitle:
                    loc.bak_undo_subtitle(backupDate(context, before.date)),
                onPressed: () => _rollBackUpgrade(before),
              ),
          ],
        ),
        BackupGroup(
          title: loc.bak_auto_section,
          rows: [
            BackupRow(
              icon: CopiaIcons.weekly,
              title: loc.bak_auto_title,
              subtitle: _auto && _autoFailed
                  ? loc.bak_auto_failed
                  : loc.bak_auto_subtitle,
              on: _auto,
              onPressed: () => _setAuto(!_auto),
            ),
            if (_auto)
              BackupRow(
                icon: CopiaIcons.folder,
                title: loc.bak_auto_target,
                subtitle: '${backupPlaceName(loc, _autoPlace)} · '
                    '${backupPlaceFate(loc, kept: _autoKept)}',
                chevron: true,
                onPressed: _chooseAutoPlace,
              ),
          ],
        ),
      ],
    );
  }
}
