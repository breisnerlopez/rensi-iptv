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

  /// Quita el «viendo ahora» de algo que deja de contarse a medias. Si no hay
  /// red no se guarda para después.
  Future<void> scrobbleLeave(TraktRef ref, double progress);
}

class _Session {
  _Session(this.item);
  final PlaybackItem item;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;

  /// Hasta dónde se llegó REPRODUCIENDO: un salto, o el motor diciendo «fin»
  /// porque el servidor cortó, no la mueven.
  Duration played = Duration.zero;
  Duration effective = Duration.zero;
  (Duration, DateTime)? last;
  Future<TraktRef?>? ref;
  bool playingSent = false;

  /// Por dónde iba cuando se dijo «empieza».
  double told = 0;
  bool everStarted = false;

  /// Posición de la última pausa enviada, para no repetirla al salir.
  Duration? pausedAtPosition;

  double _of(Duration d) => duration.inMilliseconds <= 0
      ? 0
      : (d.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);
  double get fraction => _of(position);
  double get playedFraction => _of(played);
}

/// Convierte la reproducción en avisos a Trakt:
///
/// - «empieza» a los 10 s de reproducción EFECTIVA (saltar no cuenta);
/// - «pausa» tras más de 30 s en pausa, o al salir por debajo del 95 %;
/// - «visto» al salir o terminar habiendo REPRODUCIDO hasta el 95 % o más. Un
///   «fin» antes de eso es un corte del servidor y se guarda como pausa.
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

  /// Margen para dar por bueno el «fin» de un título corto.
  static const _endMargin = Duration(seconds: 15);

  final TraktScrobbleSink _sink;
  late final StreamSubscription<PlaybackEvent> _sub;
  _Session? _s;
  Timer? _pauseTimer;
  Future<void> _chain = Future.value();

  /// Se completa cuando no queda ningún aviso por entregar.
  Future<void> get idle => _chain;

  /// Lo que se está viendo deja de contarse (se apaga el envío, se desvincula):
  /// si Trakt lo tiene como «viendo ahora», se le dice que ya no. Hay que
  /// llamarlo ANTES de cerrar la compuerta. Termina cuando ha salido.
  ///
  /// [private]: pasó a incógnito; no se cuenta nada que Trakt no supiera ya.
  Future<void> leave({bool private = false}) {
    _pauseTimer?.cancel();
    final s = _s;
    if (s != null && s.playingSent) {
      s.playingSent = false;
      s.pausedAtPosition = s.position;
      var p = private ? s.told : s.fraction;
      if (p >= kTraktWatchedFraction) p = s.playedFraction;
      // Trakt rechaza menos del 1 %; y esto nunca es darlo por visto.
      p = p.clamp(0.01, kTraktWatchedFraction - 0.01);
      _run(s, (ref) => _sink.scrobbleLeave(ref, p * 100));
    }
    return _chain;
  }

  void _on(PlaybackEvent e) {
    if (e.item.private) {
      // Ni siquiera lo que ya se llevaba visto; solo se retira el aviso.
      if (_s?.item == e.item) {
        leave(private: true);
        _s = null;
      } else {
        _finish(e.at);
      }
      return;
    }
    if (e.summary) return _summary(e);
    if (e.type == PlaybackEventType.started || _s?.item != e.item) {
      if (e.type == PlaybackEventType.stopped ||
          e.type == PlaybackEventType.completed) {
        return;
      }
      _finish(e.at);
      if (e.item.type == ContentType.liveStream) return;
      _s = _Session(e.item);
      if (e.type == PlaybackEventType.started) return;
    }
    final s = _s!;
    // El «fin» no trae una posición fiable: vale la última reproducida.
    if (e.duration > Duration.zero &&
        e.type != PlaybackEventType.completed) {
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
        s.position = s.played;
        _finish(e.at, ended: s.duration - s.played <= _endMargin);
      case PlaybackEventType.stopped:
        _finish(e.at);
    }
  }

  (PlaybackItem, DateTime)? _lastSummary;

  void _summary(PlaybackEvent e) {
    final live = _s?.item == e.item ? _s : null;
    if (live != null) {
      _pauseTimer?.cancel();
      _s = null;
    }
    // Una TV antigua solo dice «terminó», y el teléfono lo cuenta con la
    // posición puesta al final: si se venía siguiendo, vale lo que se siguió.
    final forced = live != null &&
        e.type == PlaybackEventType.completed &&
        e.position >= e.duration;
    final reached = forced ? live.played : e.position;
    // El mismo final puede llegar dos veces: por el canal y al reconectar.
    final last = _lastSummary;
    if (last != null &&
        last.$1 == e.item &&
        last.$2.difference(e.at).abs() < const Duration(minutes: 2)) {
      return;
    }
    _lastSummary = (e.item, e.at);
    final s = _Session(e.item)
      ..position = reached
      ..played = reached
      ..duration = e.duration
      ..everStarted = true;
    // Sin tocar lo que se esté viendo ahora.
    _close(s, e.at, ended: forced && e.duration - reached <= _endMargin);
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
    s.played = s.position;
    // En pausa puede llegar algún aviso rezagado sin avance: no la anula.
    _pauseTimer?.cancel();
    s.effective += moved < wall ? moved : wall;
    if (s.playingSent || s.effective < startAfter) return;
    s.playingSent = true;
    s.everStarted = true;
    s.pausedAtPosition = null;
    final p = s.told = s.fraction;
    _run(s, (ref) => _sink.scrobbleStart(ref, p * 100));
  }

  void _pause(_Session s, DateTime at) {
    if (!s.playingSent || s.playedFraction >= kTraktWatchedFraction) return;
    s.playingSent = false;
    s.pausedAtPosition = s.position;
    final p = s.fraction;
    // Trakt rechaza menos del 1 %.
    if (p >= 0.01) _run(s, (ref) => _sink.scrobblePause(ref, p * 100, at));
  }

  void _finish(DateTime at, {bool ended = false}) {
    _pauseTimer?.cancel();
    final s = _s;
    _s = null;
    if (s != null) _close(s, at, ended: ended);
  }

  void _close(_Session s, DateTime at, {bool ended = false}) {
    if (!s.everStarted || s.duration <= Duration.zero) return;
    final watched = ended || s.playedFraction >= kTraktWatchedFraction;
    var p = s.fraction;
    if (watched) {
      final seen = p < kTraktWatchedFraction ? kTraktWatchedFraction : p;
      _run(s, (ref) => _sink.scrobbleWatched(ref, seen * 100, at));
      return;
    }
    // Saltó al final sin verlo: vale por dónde iba.
    if (p >= kTraktWatchedFraction) p = s.playedFraction;
    if (p >= 0.01 && s.pausedAtPosition != s.position) {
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
