import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:intl/intl.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/diagnostics/diagnostic_log.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';

/// Visor del registro: lo más reciente arriba. OK abre la entrada entera.
class LogView extends StatefulWidget {
  const LogView({super.key, this.log});
  final DiagnosticLog? log;

  @override
  State<LogView> createState() => _LogViewState();
}

class _LogViewState extends State<LogView> {
  late final DiagnosticLog _log = widget.log ?? DiagnosticLog.instance;
  bool _onlyErrors = true;

  /// Filas que se montan a la vez: la lista vive dentro de otro desplazamiento.
  int _shown = 50;

  @override
  void initState() {
    super.initState();
    _log.addListener(_changed);
  }

  @override
  void dispose() {
    _log.removeListener(_changed);
    super.dispose();
  }

  // Un error puede apuntarse en plena construcción de la pantalla.
  void _changed() {
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.idle) {
      if (mounted) setState(() {});
    } else {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
  }

  Future<void> _clear() async {
    final loc = context.loc;
    final yes = await showRensiDialog<bool>(
      context,
      title: loc.dia_log_clear_title,
      message: loc.dia_log_clear_body,
      actions: [
        RensiDialogAction(label: loc.dis_cancel, value: false),
        RensiDialogAction(
          label: loc.dia_log_clear,
          value: true,
          style: RensiButtonStyle.destructive,
        ),
      ],
    );
    if (yes == true) _log.clear();
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final m = RensiMetrics.of(context);
    final all = (_onlyErrors ? _log.errors : _log.entries).reversed.toList();
    final time = DateFormat.Md(loc.localeName).add_Hms();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: RensiSpace.s2,
          runSpacing: RensiSpace.s2,
          children: [
            RensiPill(
              key: const ValueKey('f:registro:errores'),
              label: loc.dia_log_errors,
              count: '${_log.errors.length}',
              selected: _onlyErrors,
              onPressed: () => setState(() => _onlyErrors = true),
            ),
            RensiPill(
              key: const ValueKey('f:registro:todo'),
              label: loc.dia_log_all,
              count: '${_log.entries.length}',
              selected: !_onlyErrors,
              onPressed: () => setState(() => _onlyErrors = false),
            ),
            RensiPill(
              key: const ValueKey('f:registro:borrar'),
              label: loc.dia_log_clear,
              icon: RensiIcons.delete,
              onPressed: _log.entries.isEmpty ? null : _clear,
            ),
          ],
        ),
        const SizedBox(height: RensiSpace.s4),
        if (all.isEmpty)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: m.rowPadding),
            child: Text(
              _onlyErrors ? loc.dia_log_no_errors : loc.dia_log_empty,
              style: t.bodyLarge.copyWith(color: c.text2),
            ),
          ),
        for (final e in all.take(_shown))
          RensiFocusable(
            onPressed: () => showRensiDialog<void>(
              context,
              title: '${time.format(e.time)} · ${e.tag}',
              message: e.message,
              actions: [RensiDialogAction(label: loc.dis_close, value: null)],
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: m.rowPadding,
                vertical: RensiSpace.s2,
              ),
              child: Builder(
                builder: (context) {
                  final tone = RensiTone.of(context);
                  final alert = switch (e.level) {
                    LogLevel.error => tone.onPlate ? c.errorInk : c.errorText,
                    LogLevel.warning => tone.gold,
                    _ => tone.secondary,
                  };
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${time.format(e.time)} · ${e.tag}',
                        style: t.caption.copyWith(color: alert),
                      ),
                      Text(
                        e.message.split('\n').first,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: t.body.copyWith(color: tone.primary),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        if (all.length > _shown)
          Padding(
            padding: const EdgeInsets.only(top: RensiSpace.s3),
            child: RensiButton(
              label: loc.dia_log_more,
              onPressed: () => setState(() => _shown += 50),
            ),
          ),
      ],
    );
  }
}
