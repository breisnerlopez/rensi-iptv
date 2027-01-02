// La puerta de TODO envío que llega del teléfono (LOAD), traiga credenciales o
// no. La TV es la dueña de su protección: un aparato emparejado no puede hacer
// sonar aquí lo que aquí está protegido, ni saltarse el bloqueo de la app, ni
// pasarse de las conexiones de la cuenta.
//
// Dart puro: los hechos y la pregunta del PIN los pone quien lo usa.
import 'cast_protocol_v2.dart';
import 'cast_receiver_server.dart';

/// Lo que la TV sabe de un envío en el momento de recibirlo.
class LoadFacts {
  const LoadFacts({
    this.appLocked = false,
    this.pinSet = false,
    this.unlocked = false,
    this.classified = false,
    this.protected = false,
    this.maxConnections,
    this.connectionsInUse = 0,
  });

  /// La app está cerrada con su PIN: sonaría detrás del bloqueo.
  final bool appLocked;

  /// Hay PIN parental en la TV (sin él, ni candados ni ocultos cierran nada).
  final bool pinSet;

  /// El PIN se dio hace poco y su plazo sigue contando.
  final bool unlocked;

  /// La TV tiene esa lista y ha encontrado en ella TODO lo enviado.
  final bool classified;

  /// Algo de lo enviado está en una categoría oculta o con candado, o es un
  /// canal con candado.
  final bool protected;

  /// Tope de la cuenta (null si no se sabe) y las que la TV ocupa SIN contar
  /// el reproductor, que es lo que este envío va a sustituir.
  final int? maxConnections;
  final int connectionsInUse;
}

enum LoadDecision { play, askPin, refuseLocked, refuseBusy }

LoadDecision decideLoad(LoadFacts f) {
  if (f.appLocked) return LoadDecision.refuseLocked;
  final max = f.maxConnections;
  if (max != null && f.connectionsInUse >= max) return LoadDecision.refuseBusy;
  if (!f.pinSet || f.unlocked) return LoadDecision.play;
  // Con protección puesta, lo que la TV no sabe clasificar se trata como
  // protegido: no puede comprobar que no lo sea.
  return (!f.classified || f.protected)
      ? LoadDecision.askPin
      : LoadDecision.play;
}

class CastLoadGate {
  CastLoadGate({required this.facts, required this.askPin, this.onAsking});

  final Future<LoadFacts> Function(CastLoadRequest load) facts;

  /// Hace la pregunta del PIN EN LA TV. true solo con el PIN bueno; false si
  /// se dijo que no, caducó (75 s) o se retiró.
  final Future<bool> Function(CastLoadRequest load) askPin;

  /// Se va a preguntar el PIN (para avisar a quien envió).
  final void Function(CastLoadRequest load)? onAsking;

  /// null = adelante; si no, el código con el que se rechaza. Ante cualquier
  /// fallo al mirar, no se reproduce.
  Future<String?> admit(CastLoadRequest load) async {
    final LoadFacts f;
    try {
      f = await facts(load);
    } catch (_) {
      return CastErrorCode.rejected;
    }
    switch (decideLoad(f)) {
      case LoadDecision.play:
        return null;
      case LoadDecision.refuseLocked:
        return CastErrorCode.locked;
      case LoadDecision.refuseBusy:
        return CastErrorCode.busy;
      case LoadDecision.askPin:
        onAsking?.call(load);
        var ok = false;
        try {
          ok = await askPin(load);
        } catch (_) {}
        return ok ? null : CastErrorCode.parental;
    }
  }
}
