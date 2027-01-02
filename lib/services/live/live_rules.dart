import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/repositories/prefs/pref_key.dart';
import 'package:rensi_iptv/repositories/prefs/vivo_prefs.dart';
import 'package:rensi_iptv/services/epg/epg_channels.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/parental_service.dart';

enum LiveChannelOrder { provider, name, number }

enum LiveGroupOrder { provider, name }

/// Lo que el usuario ha decidido sobre los canales de UNA lista: ocultos,
/// bloqueados con PIN, orden y grupos fijados. Foto inmutable: se lee entera
/// con [load] y se cambia con los métodos estáticos, que avisan con
/// [changedEvent].
///
/// Vive en preferencias (viaja en la copia) y no en la base de datos: son unas
/// decenas de canales, y las filas de la base se borran y rehacen al sincronizar.
@immutable
class LiveRules {
  const LiveRules({
    this.hidden = const {},
    this.locked = const {},
    this.channelOrder = LiveChannelOrder.provider,
    this.groupOrder = LiveGroupOrder.provider,
    this.pinned = const [],
  });

  /// Claves de canal ([EpgChannels.keyOf]).
  final Set<String> hidden, locked;
  final LiveChannelOrder channelOrder;
  final LiveGroupOrder groupOrder;

  /// Categorías que van arriba, en el orden en que se fijaron.
  final List<String> pinned;

  static const String changedEvent = 'live_rules_changed';

  static String keyOf(ContentItem item) => EpgChannels.keyOf(item);

  bool isHidden(ContentItem item) =>
      hidden.isNotEmpty && hidden.contains(keyOf(item));

  /// Tiene candado, esté o no la sesión desbloqueada.
  bool isLocked(ContentItem item) =>
      locked.isNotEmpty && locked.contains(keyOf(item));

  /// Las [limit] primeras filas que se pueden enseñar FUERA de la app: ni
  /// ocultas ni con candado, esté o no la sesión desbloqueada. [fetch] lee las
  /// primeras `n`; se piden más mientras falten.
  static Future<List<T>> publishable<T>(String playlistId, int limit,
      Future<List<T>> Function(int n) fetch, String Function(T row) keyOf) async {
    final rules = await load(playlistId);
    final private = {...rules.hidden, ...rules.locked};
    for (var n = limit;; n *= 2) {
      final rows = await fetch(n);
      final shown = [
        for (final r in rows)
          if (!private.contains(keyOf(r))) r,
      ];
      if (shown.length >= limit || rows.length < n) {
        return shown.take(limit).toList();
      }
    }
  }

  /// Hay que pedir el PIN para verlo AHORA.
  bool asksPin(ContentItem item) =>
      isLocked(item) && !ParentalService.instance.isUnlocked;

  static Future<LiveRules> load(String playlistId) async {
    final order = _map(await liveListOrder.read())[playlistId];
    final o = order is Map ? order : const {};
    return LiveRules(
      hidden: _list(_map(await liveHiddenChannels.read())[playlistId]).toSet(),
      locked: _list(_map(await liveLockedChannels.read())[playlistId]).toSet(),
      channelOrder: LiveChannelOrder.values.asNameMap()[o['channels']] ??
          LiveChannelOrder.provider,
      groupOrder: LiveGroupOrder.values.asNameMap()[o['groups']] ??
          LiveGroupOrder.provider,
      pinned: _list(o['pinned']),
    );
  }

  static Future<void> setHidden(
          String playlistId, Iterable<String> keys, bool on) =>
      _mark(liveHiddenChannels, playlistId, keys, on);

  static Future<void> setLocked(
          String playlistId, Iterable<String> keys, bool on) =>
      _mark(liveLockedChannels, playlistId, keys, on);

  static Future<void> setChannelOrder(String playlistId, LiveChannelOrder v) =>
      _setOrder(playlistId, 'channels',
          v == LiveChannelOrder.provider ? null : v.name);

  static Future<void> setGroupOrder(String playlistId, LiveGroupOrder v) =>
      _setOrder(
          playlistId, 'groups', v == LiveGroupOrder.provider ? null : v.name);

  static Future<void> setPinned(
      String playlistId, String categoryId, bool on) async {
    final now = (await load(playlistId)).pinned;
    final next = [
      for (final id in now)
        if (id != categoryId) id,
      if (on) categoryId,
    ];
    await _setOrder(playlistId, 'pinned', next.isEmpty ? null : next);
  }

  /// ¿Puede verse [item] de [playlistId] sin preguntar nada más? Punto de
  /// enganche del control parental por canal: lo consultan todas las entradas
  /// al reproductor (ver `navigate_by_content_type.dart`).
  static Future<bool> asksPinFor(String? playlistId, ContentItem item) async {
    if (playlistId == null ||
        item.contentType != ContentType.liveStream ||
        ParentalService.instance.isUnlocked) {
      return false;
    }
    return asksPinForKey(playlistId, keyOf(item));
  }

  /// ¿Tiene candado ese canal, aunque la sesión esté desbloqueada ahora? Lo
  /// que se guarde de él (una grabación) hereda la protección.
  static Future<bool> hasLock(String? playlistId, ContentItem item) async =>
      playlistId != null &&
      item.contentType == ContentType.liveStream &&
      _list(_map(await liveLockedChannels.read())[playlistId])
          .contains(keyOf(item));

  static Future<bool> asksPinForKey(String playlistId, String key) async =>
      !ParentalService.instance.isUnlocked &&
      _list(_map(await liveLockedChannels.read())[playlistId]).contains(key);

  // --- Guardado -------------------------------------------------------------

  /// Las escrituras van de una en una: dos cambios seguidos no se pisan.
  static Future<void>? _tail;

  static Future<void> _update(PrefKey<String> pref, String playlistId,
      Object? Function(Object? now) change) {
    final previous = _tail;
    Future<void> run() async {
      await previous;
      final all = _map(await pref.read());
      final next = change(all[playlistId]);
      if (next == null) {
        all.remove(playlistId);
      } else {
        all[playlistId] = next;
      }
      await pref.write(jsonEncode(all));
      EventBus().emit(changedEvent, playlistId);
    }

    final done = run();
    late final Future<void> tail;
    tail = done.catchError((_) {}).whenComplete(() {
      if (identical(_tail, tail)) _tail = null;
    });
    _tail = tail;
    return done;
  }

  static Future<void> _mark(PrefKey<String> pref, String playlistId,
          Iterable<String> keys, bool on) =>
      _update(pref, playlistId, (now) {
        final set = _list(now).toSet();
        on ? set.addAll(keys) : set.removeAll(keys);
        return set.isEmpty ? null : set.toList();
      });

  static Future<void> _setOrder(
          String playlistId, String field, Object? value) =>
      _update(liveListOrder, playlistId, (now) {
        final next = <String, Object?>{
          if (now is Map)
            for (final e in now.entries) '${e.key}': e.value,
        };
        value == null ? next.remove(field) : next[field] = value;
        return next.isEmpty ? null : next;
      });

  static Map<String, Object?> _map(String json) {
    try {
      final decoded = jsonDecode(json);
      return decoded is Map
          ? {for (final e in decoded.entries) '${e.key}': e.value}
          : {};
    } catch (_) {
      return {}; // Un valor dañado no puede dejar En vivo sin canales.
    }
  }

  static List<String> _list(Object? raw) => [
        if (raw is List)
          for (final e in raw)
            if (e is String) e,
      ];
}
