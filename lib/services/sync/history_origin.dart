import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/prefs/drive_prefs.dart';

/// De qué aparato llegó el avance de un título.
@immutable
class HistoryOriginEntry {
  const HistoryOriginEntry({required this.device, required this.at});

  /// Nombre del aparato, como se llamaba al recibirlo.
  final String device;

  /// Cuándo se vio allí, en la hora de este aparato. Es la fecha con la que
  /// se guardó la fila: si la fila tiene otra, ya se ha visto aquí después.
  final DateTime at;
}

/// Recuerda de dónde vino lo último de «Seguir viendo»: «Desde Salón · hace
/// 5 min». Solo vale mientras la fila siga como llegó; en cuanto se ve algo
/// aquí, el avance ya es de este aparato.
///
/// Se consulta al pintar, sin esperas: lo guardado se lee una vez al
/// arrancar ([load]) y se mantiene en memoria.
abstract final class HistoryOrigin {
  static const _max = 200;

  static final _entries = <String, HistoryOriginEntry>{};
  static bool _loaded = false;

  /// Cambia cuando llega algo nuevo: quien pinta puede escucharlo.
  static final revision = ValueNotifier<int>(0);

  static String _key(String playlistId, String streamId) =>
      '$playlistId|$streamId';

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final raw = await driveSyncOrigins.read();
      if (raw.isEmpty) return;
      final j = jsonDecode(raw);
      if (j is! Map) return;
      j.forEach((key, value) {
        if (value is List &&
            value.length == 2 &&
            value[0] is String &&
            value[1] is int) {
          _entries.putIfAbsent(
            '$key',
            () => HistoryOriginEntry(
              device: value[0] as String,
              at: DateTime.fromMillisecondsSinceEpoch(value[1] as int),
            ),
          );
        }
      });
    } catch (_) {
      // Sin procedencia se pinta como siempre.
    }
  }

  /// Anota que el avance de estas filas llegó de otro aparato.
  static Future<void> record(
    Iterable<({String playlistId, String streamId, String device, DateTime at})>
        rows,
  ) async {
    await load();
    var changed = false;
    for (final r in rows) {
      if (r.device.isEmpty) continue;
      final key = _key(r.playlistId, r.streamId);
      // Al final: lo último recibido es lo último que se descarta.
      _entries.remove(key);
      _entries[key] = HistoryOriginEntry(device: r.device, at: r.at);
      changed = true;
    }
    if (!changed) return;
    while (_entries.length > _max) {
      _entries.remove(_entries.keys.first);
    }
    await _save();
    revision.value++;
  }

  /// Al desvincular la cuenta o apagar la función.
  static Future<void> clear() async {
    _loaded = true;
    _entries.clear();
    await driveSyncOrigins.remove();
    revision.value++;
  }

  static Future<void> _save() async {
    try {
      await driveSyncOrigins.write(jsonEncode({
        for (final e in _entries.entries)
          e.key: [e.value.device, e.value.at.millisecondsSinceEpoch],
      }));
    } catch (_) {
      // Se pierde la etiqueta al cerrar la app; el avance no.
    }
  }

  /// De dónde vino el avance de [row], o null si es de este aparato o ya se
  /// ha visto aquí después.
  static HistoryOriginEntry? of(WatchHistory row) {
    final e = _entries[_key(row.playlistId, row.streamId)];
    if (e == null) return null;
    // La base de datos guarda segundos.
    return e.at.difference(row.lastWatched).inSeconds.abs() <= 1 ? e : null;
  }

  @visibleForTesting
  static void debugReset() {
    _entries.clear();
    _loaded = false;
  }
}
