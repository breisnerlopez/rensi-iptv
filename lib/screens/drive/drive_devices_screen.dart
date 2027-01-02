import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/drive_connect.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/prefs/drive_prefs.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/drive/drive_ago.dart';
import 'package:rensi_iptv/screens/drive/drive_connect_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_ui.dart';
import 'package:rensi_iptv/screens/drive/received_settings.dart';
import 'package:rensi_iptv/services/drive/drive_device.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';
import 'package:rensi_iptv/services/drive/drive_sync.dart';
import 'package:rensi_iptv/widgets/tv/tv_field_traversal.dart';

/// Una línea para Ajustes y para la cabecera: apagado, al día o qué falla.
String driveSyncSummary(
  BuildContext context,
  DriveSync sync, {
  required bool on,
}) {
  final l = context.loc;
  if (!on) return l.drv_dev_off_short;
  final error = sync.error;
  if (error == DriveError.offline) return l.drv_dev_offline;
  if (error != null) return l.drv_dev_failed(driveErrorText(l, error));
  final at = sync.lastAt;
  return at == null ? l.drv_dev_never : l.drv_dev_ok(driveAgo(l, at));
}

/// Abre «Continuar en otro aparato» desde cualquier pantalla.
Future<void> openDriveDevices(BuildContext context) async {
  final service = await DriveService.instance();
  if (!context.mounted) return;
  await Navigator.of(context).push<void>(MaterialPageRoute(
    builder: (_) => DriveDevicesScreen(service: service),
  ));
}

/// «Continuar en otro aparato»: encenderlo, ver cómo va y «Mis aparatos»
/// (cómo se llama este, cuándo se vio cada uno, olvidar el que ya no se usa).
/// Es la única lista de aparatos de la casa.
class DriveDevicesScreen extends StatefulWidget {
  const DriveDevicesScreen({super.key, required this.service});

  final DriveService service;

  /// Filas que otras funciones añaden bajo «Mis aparatos» (p. ej. «Conectar
  /// el móvil» de la red de casa), sin que esta pantalla las conozca.
  static final List<Widget Function(BuildContext)> extraRows = [];

  @override
  State<DriveDevicesScreen> createState() => _DriveDevicesScreenState();
}

