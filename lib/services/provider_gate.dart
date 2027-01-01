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

  /// Lo más que se retiene de seguido, por muchos canales que se encadenen:
  /// quien zapea sin parar (o un canal caído que se reabre solo) no deja la
  /// programación sin pedir para siempre.
  static const Duration cap = Duration(seconds: 20);
  Timer? _capTimer;
  bool _capped = false;

  /// Hay un canal abriéndose.
  bool get busy => _held != null;

  /// Se completa cuando deja de haberlo. Quien espera vuelve a mirar [busy]:
  /// puede haberse elegido otro canal entretanto.
  Future<void> get idle => _held?.future ?? Future<void>.value();

  /// Se abre un canal. Pasado [cap] desde la primera retención sin que ninguna
  /// apertura haya acabado ([release] con `settled`), ya no retiene.
  void hold() {
    if (_capped) return;
    _held ??= Completer<void>();
    _capTimer ??= Timer(cap, () {
      _capped = true;
      _open();
    });
  }

  void _open() {
    final held = _held;
    _held = null;
    held?.complete();
  }

  /// La apertura acabó. [settled] falso si es porque se eligió otro canal: la
  /// cuenta de [cap] sigue.
  void release({bool settled = true}) {
    if (settled) {
      _capTimer?.cancel();
      _capTimer = null;
      _capped = false;
    }
    _open();
  }

  Future<void>? _line;

  /// Ni canal abriéndose ni consultas en cola: no hay que pedir [turn] (quien
  /// pregunta sigue sin ceder el hilo, como siempre).
  bool get free => !busy && _waiting == 0;
  int _waiting = 0;

  /// El turno de una consulta. Sin canal abriéndose ni cola, ya. Las que
  /// esperaron salen de UNA EN UNA (cada una al acabar la anterior: llamar a
  /// lo devuelto): soltarlas juntas al llegar la imagen dejaría al canal
  /// siguiente detrás de todas si se zapea enseguida.
  Future<void Function()> turn() async {
    if (free) return () {};
    _waiting++;
    final before = _line;
    final mine = Completer<void>();
    final line = _line = mine.future;
    try {
      if (before != null) await before;
      while (busy) {
        await idle;
      }
    } finally {
      _waiting--;
    }
    return () {
      if (identical(_line, line)) _line = null;
      if (!mine.isCompleted) mine.complete();
    };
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
    _waiting = 0;
    _line = null;
  }
}
