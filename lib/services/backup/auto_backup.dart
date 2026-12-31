import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../repositories/prefs/copia_prefs.dart';
import '../../screens/backup/upgrade_notice.dart';
import '../../utils/credential_scrubber.dart';
import '../../utils/responsive_helper.dart';
import '../backup_service.dart';
import '../player_state.dart';
import '../playlist_service.dart';
import 'backup_local_store.dart';
import 'old_backups.dart';
import 'upgrade_guard.dart';

/// Copia semanal en el propio aparato. Las copias de las que cuida se rotan
/// (`LocalBackupStore.autoKept`); las hechas a mano no se tocan.
abstract final class AutoBackup {
  static const every = Duration(days: 7);

  static Timer? _timer;

  /// Lo que hay que hacer al arrancar, justo después de `setupServiceLocator`
  /// (nada debe haber abierto aún la base de datos) y antes de `runApp`. Se
  /// espera, para que nada lea un estado a medias:
  ///
  /// 1. lo pendiente de una actualización ([UpgradeGuard]);
  /// 2. deshacer una restauración que se quedó a medias.
  ///
  /// Pasado el arranque hace la copia semanal si toca. Nunca lanza.
  static Future<void> onAppStart() async {
    try {
      await UpgradeGuard.onAppStart();
    } catch (e) {
      debugPrint('AutoBackup: actualización: ${scrubCredentials(e)}');
    }
    final mode = UpgradeGuard.failure.value?.mode;
    try {
      // Sobre una base en memoria se daría por hecha y se perdería.
      if (mode == null || mode == UpgradeMode.provisional) {
        await BackupService.recoverInterruptedRestore();
      }
    } catch (e) {
      debugPrint('AutoBackup: recuperación fallida: ${scrubCredentials(e)}');
    }
    if (UpgradeNotice.needed) UpgradeNotice.schedule();
    _schedule(const Duration(seconds: 20));
  }

  static void _schedule(Duration delay) {
    _timer?.cancel();
    _timer = Timer(delay, () {
      // Copiar un catálogo grande mientras se ve un vídeo lo haría tartamudear.
      if (PlayerState.isPlayerActive) {
        _schedule(const Duration(minutes: 5));
      } else {
        unawaited(_whenIdle());
      }
    });
  }

  static Future<void> _whenIdle() async {
    // Con los datos a medio actualizar no se puede saber qué quitar.
    if (UpgradeGuard.failure.value == null) await OldBackups.cleanAutomatic();
    await runIfDue();
  }

  @visibleForTesting
  static void debugCancel() => _timer?.cancel();

  /// Dónde se guarda. Sin elegirlo, en la TV va a Descargas, que sigue ahí al
  /// reinstalar: allí no hay forma cómoda de sacar la copia de la app.
  static Future<BackupPlace> target() async {
    final chosen = await backupAutoTarget.readOrNull();
    if (chosen != null) return BackupPlace.values.byName(chosen);
    return ResponsiveHelper.isTelevisionDevice
        ? BackupPlace.downloads
        : BackupPlace.app;
  }

  /// Devuelve true si hizo una copia. Un fallo no lanza: queda anotado en
  /// [backupLastFailed] y se reintenta en el siguiente arranque.
  static Future<bool> runIfDue({DateTime? now}) async {
    try {
      if (!await backupAuto.read()) return false;
      final time = now ?? DateTime.now();
      final last =
          DateTime.fromMillisecondsSinceEpoch(await backupLastAt.read());
      // Una fecha futura es un reloj que se corrigió: no espera a alcanzarla.
      if (!last.isAfter(time) && time.difference(last) < every) return false;
      // Sin listas no hay nada que valga la pena guardar, y una copia vacía
      // acabaría expulsando a las buenas.
      if ((await PlaylistService.getPlaylists()).isEmpty) return false;

      final store = LocalBackupStore.instance;
      final location = await store.locationFor((await target()).name);
      if (location == null) throw StateError('ningún sitio donde escribir');
      await store.save(
        await BackupService.exportOutside(automatic: true),
        location,
        automatic: true,
        now: time,
      );
      await backupLastAt.write(time.millisecondsSinceEpoch);
      await backupLastFailed.write(false);
      return true;
    } catch (e) {
      debugPrint('AutoBackup: ${scrubCredentials(e)}');
      try {
        await backupLastFailed.write(true);
      } catch (_) {/* ni siquiera se puede anotar */}
      return false;
    }
  }
}
