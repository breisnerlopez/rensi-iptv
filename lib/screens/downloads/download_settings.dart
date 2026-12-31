import 'package:flutter/material.dart';

import '../../design/design.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/localization_extension.dart';
import '../../repositories/prefs/descargas_prefs.dart';
import '../../repositories/prefs/pref_key.dart';
import '../../repositories/prefs/setting_descriptor.dart';
import '../../services/download_service.dart';
import 'download_texts.dart';

String downloadVolumeName(AppLocalizations loc, String id) =>
    id == DownloadVolume.internalId
        ? loc.des_location_internal
        : loc.des_location_unit(id);

/// Todos los ajustes de descargas, para el panel de la pantalla Descargas. En
/// Ajustes salen solos (los describe `descargas_prefs.dart`), menos
/// [DownloadLocationRow], que depende de lo que haya conectado.
Future<void> showDownloadSettings(BuildContext context) => showRensiPanel<void>(
      context,
      title: context.loc.des_settings,
      width: RensiPanelWidth.dialog,
      builder: (_) => const DownloadSettings(),
    );

class DownloadSettings extends StatelessWidget {
  const DownloadSettings({super.key});

  @override
  Widget build(BuildContext context) => ListView(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        children: [
          const DownloadLocationRow(autofocus: true),
          if (!RensiFormFactor.of(context).isTv) _ToggleRow(dlWifiOnly),
          _ChoiceRow(dlMaxParallel),
          _ChoiceRow(dlQuotaGb),
          _ToggleRow(dlDeleteWatched),
          _ToggleRow(dlSmart),
        ],
      );
}

class _ToggleRow extends StatefulWidget {
  _ToggleRow(this.pref) : super(key: ValueKey('f:descargas:${pref.name}'));
  final PrefKey<bool> pref;
  @override
  State<_ToggleRow> createState() => _ToggleRowState();
}

class _ToggleRowState extends State<_ToggleRow> {
  late bool _on = widget.pref.defaultValue;

  @override
  void initState() {
    super.initState();
    widget.pref.read().then((v) {
      if (mounted) setState(() => _on = v);
    });
  }

  Future<void> _set(bool on) async {
    setState(() => _on = on);
    await widget.pref.write(on);
    await DownloadService.instance.pump();
  }

  @override
  Widget build(BuildContext context) {
    final setting = widget.pref.setting!;
    return RensiListRow.toggle(
      title: setting.title(context.loc),
      subtitle: setting.subtitle?.call(context.loc),
      on: _on,
      onChanged: _set,
    );
  }
}

class _ChoiceRow extends StatefulWidget {
  _ChoiceRow(this.pref) : super(key: ValueKey('f:descargas:${pref.name}'));
  final PrefKey<int> pref;
  @override
  State<_ChoiceRow> createState() => _ChoiceRowState();
}

class _ChoiceRowState extends State<_ChoiceRow> {
  late int _value = widget.pref.defaultValue;

  SettingDescriptor<int> get _setting => widget.pref.setting!;

  @override
  void initState() {
    super.initState();
    widget.pref.read().then((v) {
      if (mounted) setState(() => _value = v);
    });
  }

  Future<void> _choose() async {
    final loc = context.loc;
    final chosen = await showRensiChoice<int>(
      context,
      title: _setting.title(loc),
      options: [for (final o in _setting.options) (o.value, o.label(loc))],
      current: _value,
    );
    if (chosen == null) return;
    await widget.pref.write(chosen);
    if (mounted) setState(() => _value = chosen);
    await DownloadService.instance.pump();
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    return RensiListRow(
      title: _setting.title(loc),
      subtitle: _setting.subtitle?.call(loc),
      value: _setting.options
              .where((o) => o.value == _value)
              .firstOrNull
              ?.label(loc) ??
          '$_value',
      onPressed: _choose,
    );
  }
}

/// Dónde se guardan las descargas nuevas. Las hechas se quedan donde están.
class DownloadLocationRow extends StatefulWidget {
  const DownloadLocationRow({
    super.key = const ValueKey('f:descargas:dl_location'),
    this.autofocus = false,
    this.focusNode,
    this.onFocusChange,
  });

  final bool autofocus;
  final FocusNode? focusNode;
  final ValueChanged<bool>? onFocusChange;

  @override
  State<DownloadLocationRow> createState() => _DownloadLocationRowState();
}

class _DownloadLocationRowState extends State<DownloadLocationRow> {
  String _id = dlLocation.defaultValue;
  List<DownloadVolume>? _volumes;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final id = await dlLocation.read();
    if (mounted) setState(() => _id = id);
    try {
      final volumes = await DownloadService.instance.volumes();
      if (mounted) setState(() => _volumes = volumes);
    } catch (_) {/* sin acceso al almacenamiento: queda el nombre guardado */}
  }

  String _label(DownloadVolume v) {
    final loc = context.loc;
    final name = downloadVolumeName(loc, v.id);
    final free = v.freeBytes;
    return free == null
        ? name
        : '$name · ${loc.des_free(formatDownloadBytes(free))}';
  }

  Future<void> _choose() async {
    await _load(); // pudo conectarse una unidad con la pantalla abierta
    if (!mounted) return;
    final loc = context.loc;
    final volumes = _volumes ?? const [];
    final chosen = await showRensiChoice<String>(
      context,
      title: loc.des_location,
      options: [
        for (final v in volumes) (v.id, _label(v)),
        if (!volumes.any((v) => v.id == _id))
          (_id, '${downloadVolumeName(loc, _id)} · ${loc.des_not_connected}'),
      ],
      current: _id,
    );
    if (chosen == null) return;
    await dlLocation.write(chosen);
    if (mounted) setState(() => _id = chosen);
    await DownloadService.instance.pump();
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final volumes = _volumes;
    final now = volumes?.where((v) => v.id == _id).firstOrNull;
    final info = [
      if (now?.freeBytes case final int free)
        loc.des_free(formatDownloadBytes(free)),
      // Con un solo sitio no hay nada que elegir: se dice cómo tener otro.
      if (now != null && volumes!.length == 1) loc.des_location_only,
    ];
    return RensiListRow(
      title: loc.des_location,
      subtitle: volumes != null && now == null
          ? loc.des_wait_storage
          : info.isEmpty
              ? null
              : info.join('\n'),
      // El aviso de conectar una unidad ocupa dos líneas (tres con letra grande)
      // junto al valor en un teléfono: cortado no diría qué hacer.
      subtitleLines: 5,
      value: downloadVolumeName(loc, _id),
      onPressed: _choose,
      autofocus: widget.autofocus,
      focusNode: widget.focusNode,
      onFocusChange: widget.onFocusChange,
    );
  }
}
