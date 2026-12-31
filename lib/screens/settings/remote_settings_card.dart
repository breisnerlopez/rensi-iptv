import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/remote/remote_settings_screen.dart';
import 'package:rensi_iptv/screens/remote/remote_test_screen.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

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
    return RensiRowGroup(
      flat: true,
      children: [
        RensiListRow(
          key: const ValueKey('settingsRemote'),
          title: loc.map_title,
          subtitle: loc.map_card_subtitle,
          chevron: true,
          onPressed: () => _open(context, const RemoteSettingsScreen()),
        ),
        RensiListRow(
          key: const ValueKey('settingsRemoteTest'),
          title: loc.map_test,
          subtitle: loc.map_test_subtitle,
          chevron: true,
          onPressed: () => _open(context, const RemoteTestScreen()),
        ),
      ],
    );
  }
}
