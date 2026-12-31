// Historial unificado del casting en la TV (F6.3).
//
// Lo enviado se guarda en la lista real de la TV cuando la TV tiene esa misma
// fuente; si no, en la partición sintética `__cast__:<móvil>`. Un título nunca
// queda en las dos.
import '../../models/playlist_model.dart';
import '../../models/watch_history.dart';
import '../history_received.dart';
import '../watch_history_service.dart';
import 'cast_privacy.dart';
import 'cast_protocol.dart';
import 'cast_protocol_v2.dart';
import 'cast_receiver_server.dart';
import 'package:rensi_iptv/utils/resume_position.dart';

const castPlaylistId = '__cast__';

/// Lista sintética del historial de casting, PARTICIONADA por dispositivo:
/// la TV sincroniza el progreso de un título solo al móvil que lo envió. Con
/// [deviceId] vacío (móvil antiguo) es el `__cast__` plano.
String castHistoryPlaylistId(String deviceId) =>
    deviceId.isEmpty ? castPlaylistId : '$castPlaylistId:$deviceId';

/// La lista de la TV que corresponde a la fuente de un móvil: mismo id (copia de
/// seguridad restaurada) o misma cuenta. Null si la TV no la tiene.
Playlist? matchCastSource(
    List<Playlist> local, {
    required String source,
    String providerId = '',
}) {
  for (final p in local) {
    if (providerId.isNotEmpty && p.id == providerId) return p;
  }
  if (source.isEmpty) return null;
  for (final p in local) {
    if (castSourceKey(url: p.url, username: p.username) == source) return p;
  }
  return null;
}

/// Lo que este aparato, teléfono o TV, cuenta al otro de [playlistId].
Future<List<HistorySyncItem>> historyToShare(
        WatchHistoryService svc, String playlistId) =>
    svc.historySyncDeltas(playlistId, only: CastPrivacy.shareable);

/// Guarda en [playlistId] lo recibido del otro, sin lo que aquí es privado.
/// Devuelve cuántas filas escribió.
Future<int> receiveHistory(WatchHistoryService svc, String playlistId,
        List<HistorySyncItem> items) async =>
    svc.mergeHistorySync(
        playlistId, await CastPrivacy.receivable(playlistId, items));

/// Mezcla en la TV los deltas de «continuar viendo» de un móvil y devuelve los
/// de la misma lista para responderle. Sin [playlistId] usa la partición del
/// móvil, así que una respuesta nunca incluye filas de otro, ni nada de lo que
/// calla [CastPrivacy].
Future<({int written, List<HistorySyncItem> reply})> mergeAndReplyHistorySync(
  WatchHistoryService svc,
  String deviceId,
  List<HistorySyncItem> items, {
  String? playlistId,
}) async {
  final pid = playlistId ?? castHistoryPlaylistId(deviceId);
  final written = await receiveHistory(svc, pid, items);
  return (written: written, reply: await historyToShare(svc, pid));
}

/// Pasa lo que ya hubiera en la partición de casting a la lista real [to]. Se
/// conserva el progreso más avanzado y se borra el origen: así «Continuar
/// viendo» no enseña el mismo título dos veces.
Future<int> migrateCastPartition(
    WatchHistoryService svc, String deviceId, String to) async {
  final from = castHistoryPlaylistId(deviceId);
  final rows = await svc.getContinueWatching(from);
  // Sin título llegaron por la sincronización, no por un envío: si en la lista
  // real resultan ser privadas, no se pasan.
  final synced = [for (final h in rows) if (h.title.trim().isEmpty) h];
  final allowed = {
    for (final i in await CastPrivacy.receivable(to, [
      for (final h in synced)
        HistorySyncItem(
          streamId: h.streamId,
          posMs: 0,
          durMs: 0,
          contentTypeIndex: h.contentType.index,
          lastWatchedMs: 0,
        ),
    ]))
      i.streamId,
  };
  for (final h in rows) {
    if (synced.contains(h) && !allowed.contains(h.streamId)) {
      await svc.deleteWatchHistory(from, h.streamId);
      continue;
    }
    final existing = await svc.getWatchHistory(to, h.streamId);
    final better = existing == null ||
        (h.watchDuration ?? Duration.zero) >
            (existing.watchDuration ?? Duration.zero);
    if (better) {
      HistoryReceived([(playlistId: to, at: h.lastWatched)], movedFrom: from)
          .emit();
      await svc.saveWatchHistory(WatchHistory(
        playlistId: to,
        contentType: h.contentType,
        streamId: h.streamId,
        seriesId: h.seriesId ?? existing?.seriesId,
        watchDuration: h.watchDuration,
        totalDuration: h.totalDuration,
        lastWatched: h.lastWatched,
        imagePath: (h.imagePath ?? '').isNotEmpty
            ? h.imagePath
            : existing?.imagePath,
        title: h.title.isNotEmpty ? h.title : (existing?.title ?? ''),
        containerExtension: h.containerExtension,
        watchedAt: h.watchedAt,
      ));
    } else if (h.watchedAt != null) {
      await svc.saveWatchHistory(existing!..watchedAt ??= h.watchedAt);
    }
    await svc.deleteWatchHistory(from, h.streamId);
  }
  return rows.length;
}

/// Desde dónde arrancar: el progreso MÁS RECIENTE entre el del móvil y el de la
/// TV. Las antigüedades se miden cada una con su propio reloj, así que no
/// importa que no estén en hora. Una fila ya vista entera no cuenta.
int chooseCastStart({
  required int phoneMs,
  required int phoneAgeMs,
  WatchHistory? tv,
  required DateTime now,
}) {
  final tvMs = tv?.watchDuration?.inMilliseconds ?? 0;
  final total = tv?.totalDuration?.inMilliseconds ?? 0;
  if (tv == null || tvMs <= 0 || isFinished(tvMs, total)) {
    return phoneMs;
  }
  if (phoneAgeMs < 0) return phoneMs > 0 ? phoneMs : tvMs;
  final tvAge = now.difference(tv.lastWatched).inMilliseconds;
  // El reloj de la TV saltó hacia atrás: la antigüedad no dice nada.
  if (tvAge < 0) return phoneMs > tvMs ? phoneMs : tvMs;
  return tvAge < phoneAgeMs ? tvMs : phoneMs;
}

/// Fuente de un LOAD: la que declara el móvil v2, o la que se deduce de las
/// credenciales con las que se va a reproducir.
String castLoadSource(CastLoadRequest load) => load.source.isNotEmpty
    ? load.source
    : castSourceKey(url: load.url, username: load.username);
