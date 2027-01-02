import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/screens/assistant/assistant_diagnostics.dart';
import 'package:rensi_iptv/services/assistant/assistant_presets.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/diagnostico_sections.dart';
import 'package:rensi_iptv/diagnostics/diagnostic_collector.dart';
import 'package:rensi_iptv/diagnostics/diagnostic_report.dart';
import 'package:rensi_iptv/diagnostics/diagnostics_boot.dart';
import 'package:rensi_iptv/diagnostics/network_check.dart';
import 'package:rensi_iptv/diagnostics/storage_report.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/diagnostics/export_panel.dart';
import 'package:rensi_iptv/screens/diagnostics/log_view.dart';

/// Ajustes → Diagnóstico. Todo es de este aparato y nada sale de él salvo que
/// la persona exporte el informe.
class DiagnosticsScreen extends StatefulWidget {
  const DiagnosticsScreen({super.key, this.collector, this.initial});

  final DiagnosticCollector? collector;

  /// Sección con la que se abre: un `DiagSection.name`, `log` o `export`.
  final String? initial;

  static Route<void> route({String? initial}) => MaterialPageRoute<void>(
    builder: (_) => DiagnosticsScreen(initial: initial),
  );

  @override
  State<DiagnosticsScreen> createState() => _DiagnosticsScreenState();
}

class _DiagnosticsScreenState extends State<DiagnosticsScreen> {
  late final _collector = widget.collector ?? DiagnosticCollector();
  // Notificador y no setState: en el móvil cada sección es otra página, que
  // también tiene que enterarse.
  final _data = ValueNotifier<DiagnosticData?>(null);
  final _speed = ValueNotifier<double?>(null);
  final _busy = ValueNotifier<bool>(false);
  NetworkCheckResult? _network;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _data.dispose();
    _speed.dispose();
    _busy.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    await DiagnosticsBoot.learnPlaylists();
    final data = await _collector.collect(network: _network);
    if (mounted) _data.value = data;
  }

  Future<void> _testNetwork() async {
    if (_busy.value) return;
    _busy.value = true;
    _speed.value = null;
    final result = await _collector.testNetwork(
      onProgress: (v) {
        if (mounted) _speed.value = v;
      },
    );
    if (!mounted) return;
    _network = result;
    await _load();
    if (mounted) _busy.value = false;
  }

  Future<void> _clean(Future<void> Function() action) async {
    await action();
    if (!mounted) return;
    RensiToast.show(context, context.loc.dia_cleaned, icon: RensiIcons.check);
    await _load();
  }

  static const _icons = {
    DiagSection.summary: RensiIcons.info,
    DiagSection.device: RensiIcons.live,
    DiagSection.video: RensiIcons.quality,
    DiagSection.network: RensiIcons.speed,
    DiagSection.provider: RensiIcons.source,
    DiagSection.lists: RensiIcons.source,
    DiagSection.storage: RensiIcons.download,
    DiagSection.exits: RensiIcons.warning,
  };

  Widget _section(BuildContext context, DiagSection s) =>
      ValueListenableBuilder(
        valueListenable: _data,
        builder: (context, data, _) {
          if (data == null) {
            return Padding(
              padding: const EdgeInsets.all(RensiSpace.s5),
              child: Center(
                child: RensiLoadingDots(color: RensiColors.of(context).text2),
              ),
            );
          }
          final report = DiagnosticReport(data, context.loc);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (s == DiagSection.network) _networkTest(context, report),
              for (final r in report.rows(s))
                RensiInfoRow(
                  label: r.label,
                  value: r.value,
                  warning: r.bad,
                  closeLabel: context.loc.dis_close,
                ),
              if (s == DiagSection.storage) _cleaning(context, report),
            ],
          );
        },
      );

  Widget _networkTest(BuildContext context, DiagnosticReport report) {
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final loc = context.loc;
    return Padding(
      padding: const EdgeInsets.only(bottom: RensiSpace.s4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: RensiSpace.s3),
            child: Text(
              loc.dia_net_explain,
              style: t.body.copyWith(color: c.text2),
            ),
          ),
          ListenableBuilder(
            listenable: Listenable.merge([_busy, _speed]),
            builder: (context, _) => Row(
              children: [
                Flexible(
                  child: RensiButton.primary(
                    key: const ValueKey('f:dia:velocidad'),
                    label: loc.dia_net_test,
                    icon: RensiIcons.speed,
                    loading: _busy.value,
                    onPressed: _testNetwork,
                  ),
                ),
                if (_busy.value) ...[
                  const SizedBox(width: RensiSpace.s4),
                  Text(
                    _speed.value == null
                        ? loc.dia_net_testing
                        : '${report.number(_speed.value!.round())} Mb/s',
                    style: t.bodyStrong,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _cleaning(BuildContext context, DiagnosticReport report) {
    const inspector = StorageInspector();
    final loc = context.loc;
    return Padding(
      padding: const EdgeInsets.only(top: RensiSpace.s4),
      child: RensiRowGroup(
        title: loc.dia_clean,
        children: [
          RensiListRow(
            key: const ValueKey('f:dia:limpiar-imagenes'),
            title: loc.dia_clean_images,
            subtitle: loc.dia_clean_images_help,
            icon: RensiIcons.delete,
            onPressed: () => _clean(inspector.clearImages),
          ),
          RensiListRow(
            title: loc.dia_clean_tmdb,
            subtitle: loc.dia_clean_tmdb_help,
            icon: RensiIcons.delete,
            onPressed: () => _clean(inspector.clearTmdb),
          ),
          RensiListRow(
            title: loc.dia_clean_updates,
            subtitle: loc.dia_clean_updates_help,
            icon: RensiIcons.delete,
            onPressed: () => _clean(inspector.clearUpdates),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    // Solo para los títulos: los datos llegan por [_data].
    final titles = DiagnosticReport(const DiagnosticData(), loc);
    return RensiSectionsScreen(
      title: loc.dia_title,
      initial: widget.initial,
      sections: [
        for (final s in DiagSection.values)
          RensiSection(
            id: s.name,
            icon: _icons[s]!,
            title: titles.title(s),
            builder: (context) => _section(context, s),
          ),
        // Con el asistente apagado en Ajustes no hay nada suyo que enseñar.
        if (AssistantSettings.instance.on.value)
          RensiSection(
            id: 'assistant',
            icon: RensiIcons.assistant,
            title: loc.asi_title,
            builder: (_) => const AssistantDiagnostics(),
          ),
        RensiSection(
          id: 'log',
          icon: RensiIcons.history,
          title: loc.dia_sec_log,
          builder: (_) => const LogView(),
        ),
        RensiSection(
          id: 'export',
          icon: RensiIcons.share,
          title: loc.dia_sec_export,
          builder: (_) => ExportPanel(data: _data),
        ),
      ],
    );
  }
}
