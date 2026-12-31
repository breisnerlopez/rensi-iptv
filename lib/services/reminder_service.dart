import 'package:rensi_iptv/a11y/active_localizations.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// Schedules a local notification a few minutes before an EPG programme starts.
/// Degradation-friendly for Android 14+, where exact alarms need a runtime
/// grant: it tries an EXACT alarm and, if that's not permitted, silently falls
/// back to an inexact one (the reminder still fires, just not to-the-second).
class ReminderService {
  ReminderService(this._db);
  final AppDatabase _db;

  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _inited = false;

  /// Cambia al poner o quitar un recordatorio.
  static final ValueNotifier<int> changes = ValueNotifier(0);

  /// How long before the programme start the reminder fires.
  static const Duration lead = Duration(minutes: 5);

  static Future<void> _ensureInit() async {
    if (_inited) return;
    tzdata.initializeTimeZones();
    try {
      // Best-effort local zone; falls back to UTC if the platform name is odd.
      tz.setLocalLocation(tz.getLocation(await _deviceTimeZone()));
    } catch (_) {
      tz.setLocalLocation(tz.UTC);
    }
    const android = AndroidInitializationSettings('ic_stat_rensi');
    const settings = InitializationSettings(android: android);
    await _plugin.initialize(settings);
    _inited = true;
  }

  static Future<String> _deviceTimeZone() async {
    // flutter_local_notifications doesn't expose the zone; DateTime's offset is
    // enough to pick a fixed-offset Etc/GMT zone when a name isn't available.
    final offset = DateTime.now().timeZoneOffset;
    if (offset == Duration.zero) return 'UTC';
    final hours = -offset.inHours; // Etc/GMT signs are inverted
    return 'Etc/GMT${hours >= 0 ? '+' : ''}$hours';
  }

  /// Ensures the OS notification permission (Android 13+ POST_NOTIFICATIONS).
  /// Returns true when a notification could actually be shown. Without it a
  /// scheduled reminder is a SILENT no-op (the alarm fires but nothing is
  /// posted), so callers must gate turning a reminder ON on this — otherwise
  /// the bell would light up while the user never gets notified.
  static Future<bool> ensureNotificationPermission() async {
    await _ensureInit();
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (android == null) return true; // non-Android → nothing to grant
    if (await android.areNotificationsEnabled() ?? false) return true;
    return await android.requestNotificationsPermission() ?? false;
  }

  String reminderId(String playlistId, String channelId, DateTime start) =>
      '$playlistId:$channelId:${start.millisecondsSinceEpoch}';

  /// True if a reminder is already set for this programme.
  Future<bool> isSet(String playlistId, String channelId, DateTime start) async =>
      (await _db.getReminderById(reminderId(playlistId, channelId, start))) !=
      null;

  /// Schedule (or replace) a reminder. Returns false if the start (minus lead)
  /// is already in the past — nothing to schedule.
  Future<bool> schedule({
    required String playlistId,
    required String channelId,
    required String title,
    required DateTime start,
    String? channelName,
  }) async {
    if (!start.isAfter(DateTime.now())) return false;
    final id = reminderId(playlistId, channelId, start);
    final notifId = id.hashCode & 0x7fffffff;
    final alarmed = await _arm(notifId, title, start, channelName);
    // Sin notificación nadie avisaría: no persistir el recordatorio para que la
    // UI no lo pinte como activo. En la TV sí vale: avisa la propia app en
    // pantalla (ver [ReminderWatcher]) y el sistema no enseña notificaciones.
    if (!alarmed && !ResponsiveHelper.isTelevisionDevice) return false;

    await _db.upsertReminder(RemindersCompanion.insert(
      id: id,
      channelId: channelId,
      playlistId: playlistId,
      title: title,
      start: start,
      notificationId: notifId,
    ));
    changes.value++;
    return true;
  }

