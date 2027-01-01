import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/drive_connect.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/drive/drive_connect_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_passphrase.dart';
import 'package:rensi_iptv/screens/drive/drive_ui.dart';
import 'package:rensi_iptv/services/drive/drive_device.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';
import 'package:rensi_iptv/services/drive/drive_sync.dart';
import 'package:rensi_iptv/widgets/tv/tv_field_traversal.dart';

/// Una línea para Ajustes: apagada, cuándo fue la última o qué falló.
String driveSyncSummary(
  BuildContext context,
  DriveSync sync, {
  required bool on,
}) {
  final l = context.loc;
  if (!on) return l.drv_dev_off_short;
  if (sync.error != null) {
    return l.drv_dev_failed(driveErrorText(l, sync.error!));
  }
  final at = sync.lastAt;
  return at == null ? l.drv_dev_never : l.drv_dev_last(driveDate(context, at));
}

/// «Mis aparatos»: encender la sincronización, ver cómo va, poner nombre a
/// este aparato y quitar los que ya no se usan.
class DriveDevicesScreen extends StatefulWidget {
  const DriveDevicesScreen({super.key, required this.service});

  final DriveService service;

  @override
  State<DriveDevicesScreen> createState() => _DriveDevicesScreenState();
}

class _DriveDevicesScreenState extends State<DriveDevicesScreen> {
  bool _loaded = false;
  bool _on = false;
  bool _encrypted = false;
  DriveDevice? _device;

  DriveService get _service => widget.service;
  DriveSync get _sync => _service.sync;

  @override
  void initState() {
    super.initState();
    _service.addListener(_load);
    _sync.addListener(_load);
    unawaited(_open());
  }

  @override
  void dispose() {
    _service.removeListener(_load);
    _sync.removeListener(_load);
    super.dispose();
  }

  /// Al entrar se pregunta a Drive: la lista puede haber cambiado.
  Future<void> _open() async {
    await _sync.load();
    await _load();
    if (_on && _encrypted && _service.backupConnected) unawaited(_sync.run());
  }

  Future<void> _load() async {
    final on = await UserPreferences.getDriveSyncEnabled();
    final pass = await _service.auth.store.readPassphrase();
    final device = await DriveDevice.current();
    if (!mounted) return;
    setState(() {
      _on = on;
      _encrypted = pass != null;
      _device = device;
      _loaded = true;
    });
  }

