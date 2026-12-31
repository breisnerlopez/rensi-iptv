import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/diagnostics/diagnostics_screen.dart';

/// Fila de Ajustes que abre el diagnóstico.
class DiagnosticsSettingsEntry extends StatelessWidget {
  const DiagnosticsSettingsEntry({super.key});

  @override
  Widget build(BuildContext context) => RensiListRow(
        key: const ValueKey('f:ajustes:diagnostico'),
        icon: RensiIcons.info,
        title: context.loc.dia_title,
        subtitle: context.loc.dia_entry_help,
        chevron: true,
        onPressed: () =>
            Navigator.of(context).push(DiagnosticsScreen.route()),
      );
}
