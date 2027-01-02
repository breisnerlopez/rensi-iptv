// Sección «Enviar a la TV» de Ajustes. En la TV: nombre, dirección, estado y
// teléfonos emparejados. En el teléfono: modo Mando, teclas de volumen, siguiente
// automático y TVs emparejadas. Se monta con `const CastSettingsSection()`.
import 'package:rensi_iptv/design/design.dart';
import 'package:flutter/material.dart';

import '../../l10n/localization_extension.dart';
import '../../repositories/user_preferences.dart';
import '../../services/cast/cast_receiver_background.dart';
import '../../services/cast/cast_trust_store.dart';
import '../../utils/responsive_helper.dart';
import '../tv/tv_field_traversal.dart';
import 'cast_flow.dart';
import 'cast_receiver_runtime.dart';
import 'handoff_sheet.dart';
import '../tv_only_guard.dart';

class CastSettingsSection extends StatelessWidget {
  const CastSettingsSection({super.key, this.runtime});
  final CastReceiverRuntime? runtime;

  @override
  Widget build(BuildContext context) => ResponsiveHelper.isTelevisionDevice
      ? _TvCastSettings(runtime ?? CastReceiverRuntime.instance)
      : const _PhoneCastSettings();
}

/// Pantalla propia del receptor en la TV: nombre, dirección y teléfonos
/// emparejados. Se abre desde el código de emparejamiento, sin pasar por Ajustes.
void openCastReceiverScreen(NavigatorState nav, CastReceiverRuntime runtime) {
  nav.push(MaterialPageRoute<void>(
    builder: (context) => TvOnlyGuard(
      reason: 'aparatos emparejados',
      child: RensiScreen(
      child: SingleChildScrollView(
        padding: RensiMetrics.of(context).screenPadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsetsDirectional.only(
                  start: RensiMetrics.of(context).rowPadding,
                  bottom: RensiSpace.s2),
              child: Builder(
                builder: (context) => Text(context.loc.cst_settings_title,
                    style: RensiType.of(context).heading),
              ),
            ),
            _TvCastSettings(runtime, autofocus: true),
          ],
        ),
      ),
      ),
    ),
  ));
}

class _TvCastSettings extends StatelessWidget {
  const _TvCastSettings(this.runtime, {this.autofocus = false});
  final CastReceiverRuntime runtime;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    return ListenableBuilder(
      listenable: runtime,
      builder: (context, _) {
        final on = runtime.status != ReceiverStatus.error &&
            runtime.address.isNotEmpty;
        final phones = runtime.trustedPhones;
        return RensiRowGroup(
          flat: true,
          children: [
            RensiListRow.toggle(
              key: const ValueKey('cast_receive'),
              title: loc.cst_channel_receive,
              subtitle: loc.cst_receive_help,
              subtitleLines: 3,
              on: runtime.enabled,
              onChanged: runtime.setEnabled,
            ),
            if (runtime.enabled) ...[
              RensiListRow(
                autofocus: autofocus,
                title: loc.cst_tv_name,
                value: runtime.deviceName,
                onPressed: () async {
                  final name = await _askName(context, runtime.deviceName);
                  if (name != null) await runtime.rename(name);
                },
              ),
              RensiListRow(
                title: on
                    ? loc.cst_receiver_on(runtime.address)
                    : loc.cst_receiver_off,
                subtitle: on ? null : loc.cast_retry,
                onPressed: runtime.starting ? null : runtime.start,
              ),
              _OpenAloneTile(runtime.background),
            ],
            const _HandoffRows(),
            _Trusted(
              title: loc.cst_trusted_phones,
              note: loc.cst_trusted_note,
              onForgetAll: runtime.forgetAll,
              entries: [
                for (final p in phones)
                  (
                    p.name.isEmpty
                        ? MaterialLocalizations.of(context)
                            .formatMediumDate(p.pairedAt)
                        : p.name,
                    () => runtime.forget(p)
                  ),
              ],
            ),
          ],
        );
      },
    );
  }

  static Future<String?> _askName(BuildContext context, String current) =>
      showDialog<String>(
          context: context, builder: (_) => _NameDialog(current));
}

/// Permiso para abrirse con otra app delante. Se concede en el sistema: el
/// estado se vuelve a leer al regresar.
class _OpenAloneTile extends StatefulWidget {
  const _OpenAloneTile(this.background);
  final CastReceiverBackground background;
  @override
  State<_OpenAloneTile> createState() => _OpenAloneTileState();
}

class _OpenAloneTileState extends State<_OpenAloneTile> {
  late final AppLifecycleListener _lifecycle;
  bool _allowed = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _read);
    _read();
  }

  Future<void> _read() async {
    final allowed = await widget.background.canOpen();
    if (mounted && allowed != _allowed) setState(() => _allowed = allowed);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    return RensiListRow(
      title: loc.cst_open_alone,
      subtitle: _allowed ? loc.cst_open_alone_on : loc.cst_open_alone_off,
      subtitleLines: 3,
      onPressed: widget.background.askOpen,
    );
  }
}

