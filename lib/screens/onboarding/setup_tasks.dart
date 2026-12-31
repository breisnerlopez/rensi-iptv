import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/screens/onboarding/home_notices.dart';
import 'package:rensi_iptv/screens/settings/settings_screen.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';
import 'package:rensi_iptv/services/trakt/trakt_service.dart';

/// Las cuentas que ofrece «Completa tu configuración». Si esta compilación no
/// puede conectarse a una, no se propone.
List<SetupTask> accountSetupTasks() => [
      SetupTask(
        id: 'trakt',
        icon: RensiIcons.history,
        title: 'Trakt',
        isDone: () async {
          final trakt = TraktService.instance;
          await trakt.load();
          return trakt.status != TraktStatus.disconnected &&
              trakt.status != TraktStatus.needsReconnect;
        },
        open: _accounts,
      ),
      SetupTask(
        id: 'drive',
        icon: RensiIcons.source,
        title: 'Google Drive',
        isDone: () async {
          final drive = await DriveService.instance();
          return !drive.isConfigured || drive.isConnected;
        },
        open: _accounts,
      ),
    ];

Widget _accounts(BuildContext context) =>
    const SettingsScreen(initial: SettingsCategory.accounts);
