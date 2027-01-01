// Política de descargas offline: qué se considera "visto" (para borrar al ver)
// y qué purgar para respetar el tope de espacio. Pura y testeable; el
// DownloadService la usa para decidir. Ver DOWNLOAD_ARCHITECTURE.md §2.3.
class DownloadEntry {
  final int id;
  final int bytes;
  final bool watched;
  final int addedAt; // epoch ms; más antiguo = candidato a purga
  const DownloadEntry({
    required this.id,
    required this.bytes,
    required this.watched,
    required this.addedAt,
  });
}

/// Espacio que las descargas nunca ocupan: el sistema y la base de datos de la
/// app dejan de funcionar bien con el disco lleno.
const int kDownloadReserveBytes = 1024 * 1024 * 1024;

/// Por debajo de esto, la ficha no ofrece descargar en la TV.
const int kDownloadPromoteBytes = 2 * 1024 * 1024 * 1024;

/// Por qué no cabe una descarga.
enum DownloadFit {
  ok,

  /// Pasaría del tope elegido.
  quota,

  /// No queda sitio de verdad en la unidad.
  space,
}

/// ¿Caben [needBytes] más? [quotaBytes] 0 = sin tope propio. [reservedBytes] es
/// lo que aún les falta por escribir a las que ya están bajando. Con
/// [freeBytes] null (no se pudo saber) solo cuenta el tope.
DownloadFit downloadFits({
  required int needBytes,
  required int usedBytes,
  required int quotaBytes,
  required int? freeBytes,
  int reservedBytes = 0,
}) {
  if (quotaBytes > 0 && usedBytes + reservedBytes + needBytes > quotaBytes) {
    return DownloadFit.quota;
  }
  if (freeBytes != null &&
      freeBytes - reservedBytes - needBytes < kDownloadReserveBytes) {
    return DownloadFit.space;
  }
  return DownloadFit.ok;
}

/// Cuántas descargas puede haber a la vez en una cuenta que admite [limit]
/// conexiones, con o sin algo reproduciéndose de esa cuenta.
///
/// Se deja siempre una libre para ver: pasarse un instante del límite es lo que
/// lleva a muchos proveedores a cortar o bloquear. Con una sola conexión se
/// descarga mientras no se ve nada.
///
/// [recording]: además se está grabando un canal de esa cuenta por detrás
/// (otra conexión, que no es la de ver): una descarga menos.
int downloadSlots(
    {required int limit, required bool playing, bool recording = false}) {
  if (limit <= 1) return playing || recording ? 0 : 1;
  final slots = limit - 1 - (recording ? 1 : 0);
  return slots < 0 ? 0 : slots;
}

class DownloadPolicy {
  const DownloadPolicy({
    this.capBytes = 10 * 1024 * 1024 * 1024,
    this.deleteWatched = false,
    this.watchedThreshold = 0.95,
  });

  final int capBytes;
  final bool deleteWatched;
  final double watchedThreshold;

  /// "Visto" cuando la posición alcanza el umbral del total. Conservador: si no
  /// hay duración fiable, NO se marca visto (no destruir sobre señal dudosa).
  bool isWatched(Duration? position, Duration? total) {
    if (total == null || total.inMilliseconds <= 0 || position == null) {
      return false;
    }
    return position.inMilliseconds >= total.inMilliseconds * watchedThreshold;
  }

  /// Ids a purgar para que el total (+ lo que entra) no supere el tope.
  /// Orden de sacrificio: primero los VISTOS (más antiguos), luego los
  /// no-vistos más antiguos (LRU). Devuelve vacío si ya cabe.
  List<int> idsToPurge(List<DownloadEntry> current, {int incomingBytes = 0}) {
    var total =
        current.fold<int>(0, (s, e) => s + e.bytes) + incomingBytes;
    if (total <= capBytes) return const [];
    final order = [...current]..sort((a, b) {
      if (a.watched != b.watched) return a.watched ? -1 : 1; // vistos primero
      return a.addedAt.compareTo(b.addedAt); // más antiguo primero
    });
    final purge = <int>[];
    for (final e in order) {
      if (total <= capBytes) break;
      purge.add(e.id);
      total -= e.bytes;
    }
    return purge;
  }
}