class _NameDialog extends StatefulWidget {
  const _NameDialog(this.current);
  final String current;
  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _name = TextEditingController(text: widget.current);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    return AlertDialog(
      title: Text(loc.cst_tv_name),
      content: TvFieldTraversal(
        child: TextField(
          controller: _name,
          autofocus: true,
          maxLength: 40,
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(loc.cst_cancel)),
        FilledButton(
            onPressed: () => Navigator.pop(context, _name.text),
            child: Text(loc.cst_save)),
      ],
    );
  }
}

class _PhoneCastSettings extends StatefulWidget {
  const _PhoneCastSettings();
  @override
  State<_PhoneCastSettings> createState() => _PhoneCastSettingsState();
}

class _PhoneCastSettingsState extends State<_PhoneCastSettings> {
  static const _trust = CastTrustStore();
  bool _volumeKeys = true;
  bool _autoNext = true;
  List<TrustedTv> _tvs = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final keys = await UserPreferences.getCastVolumeKeys();
    final auto = await UserPreferences.getCastAutoNext();
    var tvs = const <TrustedTv>[];
    try {
      tvs = await _trust.all();
    } catch (_) {/* almacén seguro no disponible */}
    if (!mounted) return;
    setState(() {
      _volumeKeys = keys;
      _autoNext = auto;
      _tvs = tvs;
    });
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    return RensiRowGroup(
      flat: true,
      children: [
        RensiListRow(
          title: loc.cst_remote_mode,
          chevron: true,
          onPressed: () => startCastRemote(context),
        ),
        RensiListRow.toggle(
          title: loc.cst_volume_keys,
          subtitle: loc.cst_volume_keys_sub,
          subtitleLines: 2,
          on: _volumeKeys,
          onChanged: (v) {
            setState(() => _volumeKeys = v);
            UserPreferences.setCastVolumeKeys(v);
          },
        ),
        RensiListRow.toggle(
          title: loc.cst_auto_next,
          on: _autoNext,
          onChanged: (v) {
            setState(() => _autoNext = v);
            UserPreferences.setCastAutoNext(v);
          },
        ),
        const _HandoffRows(outgoing: false),
        _Trusted(
          title: loc.cst_trusted_tvs,
          entries: [
            for (final t in _tvs)
              (
                t.name.isEmpty ? 'Rensi TV' : t.name,
                () async {
                  await _trust.forget(t.tvId);
                  await _load();
                }
              ),
          ],
        ),
      ],
    );
  }
}

/// «Traer aquí» y, en la TV, los aparatos a los que esta envía (en el teléfono
/// ya están en «TVs emparejadas»: es el mismo almacén).
class _HandoffRows extends StatefulWidget {
  const _HandoffRows({this.outgoing = true});
  final bool outgoing;
  @override
  State<_HandoffRows> createState() => _HandoffRowsState();
}

class _HandoffRowsState extends State<_HandoffRows> {
  static const _trust = CastTrustStore();
  bool _on = false;
  List<TrustedTv> _sentTo = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final on = await handoffEnabled();
    var sentTo = const <TrustedTv>[];
    try {
      if (widget.outgoing) sentTo = await _trust.all();
    } catch (_) {/* almacén seguro no disponible */}
    if (!mounted) return;
    setState(() {
      _on = on;
      _sentTo = sentTo;
    });
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    return RensiRowGroup(
      flat: true,
      children: [
        if (_on)
          RensiListRow(
            key: const ValueKey('cast_handoff_bring'),
            title: loc.env_bring,
            subtitle: loc.env_bring_help,
            subtitleLines: 2,
            chevron: true,
            onPressed: () async {
              await showHandoffSheet(context);
              if (mounted) await _load();
            },
          ),
        if (_sentTo.isNotEmpty)
          _Trusted(
            title: loc.env_trusted_out,
            entries: [
              for (final t in _sentTo)
                (
                  t.name.isEmpty ? loc.env_unknown_device : t.name,
                  () async {
                    await _trust.forget(t.tvId);
                    await _load();
                  }
                ),
            ],
          ),
      ],
    );
  }
}

class _Trusted extends StatelessWidget {
  const _Trusted(
      {required this.title,
      required this.entries,
      this.note,
      this.onForgetAll});
  final String title;
  final String? note;
  final VoidCallback? onForgetAll;
  final List<(String, VoidCallback)> entries;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final m = RensiMetrics.of(context);
    return RensiRowGroup(
      flat: true,
      title: entries.isEmpty ? null : title,
      children: [
        if (entries.isEmpty)
          RensiListRow(
              title: title, value: loc.cst_none_trusted, onPressed: null)
        else if (note != null)
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
                m.rowPadding, 0, m.rowPadding, RensiSpace.s1),
            child: Text(note!,
                style: RensiType.of(context)
                    .caption
                    .copyWith(color: RensiColors.of(context).text2)),
          ),
        // La fila entera se activa con OK: un botón al final obligaría a
        // apuntar con la cruceta.
        for (final (name, forget) in entries)
          RensiListRow(
            title: name,
            value: loc.cst_forget,
            destructive: true,
            onPressed: forget,
          ),
        if (onForgetAll != null && entries.length > 1)
          RensiListRow(
            title: loc.cst_forget_all,
            destructive: true,
            onPressed: onForgetAll,
          ),
      ],
    );
  }
}
