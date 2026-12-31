import 'dart:async';

import 'package:rensi_iptv/models/content_type.dart';

import 'playback_events.dart';
import 'trakt_models.dart';

/// Destino de los avisos de reproducción.
abstract class TraktScrobbleSink {
  /// null = no se registra (sin identificar, desconectado, desactivado).
  Future<TraktRef?> identify(PlaybackItem item);
  Future<void> scrobbleStart(TraktRef ref, double progress);
  Future<void> scrobblePause(TraktRef ref, double progress, DateTime at);
  Future<void> scrobbleWatched(TraktRef ref, double progress, DateTime at);
}

class _Session {
  _Session(this.item);
  final PlaybackItem item;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  Duration effective = Duration.zero;
  (Duration, DateTime)? last;
  Future<TraktRef?>? ref;
  bool playingSent = false;
  bool everStarted = false;

  /// Posición de la última pausa enviada, para no repetirla al salir.
  Duration? pausedAtPosition;

  double get fraction => duration.inMilliseconds <= 0
      ? 0
      : (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);
}

/// Convierte la reproducción en avisos a Trakt:
///
/// - «empieza» a los 10 s de reproducción EFECTIVA (saltar no cuenta);
/// - «pausa» tras más de 30 s en pausa, o al salir por debajo del 95 %;
/// - «visto» al salir o terminar con el 95 % o más.
///
/// Nunca directo, incógnito ni títulos sin identificar.
class TraktScrobbler {
  TraktScrobbler({
    required PlaybackEvents events,
    required TraktScrobbleSink sink,
  }) : _sink = sink {
    _sub = events.events.listen(_on);
  }

  static const startAfter = Duration(seconds: 10);
  static const pauseAfter = Duration(seconds: 30);

  final TraktScrobbleSink _sink;
  late final StreamSubscription<PlaybackEvent> _sub;
  _Session? _s;
  Timer? _pauseTimer;
  Future<void> _chain = Future.value();

  /// Se completa cuando no queda ningún aviso por entregar.
  Future<void> get idle => _chain;

  void _on(PlaybackEvent e) {
    if (e.type == PlaybackEventType.started || _s?.item != e.item) {
      if (e.type == PlaybackEventType.stopped ||
          e.type == PlaybackEventType.completed) {
        return;
      }
      _finish(e.at);
      if (e.item.type == ContentType.liveStream || e.item.private) return;
      _s = _Session(e.item);
      if (e.type == PlaybackEventType.started) return;
    }
    final s = _s!;
    if (e.duration > Duration.zero) {
      s.position = e.position;
      s.duration = e.duration;
    }
    switch (e.type) {
      case PlaybackEventType.started:
        break;
      case PlaybackEventType.progress:
        _progress(s, e.at);
      case PlaybackEventType.paused:
        s.last = null;
        _pauseTimer?.cancel();
        _pauseTimer = Timer(pauseAfter, () => _pause(s, e.at));
      case PlaybackEventType.completed:
        s.position = s.duration;
        s.everStarted = true;
        _finish(e.at);
      case PlaybackEventType.stopped:
        _finish(e.at);
    }
  }

  void _progress(_Session s, DateTime at) {
    final last = s.last;
    s.last = (s.position, at);
    if (last == null) return;
    final moved = s.position - last.$1;
    final wall = at.difference(last.$2);
    // Avance creíble: hacia delante y a no más de 4× (más un margen). Un salto
    // con el mando no es ver la película.
    if (moved <= Duration.zero ||
        moved > wall * 4 + const Duration(seconds: 2)) {
      return;
    }
    // En pausa puede llegar algún aviso rezagado sin avance: no la anula.
    _pauseTimer?.cancel();
    s.effective += moved < wall ? moved : wall;
    if (s.playingSent || s.effective < startAfter) return;
    s.playingSent = true;
    s.everStarted = true;
    s.pausedAtPosition = null;
    final p = s.fraction;
    _run(s, (ref) => _sink.scrobbleStart(ref, p * 100));
  }

  void _pause(_Session s, DateTime at) {
    if (!s.playingSent || s.fraction >= kTraktWatchedFraction) return;
    s.playingSent = false;
    s.pausedAtPosition = s.position;
    final p = s.fraction;
    // Trakt rechaza menos del 1 %.
    if (p >= 0.01) _run(s, (ref) => _sink.scrobblePause(ref, p * 100, at));
  }

  void _finish(DateTime at) {
    _pauseTimer?.cancel();
    final s = _s;
    _s = null;
    if (s == null || !s.everStarted || s.duration <= Duration.zero) return;
    final p = s.fraction;
    if (p >= kTraktWatchedFraction) {
      _run(s, (ref) => _sink.scrobbleWatched(ref, p * 100, at));
    } else if (p >= 0.01 && s.pausedAtPosition != s.position) {
      _run(s, (ref) => _sink.scrobblePause(ref, p * 100, at));
    }
  }

  void _run(_Session s, Future<void> Function(TraktRef) send) {
    // En serie: un «pausa» no puede adelantar a su «empieza».
    _chain = _chain.then((_) async {
      final ref = await (s.ref ??= _sink.identify(s.item));
      if (ref != null) await send(ref);
    }).catchError((_) {});
  }

  void dispose() {
    _pauseTimer?.cancel();
    _sub.cancel();
  }
}
