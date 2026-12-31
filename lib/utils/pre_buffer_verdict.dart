// Qué hacer con el overlay "Preparando…" en cada tick del pre-buffer. Puro.
//
// Mientras mpv ABRE el stream (DNS, conexión, espera del servidor, sondeo del
// contenedor, salto a la posición de reanudación) no existe demuxer y sus
// propiedades de caché no se pueden leer. Eso no dice nada de la velocidad: la
// conexión solo se puede juzgar desde que el demuxer entrega métricas. Tampoco
// una velocidad de 0 es una medida: o aún no ha llegado nada, o el demuxer no lee
// porque no le hace falta. "Conexión lenta" exige haber visto entrar datos.

enum PreBufferOutcome {
  wait, // seguir mostrando "Preparando…"
  proceed, // bajar el overlay y dejar reproducir
  slowConnection, // medido: entra dato, pero menos del que pide el video
  noResponse, // el stream no llegó a abrirse
}

class PreBufferJudge {
  PreBufferJudge({
    this.maxWait = const Duration(seconds: 8),
    this.openTimeout = const Duration(seconds: 25),
  });

  /// Tope de espera con colchón parcial, y tiempo mínimo MIDIENDO antes de poder
  /// culpar a la conexión.
  final Duration maxWait;

  /// Tope sin que el stream llegue a abrirse o a entregar un solo byte.
  final Duration openTimeout;

  /// Caudal mínimo si no se conoce el bitrate del título (4 Mbit/s).
  static const double defaultRequiredBps = 500 * 1000;

  static const double _usableSecs = 0.05;

  Duration? _openSince; // primera lectura válida
  Duration _lastReadable = Duration.zero;
  double _speedSum = 0;
  int _speedCount = 0; // solo lecturas > 0

  /// Lecturas con dato necesarias para fiarse de la media (2 s de ticks).
  static const int _minSpeedSamples = 4;
  int _slowStreak = 0;
  double _required = defaultRequiredBps;

  /// La velocidad MEDIDA hasta ahora no alcanza para este título. Que la caché
  /// tarde en crecer no basta: en la TV el video ya la consume mientras se llena.
  /// Y los primeros segundos no cuentan: leer la cabecera y colocarse en la
  /// posición son peticiones sueltas, y la media sale ridícula con buena red.
  bool get looksSlow =>
      _openSince != null &&
      _lastReadable - _openSince! >= maxWait &&
      _speedCount >= _minSpeedSamples && _speedSum / _speedCount < _required;

  /// [bufferedSecs]/[speedBps] null = mpv no pudo dar la métrica.
  PreBufferOutcome tick({
    required Duration elapsed,
    required double? bufferedSecs,
    required double? speedBps,
    required bool realPlayback,
    required bool ready,
    required bool stalled,
    bool minShown = true,
    double? requiredBps,
  }) {
    _required = requiredBps ?? defaultRequiredBps;
    if (realPlayback) {
      _slowStreak = 0;
      return minShown ? PreBufferOutcome.proceed : PreBufferOutcome.wait;
    }

    if (bufferedSecs == null && speedBps == null) {
      _slowStreak = 0;
      return elapsed - _lastReadable >= openTimeout
          ? PreBufferOutcome.noResponse
          : PreBufferOutcome.wait;
    }

    _lastReadable = elapsed;
    _openSince ??= elapsed;
    if (speedBps != null && speedBps > 0) {
      _speedSum += speedBps;
      _speedCount++;
    }

    if ((ready && minShown) || stalled) return PreBufferOutcome.proceed;
    if ((bufferedSecs ?? 0) > _usableSecs) {
      _slowStreak = 0;
      return elapsed >= maxWait
          ? PreBufferOutcome.proceed
          : PreBufferOutcome.wait;
    }
    if (elapsed - _openSince! < maxWait) return PreBufferOutcome.wait;

    if (_speedCount < _minSpeedSamples) {
      _slowStreak = 0;
      return elapsed - _openSince! >= openTimeout
          ? PreBufferOutcome.noResponse
          : PreBufferOutcome.wait;
    }
    final speed = _speedSum / _speedCount;
    if (speed >= _required) {
      // Entra dato de sobra: lo que retrasa el arranque no es la conexión.
      return PreBufferOutcome.proceed;
    }
    // Dos ticks seguidos: una lectura vacía aislada no basta.
    return ++_slowStreak >= 2
        ? PreBufferOutcome.slowConnection
        : PreBufferOutcome.wait;
  }
}

/// Bitrate medio del archivo en bytes/s, o null si no se puede saber (en vivo).
double? averageBytesPerSecond(double? fileSize, double? durationSecs) =>
    fileSize == null ||
            durationSecs == null ||
            fileSize <= 0 ||
            durationSecs <= 0
        ? null
        : fileSize / durationSecs;
