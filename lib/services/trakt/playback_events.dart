import 'dart:async';

import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';

import 'trakt_clock.dart';

/// Lo que se está reproduciendo, en los mismos términos que el historial.
class PlaybackItem {
  const PlaybackItem({
    required this.playlistId,
    required this.streamId,
    required this.type,
    this.title = '',
    this.private = false,
  });
  final String playlistId;
  final String streamId;
  final ContentType type;
  final String title;

  /// Incógnito o diferido (catch-up): no se registra en ninguna parte.
  final bool private;

  @override
  bool operator ==(Object other) =>
      other is PlaybackItem &&
      other.playlistId == playlistId &&
      other.streamId == streamId &&
      other.type == type;

  @override
  int get hashCode => Object.hash(playlistId, streamId, type);
}

enum PlaybackEventType {
  /// Se abre un título (también al pasar al siguiente episodio).
  started,
  progress,
  paused,

  /// Llegó al final por sí solo.
  completed,

  /// Se cerró el reproductor o se cambió de título.
  stopped,
}

class PlaybackEvent {
  const PlaybackEvent(
    this.type,
    this.item, {
    this.position = Duration.zero,
    this.duration = Duration.zero,
    required this.at,
    this.summary = false,
  });
  final PlaybackEventType type;
  final PlaybackItem item;
  final Duration position;
  final Duration duration;
  final DateTime at;

  /// Fin contado por otro aparato: su posición es la buena aunque aquí no se
  /// siguiera la reproducción, y [at] puede ser de hace rato.
  final bool summary;
}

/// Contrato mínimo que Trakt necesita del reproductor. Cuando exista
/// `PlaybackSession` (plan §5.1) basta con que lo implemente.
abstract class PlaybackEvents {
  Stream<PlaybackEvent> get events;
  void dispose();
}

/// Implementación sobre lo que el reproductor ya anuncia, sin tocarlo:
///
/// - `player_content_item`: qué se abre, en TV y en móvil.
/// - `cast_player_position` / `cast_player_playing` / `cast_player_completed`:
///   posición y pausa exactas, pero hoy solo se emiten en TV.
/// - `history_changed`: en móvil, la posición se lee de la fila de historial
///   que el reproductor guarda cada ~20 s y al salir.
/// - `PlayerState.isPlayerActive`: única señal de que se cerró.
class LegacyPlaybackEvents implements PlaybackEvents {
  LegacyPlaybackEvents({
    WatchHistoryService? history,
    DateTime Function()? now,
    this.elapsed = monotonic,
    this.tick = const Duration(seconds: 5),
  })  : _history = history ?? WatchHistoryService(),
        _now = now ?? DateTime.now {
    final bus = EventBus();
    _subs = [
      bus.on<ContentItem>('player_content_item').listen(_onItem),
      bus.on<Map<String, dynamic>>('cast_player_position').listen((e) {
        final pos = e['pos'], dur = e['dur'];
        if (pos is int && dur is int) _onPosition(pos, dur);
      }),
      bus.on<bool>('cast_player_playing').listen(_onPlaying),
      bus.on<dynamic>('cast_player_completed').listen((_) => _onCompleted()),
      bus.on<dynamic>('history_changed').listen((_) => _fromHistory()),
    ];
    PlayerState.incognito.addListener(_onIncognito);
  }

  final WatchHistoryService _history;
  final DateTime Function() _now;
  final Elapsed elapsed;
  final Duration tick;
  final _out = StreamController<PlaybackEvent>.broadcast();
  late final List<StreamSubscription<dynamic>> _subs;

  /// Sin noticias del historial durante este tiempo, en móvil está en pausa.
  static const _silence = Duration(seconds: 50);

  Timer? _ticker;
  PlaybackItem? _item;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Duration? _lastProgress;
  Duration? _lastEmit;
  bool _live = false;
  bool _paused = false;

  @override
  Stream<PlaybackEvent> get events => _out.stream;

  void _emit(PlaybackEventType type) {
    final item = _item;
    if (item == null || _out.isClosed) return;
    _out.add(PlaybackEvent(
      type,
      item,
      position: _position,
      duration: _duration,
      at: _now(),
    ));
  }

  void _onItem(ContentItem c) {
    final playlist = AppState.currentPlaylist;
    final next = playlist == null
        ? null
        : PlaybackItem(
            playlistId: playlist.id,
            // Misma clave que usa el reproductor al guardar el historial.
            streamId: c.m3uItem?.id ?? c.id,
            type: c.contentType,
            title: c.name,
            private: c.isCatchup || PlayerState.incognito.value,
          );
    if (next == _item) return;
    _close();
    _item = next;
    if (next == null) return;
    _emit(PlaybackEventType.started);
    _ticker = Timer.periodic(tick, (_) => _onTick());
  }

  /// Al pasar a incógnito a mitad de un título, ese título entero deja de
  /// contar, aunque después se quite.
  void _onIncognito() {
    final item = _item;
    if (item == null || item.private || !PlayerState.incognito.value) return;
    _item = PlaybackItem(
      playlistId: item.playlistId,
      streamId: item.streamId,
      type: item.type,
      title: item.title,
      private: true,
    );
    _emit(PlaybackEventType.progress);
  }

  void _close() {
    _emit(PlaybackEventType.stopped);
    _ticker?.cancel();
    _ticker = null;
    _item = null;
    _position = _duration = Duration.zero;
    _lastProgress = _lastEmit = null;
    _live = _paused = false;
  }

  void _onPosition(int posMs, int durMs) {
    if (_item == null || posMs <= 0 || durMs <= 0) return;
    _live = true;
    _position = Duration(milliseconds: posMs);
    _duration = Duration(milliseconds: durMs);
    final now = elapsed();
    _lastProgress = now;
    // El reproductor avisa varias veces por segundo; aquí basta una.
    if (_lastEmit != null &&
        now - _lastEmit! < const Duration(seconds: 1)) {
      return;
    }
    _lastEmit = now;
    _emit(PlaybackEventType.progress);
  }

  void _onPlaying(bool playing) {
    if (_item == null) return;
    if (!playing && !_paused) {
      _paused = true;
      _emit(PlaybackEventType.paused);
    } else if (playing) {
      _paused = false;
    }
  }

  void _onCompleted() {
    if (_item == null) return;
    _emit(PlaybackEventType.completed);
  }

  Future<void> _fromHistory() async {
    final item = _item;
    if (item == null || _live || item.type == ContentType.liveStream) return;
    final row = await _history.getWatchHistory(item.playlistId, item.streamId);
    // Pudo cambiar de título mientras se leía.
    if (_item != item || row == null) return;
    final pos = row.watchDuration, total = row.totalDuration;
    if (pos == null || total == null || pos == _position) return;
    if (_now().difference(row.lastWatched) > _silence) return; // fila antigua
    _position = pos;
    _duration = total;
    _lastProgress = elapsed();
    _paused = false;
    _emit(PlaybackEventType.progress);
  }

  Future<void> _onTick() async {
    final item = _item;
    if (item == null) return;
    if (!PlayerState.isPlayerActive) {
      // El reproductor guarda la última posición al desmontarse.
      if (!_live) await _fromHistory();
      if (_item == item) _close();
      return;
    }
    final last = _lastProgress;
    if (!_live &&
        !_paused &&
        last != null &&
        elapsed() - last > _silence) {
      _paused = true;
      _emit(PlaybackEventType.paused);
    }
  }

  @override
  void dispose() {
    PlayerState.incognito.removeListener(_onIncognito);
    _close();
    for (final s in _subs) {
      s.cancel();
    }
    _out.close();
  }
}
