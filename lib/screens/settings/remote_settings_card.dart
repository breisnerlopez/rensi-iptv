import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/mando_parts.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/redesign/rensi_settings.dart';
import 'package:rensi_iptv/screens/remote/remote_settings_screen.dart';
import 'package:rensi_iptv/screens/remote/remote_test_screen.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/section_title_widget.dart';

/// Ajustes → «Mando»: remapeo de botones y «Probar mando».
///
/// No pinta nada en un teléfono sin teclado ni mando, así que quien la aloja
/// puede incluirla siempre.
class RemoteSettingsCard extends StatelessWidget {
  const RemoteSettingsCard({super.key});

  static bool isRelevant(BuildContext context) =>
      ResponsiveHelper.isDesktopOrTV(context) ||
      MediaQuery.navigationModeOf(context) == NavigationMode.directional;

  void _open(BuildContext context, Widget screen) => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => screen));

  @override
  Widget build(BuildContext context) {
    if (!isRelevant(context)) return const SizedBox.shrink();
    final loc = context.loc;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitleWidget(title: loc.map_section),
        RensiSettingsCard(
          child: Column(
            children: [
              ListTile(
                key: const ValueKey('settingsRemote'),
                leading: const Icon(RensiIcons.remote),
                title: Text(loc.map_title),
                subtitle: Text(loc.map_card_subtitle),
                trailing: const Icon(RensiIcons.chevronEnd),
                onTap: () => _open(context, const RemoteSettingsScreen()),
              ),
              const Divider(height: 1),
              ListTile(
                key: const ValueKey('settingsRemoteTest'),
                leading: const Icon(MandoIcons.test),
                title: Text(loc.map_test),
                subtitle: Text(loc.map_test_subtitle),
                trailing: const Icon(RensiIcons.chevronEnd),
                onTap: () => _open(context, const RemoteTestScreen()),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
      ],
    );
  }
}
