import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Lo que se vio en una sesión que pasó a incógnito A MITAD: el reproductor
/// deja de guardar desde ese momento, pero la fila de historial de antes
/// sigue ahí. Aquí se apunta hasta cuándo esa fila no se comparte.
///
/// Se guarda qué fila (lista e identificador del proveedor) y hasta cuándo.
/// Eso sí dice algo que el historial no decía: que ese título se vio, en
/// parte, en incógnito. Por eso no sale del aparato salvo junto al propio
/// historial y hacia aparatos míos: en la copia de seguridad. Al otro extremo
/// del casting esas filas no se le cuentan ([CastPrivacy.shareable]). Nunca
/// va al servicio de grupos.
///
/// En la sincronización entre mis aparatos viaja como marca de su fila
/// (`GroupPrivateSync`), aparte del historial y sin tocar su fecha.
abstract final class GroupPrivateSessions {
  static const prefKey = 'grupos_privado';

  /// De sobra para un historial: lo más antiguo se olvida primero.
  static const max = 300;

  static String idOf(String playlistId, String streamId) =>
      '$playlistId|$streamId';

  /// `lista|título` → hasta qué momento (ms) lo visto es privado.
  static Future<Map<String, int>> read() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(prefKey);
      final json = raw == null ? null : jsonDecode(raw);
      return {
        if (json is Map)
          for (final e in json.entries)
            if (e.value is int) '${e.key}': e.value as int,
      };
    } catch (_) {
      return const {};
    }
  }

  static Future<void> _write(Map<String, int> marks) async {
    final prefs = await SharedPreferences.getInstance();
    if (marks.isEmpty) {
      await prefs.remove(prefKey);
      return;
    }
    var entries = marks.entries.toList();
    if (entries.length > max) {
      entries.sort((a, b) => a.value.compareTo(b.value));
      entries = entries.sublist(entries.length - max);
    }
    await prefs.setString(prefKey, jsonEncode(Map.fromEntries(entries)));
  }

  /// Una marca nueva o ampliada en ESTE aparato: quien la lleva a mis otros
  /// aparatos (`GroupPrivateSync`) sube entonces.
  static void Function()? onChanged;

  /// Lo guardado de este título hasta [at] no se comparte. Con [notify]
  /// falso no avisa: es una marca que acaba de llegar de otro aparato.
  static Future<void> mark(String playlistId, String streamId, DateTime at,
      {bool notify = true}) async {
    final marks = {...await read()};
    final id = idOf(playlistId, streamId);
    final ms = at.millisecondsSinceEpoch;
    if ((marks[id] ?? 0) >= ms) return;
    marks[id] = ms;
    await _write(marks);
    if (notify) onChanged?.call();
  }

  /// Olvida las marcas que ya no tapan nada: la fila se borró, o se volvió a
  /// ver a la vista después.
  static Future<void> forget(Iterable<String> ids) async {
    final gone = ids.toSet();
    if (gone.isEmpty) return;
    final marks = await read();
    if (!marks.keys.any(gone.contains)) return;
    await _write({
      for (final e in marks.entries)
        if (!gone.contains(e.key)) e.key: e.value,
    });
  }
}

/// Vigila el reproductor sin tocarlo: si se pasa a incógnito con un título
/// abierto, ese título deja de compartirse desde ese momento y hasta que se
/// cierre, aunque el incógnito se quite antes (lo mismo que hace Trakt).
///
/// Lo que ya se había subido de ese título se retira en la siguiente puesta
/// al día: los demás dejan de verlo. Si más adelante se vuelve a ver a la
/// vista, se comparte otra vez como cualquier otro.
class GroupPrivateWatch {
  GroupPrivateWatch({
    required String? Function() playlist,
    this.onMarked,
    bool Function()? isPlaying,
    DateTime Function()? now,
    this.tick = const Duration(seconds: 5),
  })  : _playlist = playlist,
        _isPlaying = isPlaying ?? (() => PlayerState.isPlayerActive),
        _now = now ?? DateTime.now;

  final String? Function() _playlist;
  final bool Function() _isPlaying;
  final DateTime Function() _now;

  /// Cada cuánto se mira si el reproductor se cerró (no hay otro aviso).
  final Duration tick;

  /// Se apuntó algo: hay que retirar lo ya subido.
  final VoidCallback? onMarked;

  final _subs = <StreamSubscription<dynamic>>[];
  ({String playlist, String stream})? _item, _private;
  Timer? _ticker;
  bool _closing = false;
  Future<void> _last = Future.value();

  /// Termina cuando lo último apuntado está guardado.
  @visibleForTesting
  Future<void> get settled => _last;

  bool get isPrivate => _private != null;

  void start() {
    if (_subs.isNotEmpty) return;
    final bus = EventBus();
    _subs
      ..add(bus.on<ContentItem>('player_content_item').listen(_onItem))
      ..add(bus.on<dynamic>('history_changed').listen((_) => _mark()));
    PlayerState.incognito.addListener(_onIncognito);
  }

  void stop() {
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    _subs.clear();
    PlayerState.incognito.removeListener(_onIncognito);
    _end();
    _item = null;
  }

  void _onItem(ContentItem c) {
    final playlist = _playlist();
    final next = playlist == null
        ? null
        // Misma clave que usa el reproductor al guardar el historial.
        : (playlist: playlist, stream: c.m3uItem?.id ?? c.id);
    if (_private != null && next != _private) {
      _mark();
      _end();
    }
    _item = next;
    // Ya en incógnito al abrirlo: el reproductor no guarda nada de él.
  }

  void _onIncognito() {
    final item = _item;
    if (!PlayerState.incognito.value || item == null || !_isPlaying()) return;
    _private = item;
    _closing = false;
    _mark();
    _ticker ??= Timer.periodic(tick, (_) => _onTick());
  }

  void _onTick() {
    if (_private == null) return _end();
    if (_isPlaying()) {
      _closing = false;
      return;
    }
    // El último guardado del reproductor puede llegar justo tras cerrarse:
    // se espera una vuelta más antes de dar la sesión por terminada.
    _mark();
    if (_closing) _end();
    _closing = true;
  }

  void _end() {
    _ticker?.cancel();
    _ticker = null;
    _private = null;
    _closing = false;
  }

  void _mark() {
    final item = _private;
    if (item == null) return;
    final at = _now();
    _last = _last.then((_) async {
      try {
        await GroupPrivateSessions.mark(item.playlist, item.stream, at);
        onMarked?.call();
      } catch (e) {
        debugPrint('grupos: sesión privada sin apuntar (${e.runtimeType})');
      }
    });
  }
}