  Future<void> _connect() async {
    await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => DriveConnectScreen(service: _service),
    ));
  }

  /// Sin contraseña de copia no se enciende: se pide aquí mismo.
  Future<void> _toggle(bool on) async {
    if (on && !_encrypted) {
      final value = await askNewDrivePassphrase(context);
      if (value == null) return;
      await _service.setPassphrase(value);
    }
    await _service.setSyncEnabled(on);
    await _load();
  }

  Future<void> _syncNow() async {
    final run = _sync.run(force: true);
    setState(() {});
    await run;
  }

  Future<void> _rename() async {
    final device = _device;
    if (device == null) return;
    final model = await DriveDevice.model();
    if (!mounted) return;
    final name = await Navigator.of(context).push<String>(MaterialPageRoute(
      builder: (_) => _DeviceNameScreen(current: device.name, model: model),
    ));
    if (name == null) return;
    await _service.renameDevice(name == model ? '' : name);
    await _load();
  }

  String _nameOf(AppLocalizations l, SyncDevice d) =>
      d.name.isEmpty ? l.drv_dev_unnamed : d.name;

  Future<void> _remove(SyncDevice device) async {
    final l = context.loc;
    final ok = await showRensiDialog<bool>(
      context,
      title: l.drv_dev_remove_title(_nameOf(l, device)),
      message: l.drv_dev_remove_body,
      actions: [
        RensiDialogAction(label: l.drv_cancel, value: false, autofocus: true),
        RensiDialogAction(
          label: l.drv_dev_remove,
          value: true,
          style: RensiButtonStyle.destructive,
        ),
      ],
    );
    if (ok != true) return;
    final error = await _sync.removeDevice(device.id);
    if (!mounted) return;
    RensiToast.show(
      context,
      error == null ? l.drv_dev_removed : driveErrorText(l, error),
      isError: error != null,
      icon: error == null ? RensiIcons.check : null,
    );
  }

  String _deviceLine(BuildContext context, SyncDevice d) {
    final l = context.loc;
    return switch (d.state) {
      SyncDeviceState.newer => l.drv_dev_state_newer,
      SyncDeviceState.damaged => l.drv_dev_state_damaged,
      SyncDeviceState.ok => [
          if (d.at != null) driveDate(context, d.at!),
          l.drv_dev_items(d.items),
        ].join(' · '),
    };
  }

  @override
  Widget build(BuildContext context) {
    final l = context.loc;
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final Widget body;
    if (!_loaded) {
      body = const SizedBox.shrink();
    } else if (!_service.backupConnected) {
      body = RensiStateView.empty(
        icon: DriveIcons.sync,
        title: l.drv_devices_title,
        message: '${l.drv_dev_intro}\n${l.drv_sync_help}',
        messageLines: 12,
        actionLabel: l.drv_connect_action,
        onAction: _connect,
      );
    } else {
      final on = _on && _encrypted;
      final mine = [
        for (final d in _sync.devices)
          if (d.isThis) d,
      ].firstOrNull;
      final others = [
        for (final d in _sync.devices)
          if (!d.isThis) d,
      ];
      final error = _sync.error;
      body = DriveSettingsList(children: [
        Padding(
          padding: const EdgeInsets.only(bottom: RensiSpace.s4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                !on
                    ? l.drv_dev_intro
                    : _sync.lastAt == null
                        ? l.drv_dev_never
                        : l.drv_dev_last(driveDate(context, _sync.lastAt!)),
                key: const ValueKey('drive-aparatos:estado'),
                style: t.bodyLarge,
              ),
              if (on && error != null)
                Padding(
                  padding: const EdgeInsets.only(top: RensiSpace.s2),
                  child: Text(
                    l.drv_dev_failed(driveErrorText(l, error)),
                    key: const ValueKey('drive-aparatos:error'),
                    style: t.label.copyWith(color: c.errorText),
                  ),
                ),
              if (on && _sync.newerSeen)
                Padding(
                  padding: const EdgeInsets.only(top: RensiSpace.s2),
                  child: Text(l.drv_dev_newer, style: t.label),
                ),
              if (!_encrypted)
                Padding(
                  padding: const EdgeInsets.only(top: RensiSpace.s2),
                  child: Text(l.aju_drive_sync_locked, style: t.label),
                ),
            ],
          ),
        ),
        RensiRowGroup(children: [
          RensiListRow.toggle(
            key: const ValueKey('f:drive-aparatos:sincronizar'),
            title: l.drv_sync,
            subtitle: l.drv_sync_help,
            subtitleLines: 4,
            icon: DriveIcons.sync,
            autofocus: true,
            on: on,
            onChanged: _toggle,
          ),
          if (on)
            RensiListRow(
              key: const ValueKey('f:drive-aparatos:ahora'),
              title: l.drv_sync_now,
              icon: RensiIcons.refresh,
              trailing: _sync.isRunning ? const RensiLoadingDots() : null,
              onPressed: _syncNow,
            ),
        ]),
        const SizedBox(height: RensiSpace.s4),
        RensiRowGroup(title: l.drv_dev_this, children: [
          RensiListRow(
            key: const ValueKey('f:drive-aparatos:este'),
            title: _device?.name ?? '',
            subtitle: mine == null || !on
                ? l.drv_dev_rename
                : '${l.drv_dev_rename} · ${l.drv_dev_items(mine.items)}',
            icon: RensiIcons.edit,
            chevron: true,
            onPressed: _rename,
          ),
        ]),
        if (on) ...[
          const SizedBox(height: RensiSpace.s4),
          if (others.isEmpty)
            Text(l.drv_dev_none,
                key: const ValueKey('drive-aparatos:ninguno'),
                style: t.label.copyWith(color: c.text2))
          else
            RensiRowGroup(title: l.drv_dev_others, children: [
              for (final d in others)
                RensiListRow(
                  key: ValueKey('f:drive-aparatos:otro:${d.id}'),
                  title: _nameOf(l, d),
                  subtitle: _deviceLine(context, d),
                  subtitleLines: 2,
                  value: l.drv_dev_remove,
                  onPressed: () => _remove(d),
                ),
            ]),
        ],
      ]);
    }
    return DrivePage(title: l.drv_devices_title, child: body);
  }
}

/// Pide el nombre de este aparato. Devuelve el elegido, o null si se canceló.
class _DeviceNameScreen extends StatefulWidget {
  const _DeviceNameScreen({required this.current, required this.model});

  final String current;
  final String model;

  @override
  State<_DeviceNameScreen> createState() => _DeviceNameScreenState();
}

class _DeviceNameScreenState extends State<_DeviceNameScreen> {
  late final _name = TextEditingController(text: widget.current);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final name = DriveDevice.cleanName(_name.text);
    Navigator.of(context).pop(name.isEmpty ? widget.model : name);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.loc;
    final t = RensiType.of(context);
    return DrivePage(
      title: l.drv_dev_rename,
      child: DriveSettingsList(children: [
        Text(l.drv_dev_rename_help, style: t.bodyLarge),
        const SizedBox(height: RensiSpace.s4),
        Padding(
          padding: const EdgeInsets.only(bottom: RensiSpace.s3),
          child: TvFieldTraversal(
            child: TextField(
              key: const ValueKey('f:drive-aparatos-nombre:campo'),
              controller: _name,
              autofocus: true,
              maxLength: DriveDevice.maxNameLength,
              textInputAction: TextInputAction.done,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(labelText: l.drv_dev_rename),
              onSubmitted: (_) => _submit(),
            ),
          ),
        ),
        Wrap(spacing: RensiSpace.s2, runSpacing: RensiSpace.s2, children: [
          RensiButton.primary(
            key: const ValueKey('f:drive-aparatos-nombre:aceptar'),
            label: l.drv_accept,
            onPressed: _submit,
          ),
          RensiButton(
            key: const ValueKey('f:drive-aparatos-nombre:modelo'),
            label: l.drv_dev_rename_default(widget.model),
            onPressed: () => Navigator.of(context).pop(widget.model),
          ),
          RensiButton(
            key: const ValueKey('f:drive-aparatos-nombre:cancelar'),
            label: l.drv_cancel,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ]),
      ]),
    );
  }
}
