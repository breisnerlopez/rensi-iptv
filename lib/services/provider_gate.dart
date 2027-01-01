import 'dart:async';

/// Las consultas al panel del proveedor (la programación de un canal) esperan
/// aquí a que no haya un canal abriéndose.
///
/// Hay paneles que atienden las peticiones de una cuenta de una en una: si la
/// consulta llega a la vez que la del canal, el canal se queda detrás y tarda
/// segundos de más en dar imagen. Lo retiene quien abre el canal
/// (`LiveOpenTrace`); sin dependencias, para que quien pregunta no arrastre el
/// reproductor.
class ProviderGate {
  ProviderGate._();

  static final ProviderGate instance = ProviderGate._();

  Completer<void>? _held;

  /// Consultas en curso ahora, y lanzadas desde que nació el proceso.
  int running = 0, started = 0;

  /// Hay un canal abriéndose.
  bool get busy => _held != null;

  /// Se completa cuando deja de haberlo. Quien espera vuelve a mirar [busy]:
  /// puede haberse elegido otro canal entretanto.
  Future<void> get idle => _held?.future ?? Future<void>.value();

  void hold() => _held ??= Completer<void>();

  void release() {
    final held = _held;
    _held = null;
    held?.complete();
  }

  /// Una consulta empieza; llamar a lo devuelto cuando acabe.
  void Function() request() {
    running++;
    started++;
    var done = false;
    return () {
      if (done) return;
      done = true;
      running--;
    };
  }

  /// Solo para pruebas.
  void reset() {
    release();
    running = started = 0;
  }
}