class _DriveDevicesScreenState extends State<DriveDevicesScreen> {
  bool _loaded = false;
  bool _on = false;
  bool _settings = true;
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
    if (_on && _service.backupConnected) unawaited(_sync.run());
    // Con la pantalla ya pintada y su foco puesto: si no, el foco inicial de
    // la lista se lo quita al diálogo.
    await Future<void>.delayed(const Duration(milliseconds: 400));
    if (_on && mounted) {
      await ReceivedSettings.askScope(context);
      await _load();
    }
  }

  /// Si además de lo visto y los favoritos viajan los ajustes.
  Future<void> _setSettings(bool on) async {
    await driveSyncSettingsBasic.write(!on);
    await driveSyncSettingsAsk.remove();
    await _load();
    unawaited(_sync.run(force: true));
  }

  Future<void> _load() async {
    final on = await UserPreferences.getDriveSyncEnabled();
    final device = await DriveDevice.current();
    final settings = !await driveSyncSettingsBasic.read();
    if (!mounted) return;
    setState(() {
      _settings = settings;
      _on = on;
      _device = device;
      _loaded = true;
    });
  }

  /// Un solo gesto: si falta conectar Drive se conecta (con el QR, sin
  /// teclear), se enciende y, si el aparato aún no tiene nombre, se pregunta.
  Future<void> _toggle(bool on) async {
    if (on && !_service.backupConnected) {
      await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => DriveConnectScreen(service: _service),
      ));
      if (!mounted || !_service.backupConnected) return;
    }
    await _service.setSyncEnabled(on);
    await _load();
    if (!on || !mounted) return;
    final named = (await driveDeviceName.read()).isNotEmpty ||
        (await UserPreferences.getCastTvName()).trim().isNotEmpty;
    if (!named && mounted) await _rename();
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

  /// La ficha del otro aparato: qué se sabe de él y, aparte, olvidarlo.
  Future<void> _openDevice(SyncDevice device) async {
    final l = context.loc;
    final name = _nameOf(l, device);
    final forgotten = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => _OtherDeviceScreen(
        sync: _sync,
        device: device,
        name: name,
        line: _deviceLine(l, device),
      ),
    ));
    if (forgotten != true || !mounted) return;
    RensiToast.show(context, l.drv_dev_forgotten(name),
        icon: RensiIcons.check);
  }

  String _deviceLine(AppLocalizations l, SyncDevice d) => switch (d.state) {
        SyncDeviceState.newer => l.drv_dev_state_newer,
        SyncDeviceState.damaged => l.drv_dev_state_damaged,
        SyncDeviceState.ok =>
          d.at == null ? '' : l.drv_dev_seen(driveAgo(l, d.at!)),
      };

  // Sincronizar y sus aparatos: solo delante de este aparato.
  @override
  Widget build(BuildContext context) =>
      TvOnlyScreen(reason: 'drive-aparatos', child: _page(context));

  Widget _page(BuildContext context) {
    final l = context.loc;
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final Widget body;
    if (!_loaded) {
      body = const SizedBox.shrink();
    } else {
      final connected = _service.backupConnected;
      final on = _on && connected;
      final others = [
        for (final d in _sync.devices)
          if (!d.isThis) d,
      ];
      final failed = on && _sync.error != null;
      final status = driveSyncSummary(context, _sync, on: on);
      body = DriveSettingsList(children: [
        Padding(
          padding: const EdgeInsets.only(bottom: RensiSpace.s4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l.drv_sync_help, style: t.bodyLarge),
              Padding(
                padding: const EdgeInsets.only(top: RensiSpace.s2),
                // El lector lo dice cuando cambia, sin mover el foco.
                child: Semantics(
                  container: true,
                  liveRegion: true,
                  child: Text(
                    connected || _on ? status : l.drv_dev_connect_first,
                    key: const ValueKey('drive-aparatos:estado'),
                    style: t.label
                        .copyWith(color: failed ? c.errorText : c.text2),
                  ),
                ),
              ),
              if (on && _sync.newerSeen)
                Padding(
                  padding: const EdgeInsets.only(top: RensiSpace.s2),
                  child: Text(l.drv_dev_newer, style: t.label),
                ),
            ],
          ),
        ),
        RensiRowGroup(children: [
          RensiListRow.toggle(
            key: const ValueKey('f:drive-aparatos:sincronizar'),
            title: l.drv_sync,
            icon: DriveIcons.sync,
            autofocus: true,
            on: on,
            onChanged: _toggle,
          ),
          if (on)
            RensiListRow.toggle(
              key: const ValueKey('f:drive-aparatos:ajustes'),
              title: l.drv_set_toggle,
              on: _settings,
              onChanged: _setSettings,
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
        RensiRowGroup(title: l.drv_devices_title, children: [
          RensiListRow(
            key: const ValueKey('f:drive-aparatos:este'),
            title: _device?.name ?? '',
            subtitle: l.drv_dev_this,
            icon: RensiIcons.edit,
            chevron: true,
            onPressed: _rename,
          ),
          if (on)
            for (final d in others)
              RensiListRow(
                key: ValueKey('f:drive-aparatos:otro:${d.id}'),
                title: _nameOf(l, d),
                subtitle: _deviceLine(l, d),
                subtitleLines: 2,
                chevron: true,
                onPressed: () => _openDevice(d),
              ),
          for (final row in DriveDevicesScreen.extraRows) row(context),
        ]),
        // Nunca una lista vacía sin más: qué hacer para que haya otro.
        if (on && others.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: RensiSpace.s3),
            child: Text(l.drv_dev_none,
                key: const ValueKey('drive-aparatos:ninguno'),
                style: t.label.copyWith(color: c.text2)),
          ),
        const SizedBox(height: RensiSpace.s4),
        Text(l.drv_dev_privacy, style: t.label.copyWith(color: c.text2)),
        if (on && _settings) ...[
          const SizedBox(height: RensiSpace.s1),
          Text(l.drv_dev_settings_note,
              style: t.label.copyWith(color: c.text2)),
        ],
      ]);
    }
    return DrivePage(title: l.drv_sync, child: body);
  }
}

/// Ficha de otro aparato. El foco nace en «Volver»; olvidar pide confirmación
/// y, mientras se borra de Drive, lo dice.
class _OtherDeviceScreen extends StatefulWidget {
  const _OtherDeviceScreen({
    required this.sync,
    required this.device,
    required this.name,
    required this.line,
  });

  final DriveSync sync;
  final SyncDevice device;
  final String name;
  final String line;

  @override
  State<_OtherDeviceScreen> createState() => _OtherDeviceScreenState();
}

class _OtherDeviceScreenState extends State<_OtherDeviceScreen> {
  bool _working = false;

