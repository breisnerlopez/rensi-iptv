import 'package:rensi_iptv/models/watch_history.dart';

/// Umbrales únicos de «empezado» y «visto» de toda la ficha (los mismos que el
/// carril «Seguir viendo», `resumableFrom`).
const int kStartedMinSeconds = 30;
const double kStartedMinFraction = 0.02;
const double kWatchedFraction = 0.95;

/// Con menos de esto por ver también está visto: en un episodio de doce minutos
/// el 95 % deja fuera unos créditos que nadie termina.
const int kWatchedRemainingSeconds = 60;

enum WatchStatus { none, inProgress, watched }

/// Lectura de una fila del historial en términos de la ficha.
class WatchState {
  const WatchState({
    required this.status,
    this.position = Duration.zero,
    this.total = Duration.zero,
    this.lastWatched,
  });

  static const none = WatchState(status: WatchStatus.none);

  factory WatchState.of(WatchHistory? h) {
    if (h == null) return none;
    return WatchState.at(
      h.watchDuration ?? Duration.zero,
      h.totalDuration ?? Duration.zero,
      lastWatched: h.lastWatched,
    );
  }

  factory WatchState.at(
    Duration position,
    Duration total, {
    DateTime? lastWatched,
  }) {
    final fraction = total.inMilliseconds <= 0
        ? 0.0
        : position.inMilliseconds / total.inMilliseconds;
    final WatchStatus status;
    if (total > Duration.zero &&
        (fraction >= kWatchedFraction ||
            // La mitad vista, para que un clip de un minuto no nazca visto.
            (fraction >= 0.5 &&
                (total - position).inSeconds < kWatchedRemainingSeconds))) {
      status = WatchStatus.watched;
    } else if (position.inSeconds >= kStartedMinSeconds ||
        fraction > kStartedMinFraction) {
      status = WatchStatus.inProgress;
    } else {
      status = WatchStatus.none;
    }
    return WatchState(
      status: status,
      position: position,
      total: total,
      lastWatched: lastWatched,
    );
  }

  final WatchStatus status;
  final Duration position;
  final Duration total;
  final DateTime? lastWatched;

  bool get isWatched => status == WatchStatus.watched;
  bool get isInProgress => status == WatchStatus.inProgress;

  /// Fracción vista 0–1; 0 si no se conoce la duración.
  double get fraction => total.inMilliseconds <= 0
      ? 0
      : (position.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);

  Duration? get remaining {
    if (total <= Duration.zero) return null;
    final left = total - position;
    return left.isNegative ? Duration.zero : left;
  }

  /// Se puede ofrecer «Reanudar».
  bool get canResume => isInProgress;

  /// Posición que se pasa al reproductor. Null = que reanude con su historial;
  /// cero = desde el principio (visto o apenas abierto).
  Duration? get startOverride => canResume ? null : Duration.zero;
}
