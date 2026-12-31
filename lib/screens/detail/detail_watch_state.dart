import 'package:rensi_iptv/models/watch_history.dart';

/// Umbrales únicos de «empezado» y «visto» de toda la ficha (los mismos que el
/// carril «Seguir viendo», `resumableFrom`).
const int kStartedMinSeconds = 30;
const double kStartedMinFraction = 0.02;
const double kWatchedFraction = 0.95;

/// Con menos de esto por ver, reanudar no tiene sentido: se empieza de cero.
const int kResumeMinRemainingSeconds = 60;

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
    final position = h.watchDuration ?? Duration.zero;
    final total = h.totalDuration ?? Duration.zero;
    final fraction = total.inMilliseconds <= 0
        ? 0.0
        : position.inMilliseconds / total.inMilliseconds;
    final WatchStatus status;
    if (total > Duration.zero && fraction >= kWatchedFraction) {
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
      lastWatched: h.lastWatched,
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

  /// Se puede ofrecer «Reanudar»: empezado, sin terminar y con algo por ver.
  bool get canResume {
    if (!isInProgress) return false;
    final left = remaining;
    return left == null || left.inSeconds >= kResumeMinRemainingSeconds;
  }

  /// Posición que se pasa al reproductor. Null = que reanude con su historial;
  /// cero = desde el principio (visto, casi terminado o apenas abierto).
  Duration? get startOverride => canResume ? null : Duration.zero;
}
