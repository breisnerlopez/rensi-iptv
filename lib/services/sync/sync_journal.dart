import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:rensi_iptv/models/favorite.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/repositories/prefs/drive_prefs.dart';
import 'package:rensi_iptv/services/sync/sync_collections.dart';

/// Una baja hecha por el usuario. Sin [key], «se vació todo» [collection].
class SyncRemoval {
  const SyncRemoval(this.collection, this.key, this.at);

  final String collection;
  final String? key;

  /// Hora de este aparato (ms).
  final int at;

  String _encode() => jsonEncode([collection, key, at]);

  static SyncRemoval? _tryParse(String raw) {
    try {
      final j = jsonDecode(raw) as List;
      return SyncRemoval(j[0] as String, j[1] as String?, j[2] as int);
    } catch (_) {
      return null;
    }
  }
}

/// Diario de lo que el usuario BORRA, que es lo único que la sincronización
/// borra en sus otros aparatos. Que algo falte no cuenta: puede faltar porque
/// se restauró una copia, se recarga el catálogo o se quitó la fuente.
///
/// Se llama desde donde el usuario borra, antes de borrar. Con la
/// sincronización apagada no anota nada. Nunca lanza.
abstract final class SyncJournal {
  static const _max = 2000;
  static Future<void> _last = Future.value();

  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  /// La cola es de toda la app: en pruebas de pantalla, lo que quedó
  /// encolado en una no avanza en la siguiente.
  @visibleForTesting
  static void debugReset() => _last = Future.value();

  static Future<void> favoriteRemoved(Favorite f) => _add(
        FavoritesSync.collection,
        (sources) {
          final source = sources.keyOf(f.playlistId);
          return [if (source != null) FavoritesSync.keyOf(source, f)];
        },
      );

  static Future<void> historyRemoved(String playlistId, String streamId) =>
      historyRemovedAll(playlistId, [streamId]);

  /// Varios de una vez: los episodios de una serie, una sección entera.
  static Future<void> historyRemovedAll(
    String playlistId,
    Iterable<String> streamIds,
  ) =>
      _add(
        HistorySync.collection,
        (sources) async => [
          for (final id in streamIds)
            if (await HistorySync.keyOf(sources, playlistId, id) case final k?) k,
        ],
      );

  static Future<void> historyCleared() => _add(HistorySync.collection, null);

  static Future<void> wishlistRemoved(TmdbSearchResult item) =>
      _add(WishlistSync.collection, (_) => [WishlistSync.keyOf(item)]);

  /// Ejecuta [work] sin anotar: lo que borra la propia sincronización ya consta.
  static Future<T> silenced<T>(Future<T> Function() work) =>
      runZoned(work, zoneValues: {#rensiSyncApplying: true});

  static Future<void> _add(
    String collection,
    FutureOr<List<String>> Function(SyncSources)? keys,
  ) async {
    if (Zone.current[#rensiSyncApplying] == true) return;
    try {
      if (!await driveSyncEnabled.read()) return;
      final at = now().millisecondsSinceEpoch;
      final gone =
          keys == null ? const [null] : await keys(await SyncSources.load());
      if (gone.isEmpty) return;
      await _locked(() async {
        final all = [...await driveSyncJournal.read()];
        for (final k in gone) {
          all.add(SyncRemoval(collection, k, at)._encode());
        }
        await driveSyncJournal.write(
            all.length > _max ? all.sublist(all.length - _max) : all);
      });
    } catch (_) {
      // Sin anotar, la baja se queda en este aparato: el fallo inofensivo.
    }
  }

  static Future<List<SyncRemoval>> read() => _locked(() async => [
        for (final raw in await driveSyncJournal.read())
          if (SyncRemoval._tryParse(raw) case final r?) r,
      ]);

  /// Quita las que ya se sincronizaron; las anotadas mientras tanto se quedan.
  static Future<void> forget(List<SyncRemoval> done) => _locked(() async {
        final drop = {for (final r in done) r._encode()};
        final all = await driveSyncJournal.read();
        await driveSyncJournal
            .write([for (final r in all) if (!drop.contains(r)) r]);
      });

  static Future<T> _locked<T>(Future<T> Function() work) {
    final run = _last.then((_) => work());
    _last = run.then<void>((_) {}, onError: (_) {});
    return run;
  }
}
