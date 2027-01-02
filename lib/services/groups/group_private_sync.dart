import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/groups/group_private.dart';
import 'package:rensi_iptv/services/sync/sync_collections.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';

/// La marca de «sesión que pasó a incógnito» viaja a mis otros aparatos junto
/// al historial, por las marcas de fila de la sincronización
/// ([HistoryMarksSync]): el otro aparato recibe la fila, para poder seguir
/// viendo, y la marca, para no compartirla con el grupo.
///
/// La marca va aparte de la fila y no toca su fecha: no puede pisar lo que
/// otro aparato vio después. Si allí la fila ya es posterior (se siguió
/// viendo a la vista), la marca no se entrega y eso sí se comparte.
///
/// Un aparato mío con una versión anterior de la app no conoce estas marcas
/// y compartirá la fila: no tiene arreglo desde aquí.
abstract final class GroupPrivateSync {
  /// El nombre de la marca en la sincronización.
  static const name = 'g';

  /// Una vez, al abrir la app y antes de que la sincronización empiece.
  static void attach() {
    HistoryMarksSync.marks = current;
    HistoryMarksSync.onMarks = received;
    // Puede marcarse sin que la fila cambie: que suba ya.
    GroupPrivateSessions.onChanged =
        () => EventBus().emit(HistoryMarksSync.changedEvent, null);
  }

  static void detach() {
    if (HistoryMarksSync.marks == current) HistoryMarksSync.marks = null;
    if (HistoryMarksSync.onMarks == received) HistoryMarksSync.onMarks = null;
    GroupPrivateSessions.onChanged = null;
  }

  /// Las filas del historial que ahora mismo tapa una marca, con la fecha de
  /// la fila (que es con la que la sincronización las reconoce).
  static Future<List<HistoryMark>> current() async {
    final marks = await GroupPrivateSessions.read();
    if (marks.isEmpty) return const [];
    final history = WatchHistoryService();
    final out = <HistoryMark>[];
    for (final e in marks.entries) {
      final cut = e.key.indexOf('|');
      if (cut <= 0) continue;
      final playlistId = e.key.substring(0, cut);
      final streamId = e.key.substring(cut + 1);
      final row = await history.getWatchHistory(playlistId, streamId);
      if (row == null || row.lastWatched.millisecondsSinceEpoch > e.value) {
        continue;
      }
      out.add((
        playlistId: playlistId,
        streamId: streamId,
        at: row.lastWatched,
        marks: const {name: 1},
      ));
    }
    return out;
  }

  /// Lo que llega de otro aparato mío: esas filas tampoco se comparten aquí.
  static Future<void> received(List<HistoryMark> marks) async {
    for (final m in marks) {
      if (m.marks[name] != 1) continue;
      await GroupPrivateSessions.mark(m.playlistId, m.streamId, m.at,
          notify: false);
    }
  }
}
