import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/screens/epg/epg_reminders.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/epg_refresh_service.dart';

/// Lo que la guía hace por su cuenta con la app abierta: mantenerse al día y
/// avisar de los recordatorios. Se llama UNA vez desde `main`; no retrasa el
/// primer fotograma.
void startEpgBackground() {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    EpgRefreshService.instance.startSchedule(() => AppState.currentPlaylist);
    EpgReminderAlerts.start();
  });
}
