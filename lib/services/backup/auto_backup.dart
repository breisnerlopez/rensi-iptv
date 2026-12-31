import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../repositories/prefs/copia_prefs.dart';
import '../../utils/credential_scrubber.dart';
import '../backup_service.dart';
import '../playlist_service.dart';
import 'backup_local_store.dart';

/// Copia semanal en el propio aparato. Las copias de las que cuida se rotan
/// (`LocalBackupStore.autoKept`); las hechas a mano no se tocan.
abstract final class AutoBackup {
  static const every = Duration(days: 7);

  /// Lo que hay que hacer al arrancar, con la base de datos lista y antes de
  /// `runApp`: deshacer una restauración que se quedó a medias (se espera, para
  /// que nada lea un estado mezclado) y, pasado el arranque, la copia semanal
  /// si toca. Nunca lanza.
  static Future<void> onAppStart() async {
    try {
      await BackupService.recoverInterruptedRestore();
    } catch (e) {
      debugPrint('AutoBackup: recuperación fallida: ${scrubCredentials(e)}');
    }
    Timer(const Duration(seconds: 20), runIfDue);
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
      final location = await store.locationFor(await backupAutoTarget.read());
      if (location == null) throw StateError('ningún sitio donde escribir');
      await store.save(
        await BackupService.exportBackupBytes(automatic: true),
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
