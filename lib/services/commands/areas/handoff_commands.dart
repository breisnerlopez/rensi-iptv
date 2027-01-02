// Órdenes del relevo entre aparatos: abrir aquí por referencia, contar lo que
// se ve y soltarlo. Las usan «Enviar a…»/«Traer aquí» entre TV, la app del
// móvil y la página; lo que hacen de verdad está en [HandoffHost].
import '../../cast/cast_handoff.dart';
import '../../cast/cast_protocol_v2.dart';
import '../../cast/handoff_pending.dart';
import '../app_commands.dart';

abstract final class HandoffCommands {
  /// Abre [HandoffRef] con la lista de este aparato. `{ref, pos?}`.
  static const open = 'item.open';

  /// Lo que se ve ahora: `{code: playing, ref, pos}`.
  static const now = 'player.now';

  /// Deja de reproducir: lo sigue quien lo pide.
  static const release = 'player.release';

  /// Retira un traspaso que aún espera en este aparato (su pregunta de PIN o
  /// su pantalla sin sonar): `{id}`. No toca lo que se esté viendo aquí.
  static const cancel = 'handoff.cancel';

  static const names = [open, now, release, cancel];

  /// Aperturas por minuto, sumando a todos los que piden.
  static const maxOpensPerMinute = 10;
}

String Function(String url) _urlKeyOf(CommandContext c) =>
    // Por una puerta sin cifrar no hay huellas: ninguna dirección coincide.
    c.urlKey ?? (_) => '';

Future<CommandResult> _open(HandoffHost host, HandoffRef ref,
        Map<String, dynamic> a, CommandContext c, String from) async =>
    _result(HandoffReply(await host.open(ref,
        posMs: wireInt(a['pos']).clamp(0, 1 << 40),
        urlKey: _urlKeyOf(c),
        from: from)));

CommandResult _result(HandoffReply r) =>
    r.ok ? CommandResult.ok(r.toJson()) : CommandResult.error(r.code);

/// Las tres órdenes sobre [host]. [enabled] es el interruptor de Ajustes.
List<AppCommand> handoffCommands(
  HandoffHost host, {
  bool Function()? enabled,
  String Function()? unknownDevice,
  String Function()? selfId,
}) {
  // De una en una, venga por la puerta que venga: dos a la vez dejarían dos
  // reproductores y dos preguntas de PIN apiladas.
  var opening = false;
  final Object anyHost = host;
  final pendingHost = anyHost is HandoffPendingHost ? anyHost : null;
  // Abrir puede hacer que ESTE aparato pregunte a su proveedor (una serie que
  // aún no conoce): pocas por minuto, entre todos.
  final opens = <DateTime>[];
  String who(CommandContext c) =>
      c.deviceName.isNotEmpty ? c.deviceName : (unknownDevice?.call() ?? '');
  return [
    AppCommand(
      name: HandoffCommands.open,
      roles: CommandRoles.everyone,
      permission: 'send',
      enabled: enabled,
      args: const {
        'ref': CommandArg(ArgType.map, required: true, max: 16),
        'pos': CommandArg(ArgType.integer),
      },
      run: (c, a) async {
        final ref = HandoffRef.fromJson(wireMap(a['ref']));
        if (ref == null) return const CommandResult.error(CommandError.bad);
        if (opening) return const CommandResult.error(HandoffCode.busy);
        // Envíos cruzados: el nuestro hacia ese aparato es el que sigue.
        if (HandoffOutgoing.refusesFrom(c.deviceId, selfId?.call() ?? '')) {
          return const CommandResult.error(HandoffCode.busy);
        }
        final now = DateTime.now();
        opens.removeWhere(
            (t) => now.difference(t) > const Duration(minutes: 1));
        if (opens.length >= HandoffCommands.maxOpensPerMinute) {
          return const CommandResult.error(CommandError.rate);
        }
        opens.add(now);
        opening = true;
        try {
          final result = await _open(host, ref, a, c, who(c));
          // Espera el PIN de aquí: con este id se puede retirar la pregunta.
          final waiting = pendingHost?.pendingHandoff;
          if (result.error == HandoffCode.parental && waiting != null) {
            return CommandResult.error(HandoffCode.parental, {
              'id': waiting.id,
              'ttl': waiting.deadline
                  .difference(DateTime.now())
                  .inSeconds
                  .clamp(0, 600),
            });
          }
          return result;
        } finally {
          opening = false;
        }
      },
    ),
    AppCommand(
      name: HandoffCommands.now,
      roles: CommandRoles.members,
      permission: 'bring',
      mutates: false,
      enabled: enabled,
      run: (c, _) async => _result(await host.nowPlaying(_urlKeyOf(c)) ??
          const HandoffReply(HandoffCode.nothing)),
    ),
    AppCommand(
      name: HandoffCommands.cancel,
      roles: CommandRoles.everyone,
      permission: 'send',
      enabled: enabled,
      args: const {'id': CommandArg(ArgType.string, required: true, max: 64)},
      run: (c, a) async {
        final done =
            await pendingHost?.cancelPending(a['id'] as String) ?? false;
        return done
            ? const CommandResult.ok({'code': HandoffCode.released})
            : const CommandResult.error(HandoffCode.nothing);
      },
    ),
    AppCommand(
      name: HandoffCommands.release,
      roles: CommandRoles.members,
      permission: 'bring',
      enabled: enabled,
      run: (c, _) async {
        await host.release(to: who(c));
        return _result(const HandoffReply(HandoffCode.released));
      },
    ),
  ];
}
