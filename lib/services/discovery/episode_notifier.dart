import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:rensi_iptv/services/reminder_service.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';

/// Avisos del sistema de «Nuevo episodio de ‹serie›». Solo en el móvil: Android
/// TV no enseña notificaciones de apps.
abstract class EpisodeNotifier {
  /// Pide permiso si hace falta. Se llama cuando el usuario pulsa «Avisarme»,
  /// nunca al arrancar.
  Future<bool> requestPermission();

  /// Sin preguntar nada.
  Future<bool> hasPermission();
  Future<void> show({
    required int id,
    required String title,
    required String body,
    required String channelName,
  });
}

class SystemEpisodeNotifier implements EpisodeNotifier {
  final _plugin = FlutterLocalNotificationsPlugin();

  @override
  Future<bool> requestPermission() async {
    try {
      // Inicializa el complemento, que es único en la app, y pide el permiso.
      return await ReminderService.ensureNotificationPermission();
    } catch (e) {
      debugPrint('Avisos de episodios: ${scrubCredentials(e)}');
      return false;
    }
  }

  @override
  Future<bool> hasPermission() async {
    try {
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      return android == null ||
          (await android.areNotificationsEnabled() ?? false);
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> show({
    required int id,
    required String title,
    required String body,
    required String channelName,
  }) async {
    try {
      await _plugin.initialize(const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ));
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (android == null || !(await android.areNotificationsEnabled() ?? false)) {
        return;
      }
      await _plugin.show(
        id,
        title,
        body,
        NotificationDetails(
          android: AndroidNotificationDetails('new_episodes', channelName),
        ),
      );
    } catch (e) {
      debugPrint('Avisos de episodios: ${scrubCredentials(e)}');
    }
  }
}
