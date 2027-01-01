// Un traspaso que llegó pero aún no reproduce: espera el PIN de este aparato,
// o su pantalla se abrió sin llegar a sonar (la app estaba en segundo plano).
// No puede quedarse así para siempre: quien envió se cansa de esperar y sigue
// con lo suyo; si alguien pone el PIN diez minutos después, habría DOS
// aparatos reproduciendo con la misma cuenta. Caduca solo y se puede retirar.
//
// Dart puro: lo que hay que quitar de la pantalla lo pone quien lo usa.
import 'dart:async';
import 'dart:math';

class PendingHandoff {
  const PendingHandoff({
    required this.id,
    required this.from,
    required this.title,
    required this.deadline,
    required this.asksPin,
  });

  /// Para retirarlo con `handoff.cancel {id}`.
  final String id;
  final String from;
  final String title;

  /// Cuándo caduca solo (para pintar la cuenta atrás).
  final DateTime deadline;

  /// Está esperando el PIN parental (si no: abierto, sin sonar todavía).
  final bool asksPin;
}

class HandoffPendingBox {
  HandoffPendingBox({this.life = const Duration(seconds: 75), this.onChanged});

  /// Lo que dura una espera. Menos que lo que espera quien envía (90 s).
  final Duration life;

  /// Cambió [current] (para repintar la cuenta atrás).
  void Function()? onChanged;

  PendingHandoff? _current;
  Timer? _timer;
  void Function()? _withdraw;

  PendingHandoff? get current => _current;

  /// Sigue esperando ese traspaso.
  bool alive(String id) => _current?.id == id;

  /// Empieza una espera. La anterior, si había, se retira. [withdraw] quita de
  /// la pantalla lo que se puso (la pregunta del PIN, la pantalla sin sonar):
  /// se llama al caducar o al retirarlo, nunca si se resuelve ([settle]).
  /// Con [id] se continúa una espera anterior con su mismo nombre.
  PendingHandoff start({
    required String from,
    required String title,
    required bool asksPin,
    required void Function() withdraw,
    String? id,
  }) {
    if (_current != null && _current!.id != id) _end(withdrawIt: true);
    _timer?.cancel();
    final pending = _current = PendingHandoff(
      id: id ?? _newId(),
      from: from,
      title: title,
      deadline: DateTime.now().add(life),
      asksPin: asksPin,
    );
    _withdraw = withdraw;
    _timer = Timer(life, () {
      if (alive(pending.id)) _end(withdrawIt: true);
    });
    onChanged?.call();
    return pending;
  }

  /// Retira esa espera concreta. false si ya no estaba.
  bool cancel(String id) {
    if (!alive(id)) return false;
    _end(withdrawIt: true);
    return true;
  }

  /// Retira la que haya (quien envió dice «déjalo»).
  bool cancelAny() {
    if (_current == null) return false;
    _end(withdrawIt: true);
    return true;
  }

  /// Se resolvió (ya reproduce, o el usuario la cerró): deja de esperar sin
  /// tocar la pantalla.
  void settle(String id) {
    if (alive(id)) _end(withdrawIt: false);
  }

  void _end({required bool withdrawIt}) {
    _timer?.cancel();
    _timer = null;
    final withdraw = _withdraw;
    _withdraw = null;
    _current = null;
    if (withdrawIt) {
      try {
        withdraw?.call();
      } catch (_) {}
    }
    onChanged?.call();
  }

  static String _newId() {
    final r = Random.secure();
    return [for (var i = 0; i < 8; i++) r.nextInt(256).toRadixString(16).padLeft(2, '0')]
        .join();
  }

  void dispose() {
    _timer?.cancel();
    _current = null;
    _withdraw = null;
  }
}

/// Lo implementa el anfitrión que sabe esperar así (AppHandoffHost). Aparte de
/// `HandoffHost` para no obligar a los demás.
abstract class HandoffPendingHost {
  /// El traspaso que espera ahora, o null.
  PendingHandoff? get pendingHandoff;

  /// Retira ESE traspaso si aún espera: quita su pregunta o su pantalla sin
  /// sonar. No toca lo que este aparato esté viendo por su cuenta.
  Future<bool> cancelPending(String id);
}