  /// Programa la notificación. False si el sistema no la va a enseñar.
  Future<bool> _arm(
      int notifId, String title, DateTime start, String? channelName) async {
    var fireAt = start.subtract(lead);
    // Falta menos de lo previsto: se avisa enseguida, no nunca.
    final soon = DateTime.now().add(const Duration(seconds: 5));
    if (fireAt.isBefore(soon)) fireAt = soon;
    try {
      await _ensureInit();
      if (!await ensureNotificationPermission()) return false;
    } catch (_) {
      return false;
    }

    final loc = activeLocalizations();
    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        'epg_reminders',
        loc.acc_reminders_channel,
        channelDescription: loc.acc_reminders_channel_help,
        importance: Importance.high,
        priority: Priority.high,
      ),
    );

    Future<void> doSchedule(AndroidScheduleMode mode) => _plugin.zonedSchedule(
          notifId,
          scrubTitle(title),
          channelName == null ? null : scrubTitle(channelName),
          tz.TZDateTime.from(fireAt, tz.local),
          details,
          androidScheduleMode: mode,
          uiLocalNotificationDateInterpretation:
              UILocalNotificationDateInterpretation.absoluteTime,
        );

    try {
      await doSchedule(AndroidScheduleMode.exactAllowWhileIdle);
    } catch (_) {
      // Exact alarms not permitted (Android 14+ without the grant) → inexact.
      try {
        await doSchedule(AndroidScheduleMode.inexactAllowWhileIdle);
      } catch (e) {
        if (kDebugMode) debugPrint('ReminderService schedule failed: ${scrubCredentials(e)}');
        return false;
      }
    }
    return true;
  }

  /// Todos los pendientes, por hora. Limpia los que ya pasaron.
  Future<List<ReminderData>> pending({DateTime? now}) async {
    final at = now ?? DateTime.now();
    final out = <ReminderData>[];
    for (final r in await _db.getAllReminders()) {
      if (r.start.isBefore(at.subtract(const Duration(minutes: 30)))) {
        await _db.deleteReminderById(r.id);
      } else {
        out.add(r);
      }
    }
    return out;
  }

  /// Vuelve a programar las notificaciones: tras restaurar una copia hay filas
  /// sin alarma en este aparato.
  Future<void> rearm() async {
    final now = DateTime.now();
    for (final r in await pending()) {
      if (r.start.isAfter(now.add(lead))) {
        if (!await _arm(r.notificationId, r.title, r.start, null)) return;
      }
    }
  }

  Future<void> cancel(
      String playlistId, String channelId, DateTime start) async {
    final id = reminderId(playlistId, channelId, start);
    final row = await _db.getReminderById(id);
    if (row != null) await remove(row);
  }

  Future<void> remove(ReminderData row) async {
    try {
      await _ensureInit();
      await _plugin.cancel(row.notificationId);
    } catch (_) {
      // Sin plugin (tests, escritorio) no hay alarma que quitar.
    }
    await _db.deleteReminderById(row.id);
    changes.value++;
  }

  /// Toggle: schedule if not set, cancel if set. Returns the new state (true =
  /// reminder now active).
  Future<bool> toggle({
    required String playlistId,
    required String channelId,
    required String title,
    required DateTime start,
    String? channelName,
  }) async {
    if (await isSet(playlistId, channelId, start)) {
      await cancel(playlistId, channelId, start);
      return false;
    }
    return schedule(
      playlistId: playlistId,
      channelId: channelId,
      title: title,
      start: start,
      channelName: channelName,
    );
  }
}

/// Aviso EN PANTALLA de los recordatorios mientras la app está abierta. En una
/// TV es el único que se ve: Google TV no enseña las notificaciones.
class ReminderWatcher {
  ReminderWatcher(this._service, this.onDue, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  final ReminderService _service;
  final void Function(ReminderData reminder) onDue;
  final DateTime Function() _clock;

  final Set<String> _announced = {};
  Timer? _timer;
  bool _running = false;

  void start() {
    if (_running) return;
    _running = true;
    ReminderService.changes.addListener(_check);
    _check();
  }

  void stop() {
    _running = false;
    ReminderService.changes.removeListener(_check);
    _timer?.cancel();
  }

  Future<void> _check() async {
    _timer?.cancel();
    if (!_running) return;
    var wait = const Duration(minutes: 5);
    try {
      final now = _clock();
      for (final r in await _service.pending(now: now)) {
        if (_announced.contains(r.id)) continue;
        final at = r.start.subtract(ReminderService.lead);
        if (!at.isAfter(now)) {
          _announced.add(r.id);
          onDue(r);
        } else {
          final left = at.difference(now);
          if (left < wait) wait = left;
        }
      }
    } catch (_) {
      // La base puede estar cerrándose; se vuelve a mirar en el próximo turno.
    }
    // Temporizadores cortos: un aparato suspendido se despierta con retraso.
    if (_running) {
      _timer?.cancel();
      _timer = Timer(wait + const Duration(milliseconds: 200), _check);
    }
  }
}
