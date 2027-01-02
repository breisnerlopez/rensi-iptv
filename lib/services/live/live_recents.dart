import 'dart:convert';

import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/repositories/prefs/vivo_prefs.dart';
import 'package:rensi_iptv/services/epg/epg_channels.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/player_state.dart';

/// Canales vistos de verdad: entra el que se ve [dwell] seguidos, no los que se
/// cruzan haciendo zapping (el historial del reproductor sí apunta esos).
///
/// Se guardan por clave estable, no por id: en M3U el id cambia con cada
/// recarga de la lista y «Recientes» se quedaba vacío.
abstract final class LiveRecents {
  static const Duration dwell = Duration(seconds: 10);
  static const String changedEvent = 'live_recents_changed';
  static const int _perPlaylist = 50, _total = 200;

  static Future<void>? _tail;

  /// Claves de canal, de la más reciente a la más antigua; null si en esa lista
  /// nunca se ha guardado ninguna (se usa entonces el historial). Vaciarla no la
  /// vuelve a dejar sin estrenar: queda una marca, su entrada con clave vacía.
  static Future<List<String>?> read(String playlistId) async {
    final mine = [
      for (final (p, k) in _decode(await liveRecentChannels.read()))
        if (p == playlistId) k,
    ];
    return mine.isEmpty
        ? null
        : mine
            .where((k) => k.isNotEmpty)
            .take(await liveRecentsCount.read())
            .toList();
  }

  /// `(lista, clave)` de todas las listas, por orden.
  static Future<List<(String, String)>> readAll() async => [
        for (final e in _decode(await liveRecentChannels.read()))
          if (e.$2.isNotEmpty) e,
      ];

  /// El canal anterior al que se está viendo ([current]), también de la sesión
  /// pasada. Null si no hay otro.
  static Future<String?> previous(String playlistId, {String? current}) async =>
      (await read(playlistId))?.where((k) => k != current).firstOrNull;

  /// Último canal visto en este aparato, `(lista, clave)`; sin él, el primero de
  /// los recientes.
  static Future<(String, String)?> last() async {
    final own = _decode('[${await liveLastChannel.read()}]').firstOrNull;
    return own ?? (await readAll()).firstOrNull;
  }

  /// En incógnito no se apunta nada, lo pida quien lo pida: de aquí salen
  /// «Recientes» y los canales que Rensi publica en el Inicio de la TV.
  static Future<void> add(String playlistId, ContentItem item) async {
    if (PlayerState.incognito.value) return;
    final entry = (playlistId, EpgChannels.keyOf(item));
    await liveLastChannel.write(jsonEncode([entry.$1, entry.$2]));
    await _update((all) {
          var mine = 0;
          return [
            entry,
            for (final e in all)
              if (e != entry && (e.$1 != playlistId || ++mine < _perPlaylist))
                e,
          ].take(_total).toList();
        });
  }

  static Future<void> remove(String playlistId, String key) async {
    if (await last() == (playlistId, key)) await liveLastChannel.write('[]');
    await _update((all) => [
            for (final e in all)
              if (e != (playlistId, key)) e,
          ]);
  }

  /// «Borrar historial» los borra también.
  static Future<void> clear() async {
    await liveLastChannel.write('[]');
    await _update((_) => const []);
  }

  static Future<void> _update(
      List<(String, String)> Function(List<(String, String)> all) change) {
    final previous = _tail;
    Future<void> run() async {
      await previous;
      final before = _decode(await liveRecentChannels.read());
      final all = change([
        for (final e in before)
          if (e.$2.isNotEmpty) e,
      ]);
      final emptied = {for (final (p, _) in before) p}
          .difference({for (final (p, _) in all) p});
      await liveRecentChannels.write(jsonEncode([
        for (final (p, k) in all) [p, k],
        for (final p in emptied) [p, ''],
      ]));
      EventBus().emit(changedEvent, null);
    }

    final done = run();
    late final Future<void> tail;
    tail = done.catchError((_) {}).whenComplete(() {
      if (identical(_tail, tail)) _tail = null;
    });
    _tail = tail;
    return done;
  }

  static List<(String, String)> _decode(String json) {
    try {
      return [
        for (final e in jsonDecode(json) as List)
          if (e is List && e.length == 2 && e[0] is String && e[1] is String)
            (e[0] as String, e[1] as String),
      ];
    } catch (_) {
      return const [];
    }
  }
}