  Future<void> _forget() async {
    final l = context.loc;
    final ok = await showRensiDialog<bool>(
      context,
      title: l.drv_dev_forget_title(widget.name),
      message: l.drv_dev_forget_body,
      actions: [
        RensiDialogAction(label: l.drv_cancel, value: false, autofocus: true),
        RensiDialogAction(
          label: l.drv_dev_forget,
          value: true,
          style: RensiButtonStyle.destructive,
        ),
      ],
    );
    if (ok != true || !mounted) return;
    setState(() => _working = true);
    final error = await widget.sync.removeDevice(widget.device.id);
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() => _working = false);
    RensiToast.show(context, driveErrorText(l, error), isError: true);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.loc;
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    return PopScope(
      // A medias no se sale: el archivo puede estar ya borrado.
      canPop: !_working,
      child: DrivePage(
        title: widget.name,
        child: DriveSettingsList(children: [
          if (widget.line.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: RensiSpace.s4),
              child: Text(widget.line, style: t.bodyLarge),
            ),
          RensiRowGroup(children: [
            RensiListRow(
              key: const ValueKey('f:drive-aparato:volver'),
              title: l.drv_back,
              autofocus: true,
              enabled: !_working,
              onPressed: () => Navigator.of(context).pop(),
            ),
            RensiListRow(
              key: const ValueKey('f:drive-aparato:olvidar'),
              title: l.drv_dev_forget,
              destructive: true,
              enabled: !_working,
              trailing: _working ? const RensiLoadingDots() : null,
              onPressed: _forget,
            ),
          ]),
          Padding(
            padding: const EdgeInsets.only(top: RensiSpace.s3),
            child: Semantics(
              liveRegion: true,
              child: Text(
                _working ? l.drv_dev_forgetting : l.drv_dev_forget_body,
                key: const ValueKey('drive-aparato:nota'),
                style: t.label.copyWith(color: c.text2),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

/// «¿Dónde está esta tele?»: se elige de una lista, sin teclado. En el
/// teléfono, además, se puede escribir otro nombre.
class _DeviceNameScreen extends StatelessWidget {
  const _DeviceNameScreen({required this.current, required this.model});

  final String current;
  final String model;

  @override
  Widget build(BuildContext context) {
    final l = context.loc;
    final tv = RensiMetrics.of(context).isTv;
    final names = <String>{
      if (tv) ...[
        l.drv_room_living,
        l.drv_room_bedroom,
        l.drv_room_kitchen,
        l.drv_room_office,
        l.drv_room_kids,
        l.drv_room_guest,
        l.drv_room_terrace,
      ] else ...[
        l.drv_name_phone,
        l.drv_name_tablet,
      ],
      model,
    }.toList();
    // Un nombre puesto a mano (desde el teléfono) también sale, marcado.
    if (!names.contains(current)) names.insert(0, current);
    return DrivePage(
      title: tv ? l.drv_dev_where_tv : l.drv_dev_where_phone,
      child: DriveSettingsList(children: [
        Padding(
          padding: const EdgeInsets.only(bottom: RensiSpace.s4),
          child: Text(l.drv_dev_rename_help,
              style: RensiType.of(context).bodyLarge),
        ),
        RensiRowGroup(children: [
          for (final (i, name) in names.indexed)
            RensiListRow(
              key: ValueKey('f:drive-aparatos-nombre:$i'),
              title: name,
              selected: name == current,
              autofocus: name == current,
              trailing:
                  name == current ? const Icon(RensiIcons.check) : null,
              onPressed: () => Navigator.of(context).pop(name),
            ),
          if (!tv)
            RensiListRow(
              key: const ValueKey('f:drive-aparatos-nombre:otro'),
              title: l.drv_dev_other_name,
              chevron: true,
              onPressed: () async {
                final typed = await Navigator.of(context)
                    .push<String>(MaterialPageRoute(
                  builder: (_) => _DeviceNameField(current: current),
                ));
                if (typed != null && context.mounted) {
                  Navigator.of(context).pop(typed);
                }
              },
            ),
        ]),
      ]),
    );
  }
}

/// Solo en el teléfono: escribir un nombre cualquiera.
class _DeviceNameField extends StatefulWidget {
  const _DeviceNameField({required this.current});

  final String current;

  @override
  State<_DeviceNameField> createState() => _DeviceNameFieldState();
}

class _DeviceNameFieldState extends State<_DeviceNameField> {
  late final _name = TextEditingController(text: widget.current);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final name = DriveDevice.cleanName(_name.text);
    Navigator.of(context).pop(name.isEmpty ? null : name);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.loc;
    return DrivePage(
      title: l.drv_dev_where_phone,
      child: DriveSettingsList(children: [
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
              decoration: InputDecoration(labelText: l.drv_dev_name_field),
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
            key: const ValueKey('f:drive-aparatos-nombre:cancelar'),
            label: l.drv_cancel,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ]),
      ]),
    );
  }
}
