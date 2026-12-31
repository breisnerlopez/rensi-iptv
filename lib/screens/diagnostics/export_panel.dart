import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/diagnostico_sections.dart';
import 'package:rensi_iptv/diagnostics/diagnostic_log.dart';
import 'package:rensi_iptv/diagnostics/diagnostic_report.dart';
import 'package:rensi_iptv/diagnostics/diagnostics_boot.dart';
import 'package:rensi_iptv/diagnostics/report_link.dart';
import 'package:rensi_iptv/diagnostics/system_bridge.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:share_plus/share_plus.dart';

/// Sacar el informe del aparato: archivo, memoria USB, teléfono por QR,
/// compartir (móvil) o un informe de GitHub ya escrito.
class ExportPanel extends StatefulWidget {
  const ExportPanel({
    super.key,
    required this.data,
    this.bridge,
    this.openLink = ReportLink.open,
  });

  final ValueListenable<DiagnosticData?> data;
  final SystemBridge? bridge;
  final Future<ReportLink> Function(Uint8List bytes, String name) openLink;

  @override
  State<ExportPanel> createState() => _ExportPanelState();
}

class _ExportPanelState extends State<ExportPanel> {
  late final _bridge = widget.bridge ?? SystemBridge.instance;
  List<({String id, bool usb, String? label})> _targets = const [];

  @override
  void initState() {
    super.initState();
    unawaited(
      _bridge.exportTargets().then((t) {
        if (mounted) setState(() => _targets = t);
      }),
    );
  }

  DiagnosticReport _report() => DiagnosticReport(
    widget.data.value ?? const DiagnosticData(),
    context.loc,
  );

  Uint8List _bytes() =>
      Uint8List.fromList(_report().toBytes(DiagnosticLog.instance.mask));

  String get _name {
    String two(int n) => n.toString().padLeft(2, '0');
    final d = DateTime.now();
    return 'rensi-informe-${d.year}${two(d.month)}${two(d.day)}-'
        '${two(d.hour)}${two(d.minute)}.txt';
  }

  Future<void> _save(String target) async {
    final path = await _bridge.saveReport(target, _name, _bytes());
    if (!mounted) return;
    final loc = context.loc;
    if (path == null) {
      RensiToast.show(context, loc.dia_export_failed, isError: true);
    } else {
      await showRensiDialog<void>(
        context,
        title: loc.dia_export_saved,
        message: path,
        actions: [RensiDialogAction(label: loc.dis_close, value: null)],
      );
    }
  }

  Future<void> _toPhone() async {
    ReportLink? link;
    try {
      link = await widget.openLink(_bytes(), _name);
    } catch (_) {
      if (mounted) {
        RensiToast.show(context, context.loc.dia_no_lan, isError: true);
      }
      return;
    }
    if (mounted) {
      final loc = context.loc;
      await showQrDialog(
        context,
        title: loc.dia_export_phone,
        body: loc.dia_export_phone_body,
        data: '${link.uri}',
      );
    }
    await link.close();
  }

  Future<void> _github() {
    final loc = context.loc;
    final url = _report().githubIssue(DiagnosticLog.instance.mask);
    return showQrDialog(
      context,
      title: loc.dia_export_github,
      body: loc.dia_export_github_body,
      data: '$url',
      showAddress: false,
    );
  }

  Future<void> _share() async {
    final loc = context.loc;
    try {
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile.fromData(_bytes(), mimeType: 'text/plain', name: _name),
          ],
          fileNameOverrides: [_name],
          subject: 'Rensi IPTV — ${loc.dia_title}',
        ),
      );
    } catch (_) {
      if (mounted) {
        RensiToast.show(context, loc.dia_export_failed, isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final m = RensiMetrics.of(context);
    return ValueListenableBuilder(
      valueListenable: widget.data,
      builder: (context, data, _) {
        final ready = data != null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                m.rowPadding,
                0,
                m.rowPadding,
                RensiSpace.s4,
              ),
              child: Text(
                DiagnosticsBoot.knowsPlaylists
                    ? loc.dia_export_privacy
                    : loc.dia_export_unmasked,
                style: t.body.copyWith(color: c.text2),
              ),
            ),
            if (!m.isTv)
              RensiListRow(
                key: const ValueKey('f:exportar:compartir'),
                icon: RensiIcons.share,
                title: loc.dia_export_share,
                enabled: ready,
                onPressed: _share,
              ),
            RensiListRow(
              key: const ValueKey('f:exportar:telefono'),
              icon: RensiIcons.download,
              title: loc.dia_export_phone,
              subtitle: loc.dia_export_phone_help,
              enabled: ready,
              onPressed: _toPhone,
            ),
            for (final target in _targets)
              RensiListRow(
                key: ValueKey('f:exportar:${target.usb ? 'usb' : 'archivo'}'),
                icon: RensiIcons.downloadDone,
                title: target.usb
                    ? loc.dia_export_usb(target.label ?? 'USB')
                    : loc.dia_export_file,
                enabled: ready,
                onPressed: () => _save(target.id),
              ),
            RensiListRow(
              key: const ValueKey('f:exportar:github'),
              icon: RensiIcons.edit,
              title: loc.dia_export_github,
              subtitle: loc.dia_export_github_help,
              enabled: ready,
              onPressed: _github,
            ),
          ],
        );
      },
    );
  }
}

/// Diálogo con un código QR y lo que hay que hacer con él.
Future<void> showQrDialog(
  BuildContext context, {
  required String title,
  required String body,
  required String data,
  bool showAddress = true,
}) => showRensiDialog<void>(
  context,
  title: title,
  content: Builder(
    builder: (context) {
      final t = RensiType.of(context);
      final c = RensiColors.of(context);
      return Column(
        children: [
          Text(body, style: t.body.copyWith(color: c.text2)),
          const SizedBox(height: RensiSpace.s4),
          RensiQr(data, size: 220),
          if (showAddress) ...[
            const SizedBox(height: RensiSpace.s3),
            Text(
              data,
              textDirection: TextDirection.ltr,
              textAlign: TextAlign.center,
              style: t.bodyStrong,
            ),
          ],
        ],
      );
    },
  ),
  actions: [RensiDialogAction(label: context.loc.dis_close, value: null)],
);
