// Avisos en tiempo real del servicio de control: quien tiene pase se suscribe
// a un tema («player», «state», «notice») y recibe lo que cambia, por la misma
// puerta por la que entró. Una sola fuente para la otra TV, la app del móvil y
// el navegador.
//
// Dart puro.
import 'dart:async';
import 'dart:convert';

import '../commands/app_commands.dart';

abstract final class HubTopic {
  /// Lo que se ve en este aparato: `{code, ref, pos, dur, playing…}` o vacío.
  static const player = 'player';

  /// Pantalla y foco (para el teclado del móvil).
  static const state = 'state';

  /// Resultado que merece aviso.
  static const notice = 'notice';

  /// El campo de texto enfocado (para escribir desde el móvil).
  static const text = 'text';

  static const all = {player, state, notice, text};
}

/// Quién puede escuchar un tema, mirado al suscribirse Y en cada envío.
typedef TopicRule = bool Function(CommandContext context);

typedef HubSend = Future<void> Function(String event, Map<String, dynamic> data);

class _Subscriber {
  _Subscriber(this.context, this.send);
  final CommandContext context;
  final HubSend send;
  final topics = <String>{};

  /// Lo último enviado de cada tema, para no repetirlo.
  final last = <String, String>{};
}

class HubEvents {
  HubEvents({this.maxSubscribers = 8});

  /// Conexiones suscritas a la vez; una más no entra.
  final int maxSubscribers;

  final Map<String, TopicRule> _rules = {};

  /// Declara el tema [topic] y quién puede escucharlo (su permiso y su
  /// interruptor). Un tema sin declarar no lo escucha nadie.
  void define(String topic, TopicRule rule) => _rules[topic] = rule;

  /// La app está cerrada con PIN: no sale ningún aviso.
  Future<bool> Function()? locked;

  /// Filtro de última barrera (AppCommands.leaks).
  bool Function(Map<String, dynamic> data)? leaks;

  /// [context] puede escuchar [topic] ahora.
  bool allows(String topic, CommandContext context) {
    if (context.role == CommandRole.guest) return false;
    try {
      return _rules[topic]?.call(context) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// El contexto del suscrito como está ahora; null si su pase ya no vale.
  CommandContext? _current(_Subscriber sub) {
    final refresh = sub.context.refresh;
    return refresh == null ? sub.context : refresh();
  }

  final Map<Object, _Subscriber> _subs = {};
  final _changed = StreamController<void>.broadcast();

  /// Cambió quién escucha (para encender o apagar lo que alimenta un tema).
  Stream<void> get onSubscribersChanged => _changed.stream;

  bool hasSubscribers(String topic) =>
      _subs.values.any((s) => s.topics.contains(topic));

  /// Suscribe la conexión [connection] a [topics]. false si no caben más.
  bool subscribe(Object connection, CommandContext context, HubSend send,
      Iterable<String> topics) {
    final wanted = topics.where((t) => allows(t, context)).toSet();
    if (wanted.isEmpty) return false;
    var sub = _subs[connection];
    if (sub == null) {
      if (_subs.length >= maxSubscribers) return false;
      sub = _subs[connection] = _Subscriber(context, send);
    }
    sub.topics.addAll(wanted);
    if (!_changed.isClosed) _changed.add(null);
    return true;
  }

  /// Quita la conexión (se fue, o lo pidió). Sin [topics], de todo.
  void unsubscribe(Object connection, [Iterable<String>? topics]) {
    final sub = _subs[connection];
    if (sub == null) return;
    if (topics == null) {
      _subs.remove(connection);
    } else {
      sub.topics.removeAll(topics);
      for (final t in topics) {
        sub.last.remove(t);
      }
      if (sub.topics.isEmpty) _subs.remove(connection);
    }
    if (!_changed.isClosed) _changed.add(null);
  }

  /// Envía [topic] a cada suscrito lo que [build] diga para él (su papel y su
  /// conexión cuentan: lo que a uno se le calla, se le calla). Lo que no cambió
  /// desde el último envío no se repite.
  Future<void> publish(
    String topic,
    FutureOr<Map<String, dynamic>?> Function(CommandContext context) build,
  ) async {
    if (await (locked?.call() ?? Future.value(false))) return;
    for (final MapEntry(key: connection, value: sub)
        in _subs.entries.toList()) {
      if (!sub.topics.contains(topic)) continue;
      // El pase se relee en cada envío: «Olvidar», quitar un permiso o apagar
      // el interruptor valen desde ya.
      final context = _current(sub);
      if (context == null) {
        unsubscribe(connection);
        continue;
      }
      if (!allows(topic, context)) {
        sub.last.remove(topic);
        continue;
      }
      Map<String, dynamic> data;
      try {
        data = await build(context) ?? const {};
      } catch (_) {
        continue;
      }
      if (leaks?.call(data) ?? false) continue;
      final print = jsonEncode(data);
      if (sub.last[topic] == print || !_subs.containsKey(connection)) continue;
      sub.last[topic] = print;
      try {
        await sub.send(topic, data);
      } catch (_) {
        unsubscribe(connection); // conexión rota
      }
    }
  }

  void dispose() {
    _subs.clear();
    _changed.close();
  }
}

/// Alimenta el tema «player» mientras alguien lo escucha: una foto por
/// segundo como mucho, y nada si no hay nadie.
class PlayerFeed {
  PlayerFeed(this.events, this.snapshot,
      {this.interval = const Duration(seconds: 1)}) {
    _sub = events.onSubscribersChanged.listen((_) => _sync());
  }

  final HubEvents events;

  /// Lo que se ve ahora, contado para quien lo pide; null = nada.
  final FutureOr<Map<String, dynamic>?> Function(CommandContext context)
      snapshot;
  final Duration interval;

  late final StreamSubscription<void> _sub;
  Timer? _timer;
  bool _busy = false;

  void _sync() {
    final wanted = events.hasSubscribers(HubTopic.player);
    if (wanted && _timer == null) {
      _timer = Timer.periodic(interval, (_) => tick());
      unawaited(tick());
    } else if (!wanted) {
      _timer?.cancel();
      _timer = null;
    }
  }

  /// Publica ya (al abrir o cerrar algo, sin esperar al segundo).
  Future<void> tick() async {
    if (_busy) return;
    _busy = true;
    try {
      await events.publish(HubTopic.player, snapshot);
    } finally {
      _busy = false;
    }
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
    unawaited(_sub.cancel());
  }
}
