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
  CastLoadGate({
    required this.facts,
    required this.askPin,
    this.onAsking,
    this.now = DateTime.now,
    this.maxAsksPerMinute = 3,
    this.refusedFor = const Duration(seconds: 30),
  });

  /// Lo que la TV sabe de [items] (todo lo que trae el envío, o lo que se
  /// quiere añadir a su cola).
  final Future<LoadFacts> Function(
      CastLoadRequest load, List<CastQueueItem> items) facts;

  /// Hace la pregunta del PIN EN LA TV. true solo con el PIN bueno; false si
  /// se dijo que no, caducó (75 s) o se retiró.
  final Future<bool> Function(CastLoadRequest load, LoadFacts facts) askPin;

  /// Se va a preguntar el PIN (para avisar a quien envió).
  final void Function(CastLoadRequest load)? onAsking;

  final DateTime Function() now;

  /// Preguntas de PIN que un mismo aparato puede provocar por minuto: la
  /// pregunta sale en la pantalla de la TV, y no puede usarse para molestar.
  final int maxAsksPerMinute;

  /// Tras un «no» (o caducar), el mismo envío del mismo aparato se rechaza
  /// sin volver a preguntar durante este tiempo: un emisor que reenvía solo
  /// (la 2.24.1 al reconectar) no pone la pregunta en bucle.
  final Duration refusedFor;

  final _asks = <String, List<DateTime>>{};
  final _refused = <String, DateTime>{};

  /// Por su pase (lo pone la TV), no por el id que él mismo dice tener.
  static String _who(CastLoadRequest load) {
    final token = load.peer?.token ?? '';
    return token.isNotEmpty ? 't:$token' : 'd:${load.deviceId}';
  }

  /// null = adelante; si no, el código con el que se rechaza. [current] dice
  /// si este envío sigue siendo el último: si llegó otro (o un «parar»)
  /// mientras se miraba, no se pregunta nada. Ante cualquier fallo, no se
  /// reproduce.
  Future<String?> admit(CastLoadRequest load,
      {bool Function()? current}) async {
    final who = _who(load), what = '$who|${load.channelId}';
    final LoadFacts f;
    try {
      f = await facts(load, load.effectiveQueue);
    } catch (_) {
      return CastErrorCode.rejected;
    }
    if (!(current?.call() ?? true)) return CastErrorCode.rejected;
    switch (decideLoad(f)) {
      case LoadDecision.play:
        return null;
      case LoadDecision.refuseLocked:
        return CastErrorCode.locked;
      case LoadDecision.refuseBusy:
        return CastErrorCode.busy;
      case LoadDecision.askPin:
        final t = now();
        _refused.removeWhere((_, at) => t.difference(at) >= refusedFor);
        if (_refused.containsKey(what)) return CastErrorCode.parental;
        final asks = _asks.putIfAbsent(who, () => [])
          ..removeWhere(
              (at) => t.difference(at) >= const Duration(minutes: 1));
        if (asks.length >= maxAsksPerMinute) return CastErrorCode.parental;
        asks.add(t);
        onAsking?.call(load);
        var ok = false;
        try {
          ok = await askPin(load, f);
        } catch (_) {}
        if (ok) return null;
        // Solo un «no» de verdad (o dejarla caducar) frena el reintento: si
        // se retiró por un «parar» u otro envío, volver a enviar pregunta.
        if (current?.call() ?? true) _refused[what] = now();
        return CastErrorCode.parental;
    }
  }

  /// ¿Se pueden añadir [items] a la cola de un envío ya admitido? Pasan por
  /// la MISMA clasificación. Aquí no se pregunta nada: una pregunta en mitad
  /// de la reproducción, provocada desde fuera, sería una molestia a
  /// distancia. Lo que pediría PIN, sencillamente no se añade.
  ///
  /// Elemento a elemento: devuelve los que entran, en su orden. Uno con
  /// candado no se lleva por delante a los demás de su tanda.
  Future<List<CastQueueItem>> admitMore(
      CastLoadRequest load, List<CastQueueItem> items) async {
    Future<bool> clean(List<CastQueueItem> some) async {
      try {
        return decideLoad(await facts(load, some)) == LoadDecision.play;
      } catch (_) {
        return false;
      }
    }

    // Lo normal: todo entra, y se mira de una vez.
    if (await clean(items)) return items;
    if (items.length == 1) return const [];
    return [
      for (final item in items)
        if (await clean([item])) item
    ];
  }
}
