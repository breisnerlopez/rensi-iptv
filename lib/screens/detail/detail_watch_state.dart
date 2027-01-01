import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/utils/resume_position.dart';

/// Umbrales de «empezado» de toda la ficha (los mismos que el
/// carril «Seguir viendo», `resumableFrom`).
const int kStartedMinSeconds = 30;
const double kStartedMinFraction = 0.02;

enum WatchStatus { none, inProgress, watched }

/// Lectura de una fila del historial en términos de la ficha.
class WatchState {
  const WatchState({
    required this.status,
    this.position = Duration.zero,
    this.total = Duration.zero,
    this.lastWatched,
    this.rewatching = false,
  });

  static const none = WatchState(status: WatchStatus.none);

  factory WatchState.of(WatchHistory? h) {
    if (h == null) return none;
    return WatchState.at(
      h.watchDuration ?? Duration.zero,
      h.totalDuration ?? Duration.zero,
      lastWatched: h.lastWatched,
      seen: h.watchedAt != null,
      rewatching: h.watchedAt != null && h.isStarted && !h.isFinished,
    );
  }

  factory WatchState.at(
    Duration position,
    Duration total, {
    DateTime? lastWatched,
    bool seen = false,
    bool rewatching = false,
  }) {
    final fraction = total.inMilliseconds <= 0
        ? 0.0
        : position.inMilliseconds / total.inMilliseconds;
    final WatchStatus status;
    final done = isFinished(position.inMilliseconds, total.inMilliseconds);
    if (seen || done) {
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
      rewatching: rewatching,
    );
  }

  final WatchStatus status;
  final Duration position;
  final Duration total;
  final DateTime? lastWatched;

  /// Ya visto y a medias otra vez: sigue visto y se puede reanudar.
  final bool rewatching;

  bool get isWatched => status == WatchStatus.watched;
  bool get isInProgress => status == WatchStatus.inProgress;

  /// Fracción vista 0–1; 0 si no se conoce la duración.
  double get fraction => total.inMilliseconds <= 0
      ? 0
      : (position.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);

  /// Lo que queda por ver. Null si no se sabe: sin duración, o con la posición
  /// en el final o más allá (duración mal medida); no se rotula «quedan 0 min».
  Duration? get remaining {
    if (total <= Duration.zero) return null;
    final left = total - position;
    return left <= Duration.zero ? null : left;
  }

  /// Se puede ofrecer «Reanudar».
  bool get canResume => isInProgress || rewatching;

  /// Posición que se pasa al reproductor. Null = que reanude con su historial;
  /// cero = desde el principio (visto o apenas abierto).
  Duration? get startOverride => canResume ? null : Duration.zero;
}
