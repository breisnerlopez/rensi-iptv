// Órdenes para suscribirse a los avisos del servicio de control.
import '../../local_hub/hub_events.dart';
import '../app_commands.dart';

abstract final class EventCommands {
  /// `{topics: [player, …]}` → `{topics}` con los aceptados.
  static const subscribe = 'events.subscribe';
  static const unsubscribe = 'events.unsubscribe';
  static const names = [subscribe, unsubscribe];
}

List<AppCommand> eventCommands(HubEvents events) {
  List<String> topicsOf(Map<String, dynamic> a) => [
        for (final t in (a['topics'] as List? ?? const []))
          if (t is String && HubTopic.all.contains(t)) t
      ];
  // El permiso y el interruptor son de cada TEMA (HubEvents.define): se miran
  // aquí, al suscribir, y otra vez en cada envío.
  return [
    AppCommand(
      name: EventCommands.subscribe,
      roles: CommandRoles.members,
      mutates: false,
      args: const {'topics': CommandArg(ArgType.list, required: true, max: 8)},
      run: (c, a) {
        final connection = c.connection, send = c.send;
        final asked = topicsOf(a);
        // Solo por una conexión que se queda abierta.
        if (connection == null || send == null || asked.isEmpty) {
          return const CommandResult.error(CommandError.bad);
        }
        final topics = asked.where((t) => events.allows(t, c)).toList();
        if (topics.isEmpty) {
          return const CommandResult.error(CommandError.forbidden);
        }
        return events.subscribe(connection, c, send, topics)
            ? CommandResult.ok({'topics': topics})
            : const CommandResult.error(CommandError.rate);
      },
    ),
    AppCommand(
      name: EventCommands.unsubscribe,
      roles: CommandRoles.members,
      mutates: false,
      args: const {'topics': CommandArg(ArgType.list, max: 8)},
      run: (c, a) {
        final connection = c.connection;
        if (connection == null) {
          return const CommandResult.error(CommandError.bad);
        }
        events.unsubscribe(connection, a['topics'] == null ? null : topicsOf(a));
        return const CommandResult.ok();
      },
    ),
  ];
}
