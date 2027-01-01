import 'dart:async';

import 'package:rensi_iptv/services/drive/drive_service.dart';
import 'package:rensi_iptv/services/groups/group_scheduler.dart';
import 'package:rensi_iptv/services/trakt/trakt_cast_events.dart';
import 'package:rensi_iptv/services/trakt/trakt_service.dart';

/// Lo que trabaja con las cuentas conectadas. Se llama una vez al abrir la app
/// y no la hace esperar; sin cuenta no toca la red.
void startAccountServices() {
  unawaited(TraktService.instance.start(cast: CastEventsTraktSource()));
  unawaited(DriveService.startAutoBackup());
  unawaited(GroupScheduler.startForApp());
}
