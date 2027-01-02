import 'package:drift/drift.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/service_locator.dart';

/// Conexiones que la cuenta deja abrir a la vez. Pasarse no solo corta el
/// vídeo: muchos paneles bloquean la cuenta.
abstract final class LiveConnections {
  /// Máximo de la cuenta; null si el proveedor no lo dice (M3U, o un panel que
  /// manda 0 o nada). No pregunta a la red: es lo que dijo al sincronizar.
  static Future<int?> max(Playlist playlist) async {
    if (playlist.type != PlaylistType.xtream) return null;
    try {
      final user =
          await getIt<AppDatabase>().getUserInfoByPlaylistId(playlist.id);
      final n = int.tryParse(user?.maxConnections.trim() ?? '');
      return n == null || n <= 0 ? null : n;
    } catch (_) {
      return null;
    }
  }

  /// ¿Hay una grabación en marcha? (Las pruebas ponen la suya.)
  static bool Function() recording = () =>
      DvrService.instance.isRecording || DvrService.instance.saving.value;

  /// Conexiones que esta app tiene abiertas ahora: el reproductor, las
  /// descargas en curso y la grabación que sigue sin reproductor delante.
  static Future<int> inUse() async {
    var n = PlayerState.isPlayerActive || PlayerState.replacing ? 1 : 0;
    final dvr = DvrService.instance;
    // También la que se está cerrando: el relevo aún retiene su conexión.
    if (dvr.holdsConnection) n++;
    try {
      final db = getIt<AppDatabase>();
      final count = countAll();
      final row = await (db.selectOnly(db.downloads)
            ..addColumns([count])
            ..where(db.downloads.status.isIn(const ['queued', 'downloading'])))
          .getSingle();
      n += row.read(count) ?? 0;
    } catch (_) {}
    return n;
  }

  /// ¿Cabe la vista previa? Con una sola conexión (o sin saberlo), solo si la
  /// app no está usando ninguna; y quien la abra debe cerrarla del todo antes
  /// de sintonizar (`EpgPreviewController.release`).
  ///
  /// Grabando, nunca: la vista previa sería una segunda conexión abierta sin
  /// preguntar.
  static Future<bool> mayPreview(Playlist playlist) async =>
      !recording() &&
      !PlayerState.isPlayerActive &&
      !PlayerState.replacing &&
      await inUse() < (await max(playlist) ?? 1);
}
