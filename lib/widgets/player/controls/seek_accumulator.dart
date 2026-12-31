// Salto acumulado con aceleración (lógica pura, sin temporizadores).

/// Suma pulsaciones de IZQUIERDA/DERECHA sobre un destino que aún no se ha
/// aplicado. El paso crece 10 → 30 → 60 s al mantener la tecla (un nivel cada
/// 750 ms) o al repetir pulsaciones rápidas (un nivel cada 6).
class SeekAccumulator {
  static const Duration defaultStep = Duration(seconds: 10);

  /// Cuántas veces el paso base se salta en cada nivel.
  static const List<int> levels = [1, 3, 6];
  static const Duration _escalateEvery = Duration(milliseconds: 750);
  static const int _tapsPerLevel = 6;

  /// Con la tecla mantenida el sistema repite ~20 veces/s; se atienden 10.
  static const Duration _repeatEvery = Duration(milliseconds: 95);
  /// Lo que queda por ver, como poco, al soltar una tecla mantenida.
  static const Duration holdStop = Duration(seconds: 30);
  static const Duration _streakGap = Duration(milliseconds: 900);

  Duration? _target;
  Duration? _origin;
  bool _forward = true;
  int _level = 0;
  int _taps = 0;
  DateTime? _lastPress;
  DateTime? _lastEscalation;

  /// Destino provisional, o null si no hay salto en curso.
  Duration? get target => _target;

  /// Posición desde la que empezó el salto.
  Duration? get origin => _origin;
  bool get isActive => _target != null;

  /// Desplazamiento total respecto a [origin].
  Duration get offset => (_target ?? Duration.zero) - (_origin ?? Duration.zero);

  /// Añade un paso. [fixedStep] fuerza el tamaño (teclas de avance de 30 s).
  /// Devuelve false si el evento se descarta por repetirse demasiado rápido.
  bool step({
    required bool forward,
    required Duration position,
    required Duration duration,
    required DateTime now,
    bool repeat = false,
    Duration? fixedStep,
    Duration base = defaultStep,
  }) {
    if (duration <= Duration.zero) return false;
    final gap = _lastPress == null ? null : now.difference(_lastPress!);
    if (repeat && _target != null && gap != null && gap < _repeatEvery) {
      return false;
    }
    if (_target == null) {
      _origin = position;
      _target = position;
      _resetStreak(now);
    } else if (forward != _forward || (gap != null && gap > _streakGap)) {
      _resetStreak(now);
    } else if (repeat) {
      if (now.difference(_lastEscalation!) >= _escalateEvery) _levelUp(now);
    } else if (++_taps >= _tapsPerLevel) {
      _taps = 0;
      _levelUp(now);
    }
    _forward = forward;
    _lastPress = now;
    final step = fixedStep ?? base * levels[_level];
    final next = clampTarget(_target! + (forward ? step : -step), duration);
    // Mantener la tecla frena antes del final: a un segundo de él empezaría el
    // episodio siguiente. Pulsando otra vez sí se llega.
    final brake = duration - holdStop;
    _target = repeat && forward && brake > Duration.zero && next > brake
        ? (_target! > brake ? _target : brake)
        : next;
    return true;
  }

  /// Fija un destino absoluto (saltos por porcentaje).
  void jumpTo(Duration target, {required Duration position, required Duration duration}) {
    _origin ??= position;
    _target = clampTarget(target, duration);
  }

  void clear() {
    _target = null;
    _origin = null;
    _lastPress = null;
    _level = 0;
    _taps = 0;
  }

  void _resetStreak(DateTime now) {
    _level = 0;
    _taps = 1;
    _lastEscalation = now;
  }

  void _levelUp(DateTime now) {
    if (_level < levels.length - 1) _level++;
    _lastEscalation = now;
  }

  /// Un segundo antes del final como mucho: saltar justo al final dispararía
  /// «terminado» y el paso al siguiente episodio.
  static Duration clampTarget(Duration target, Duration duration) {
    final cap = duration > const Duration(seconds: 1)
        ? duration - const Duration(seconds: 1)
        : duration;
    if (target > cap) return cap;
    if (target < Duration.zero) return Duration.zero;
    return target;
  }
}
