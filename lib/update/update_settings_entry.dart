import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/update/update_controller.dart';
import 'package:rensi_iptv/update/update_screen.dart';

/// Fila de Ajustes que abre las actualizaciones; dice si hay una esperando.
class UpdateSettingsEntry extends StatelessWidget {
  const UpdateSettingsEntry({super.key, this.controller});
  final UpdateController? controller;

  @override
  Widget build(BuildContext context) {
    final updater = controller ?? UpdateController.instance;
    return ListenableBuilder(
      listenable: updater,
      builder: (context, _) {
        final loc = context.loc;
        return RensiListRow(
          key: const ValueKey('f:ajustes:actualizar'),
          icon: RensiIcons.refresh,
          title: loc.dia_update_title,
          subtitle: updater.hasUpdate
              ? loc.dia_update_toast('${updater.release!.version}')
              : loc.dia_update_entry_help,
          chevron: true,
          onPressed: () => Navigator.of(context).push(UpdateScreen.route()),
        );
      },
    );
  }
}
