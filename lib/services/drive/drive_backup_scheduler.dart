import 'dart:async';

import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/drive/drive_backup.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/player_state.dart';

/// Copia automática: cada semana y diez minutos después del último cambio de
/// fuentes o ajustes. Vive mientras la app está abierta (en una TV no hay
/// trabajo en segundo plano fiable) y falla en silencio: el motivo queda en el
/// estado que enseña la pantalla de copia.
class DriveBackupScheduler {
  DriveBackupScheduler({
    required this.backup,
    this.tick = const Duration(minutes: 2),
    bool Function()? isBusy,
  }) : _isBusy = isBusy ?? (() => PlayerState.isPlayerActive);

  final DriveBackup backup;
  final Duration tick;
  final bool Function() _isBusy;

  static const settle = Duration(minutes: 10);
  static const maxAge = Duration(days: 7);
  static const _retryAfterError = Duration(hours: 1);

  Timer? _timer;
  bool _checking = false;
  String? _pending;
  DateTime? _pendingSince;
  DateTime? _failedAt;

  bool get isRunning => _timer != null;

  void start() {
    _timer ??= Timer.periodic(tick, (_) => unawaited(check()));
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _pending = _pendingSince = _failedAt = null;
  }

  /// Evalúa si toca copiar. Devuelve si hizo una copia.
  Future<bool> check() async {
    if (_checking || _isBusy()) return false;
    _checking = true;
    try {
      if (!await UserPreferences.getDriveBackupAuto()) return false;
      if (await backup.auth.backupGrant() == null) return false;
      final now = backup.auth.now();
      final failed = _failedAt;
      if (failed != null && now.difference(failed) < _retryAfterError) {
        return false;
      }
      final fingerprint = await DriveBackup.sourcesFingerprint();
      if (fingerprint.isEmpty) return false;
      final state = await backup.state();
      final changed = fingerprint != state.fingerprint;
      if (!changed) {
        _pending = _pendingSince = null;
      } else if (fingerprint != _pending) {
        // Otro cambio: la cuenta de diez minutos vuelve a empezar.
        _pending = fingerprint;
        _pendingSince = now;
      }
      final last = state.lastAt;
      final settled = changed && now.difference(_pendingSince!) >= settle;
      final stale = last == null
          ? settled
          : now.difference(last) >= maxAge;
      if (!settled && !stale) return false;
      try {
        await backup.backupNow(automatic: true);
        _failedAt = _pending = _pendingSince = null;
        return true;
      } on DriveException {
        _failedAt = now;
        return false;
      }
    } catch (_) {
      // Nada de aquí puede molestar al usuario.
      return false;
    } finally {
      _checking = false;
    }
  }
}
