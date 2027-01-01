// «Pasar a la otra TV» pedido desde fuera (la página del navegador, la app del
// móvil): quien lo pide no descubre aparatos ni habla con ellos; lo hace ESTA
// TV, con su «Enviar a…» de siempre (misma espera de «ya reproduce», misma
// cuenta de conexiones, mismo PIN parental en el destino).
//
//   handoff.targets        → {items: [{id, name}]}      · error `none`
//   handoff.send {id}      → {code: 'moved'}
//                            errores: no_source, parental, unreachable,
//                            failed, cannot_move, nothing, busy
//   aviso (tema `notice`)  → {kind:'handoff', code:'moved'|'parental_timeout',
//                             name}: cómo acabó un `parental`
//
// `id` es opaco (no es una dirección de red ni el identificador del aparato)
// y `name` va saneado. Ninguna dirección sale de aquí.
import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../cast/cast_protocol_v2.dart';
import '../app_commands.dart';

abstract final class HandoffSendCommands {
  /// Las otras TV con Rensi que esta ve y con las que ya está conectada.
  static const targets = 'handoff.targets';

  /// Envía lo que se ve aquí a una de ellas. `{id}`.
  static const send = 'handoff.send';

  static const names = [targets, send];
}

abstract final class HandoffSendCode {
  /// Ya se ve allí; aquí se ha parado.
  static const moved = 'moved';

  /// No hay ninguna TV a la que pasar.
  static const none = 'none';

  /// Aquí no se está viendo nada.
  static const nothing = 'nothing';

  /// Lo que se ve no se puede pasar (lista de archivo, grabación, descarga).
  static const cannotMove = 'cannot_move';

  /// La otra TV no tiene esa lista.
  static const noSource = 'no_source';

  /// La otra TV pide su PIN parental: se sigue allí, con su mando. Esta TV
  /// se queda mirando 90 s: si lo ponen y empieza, aquí se para y se avisa
  /// [moved] por el tema `notice`; si no, [parentalTimeout].
  static const parental = 'parental';

  /// Aviso (no respuesta): venció la espera del PIN; aquí se sigue viendo.
  static const parentalTimeout = 'parental_timeout';

  /// `kind` de los avisos de esta área en el tema `notice`:
  /// `{kind: 'handoff', code: 'moved' | 'parental_timeout', name}`.
  static const noticeKind = 'handoff';

  /// No contesta (apagada, dormida, otra red) o ya no está en la lista.
  static const unreachable = 'unreachable';

  /// No llegó a verse allí: aquí se sigue viendo.
  static const failed = 'failed';

  /// Ya hay un envío en marcha.
  static const busy = 'busy';

  static const errors = {
    none, nothing, cannotMove, noSource, parental, unreachable, failed, busy,
  };
}

typedef HandoffSendTarget = ({String id, String name});

/// Lo que la TV sabe hacer de verdad.
abstract class HandoffSendHost {
  /// Las TV a las que se puede pasar ahora. El `id` ya es el opaco
  /// ([handoffTargetId]) y el nombre, el saneado ([handoffTargetName]).
  Future<List<HandoffSendTarget>> targets();

  /// Envía lo que se ve a [id] y espera a que se vea allí. Devuelve
  /// [HandoffSendCode.moved] o uno de sus errores.
  Future<String> send(String id);
}

/// El `id` que se enseña fuera: no deja adivinar el identificador del
/// aparato ni su dirección, y es estable mientras sea el mismo aparato.
String handoffTargetId(String tvId) => sha256
    .convert(utf8.encode('handoff-target:$tvId'))
    .toString()
    .substring(0, 16);

final _unsafe = RegExp(r'[\u0000-\u001f\u007f\u2028\u2029\u202a-\u202e\u2066-\u2069]');

/// El nombre que se enseña fuera: sin caracteres de control ni de sentido de
/// escritura, sin nada que parezca una dirección, 24 caracteres como mucho.
String handoffTargetName(String name) {
  var clean = name.replaceAll(_unsafe, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (clean.contains('://')) clean = '';
  final runes = clean.runes.toList();
  if (runes.length > 24) clean = String.fromCharCodes(runes.take(24)).trim();
  return clean;
}

/// Las dos órdenes sobre [host]. [enabled]: «Conectar el móvil» Y «Enviar a
/// otro aparato» encendidos. [locked]: la app cerrada con PIN.
List<AppCommand> handoffSendCommands(
  HandoffSendHost host, {
  bool Function()? enabled,
  bool Function()? locked,
}) {
  // De uno en uno, lo pida quien lo pida: dos a la vez serían dos flujos más.
  var sending = false;
  return [
    AppCommand(
      name: HandoffSendCommands.targets,
      roles: CommandRoles.members,
      permission: 'control',
      mutates: false,
      enabled: enabled,
      run: (c, _) async {
        if (locked?.call() ?? false) {
          return const CommandResult.error(CommandError.locked);
        }
        final items = [
          for (final t in await host.targets())
            if (t.id.isNotEmpty && t.name.isNotEmpty)
              {'id': t.id, 'name': t.name},
        ];
        return items.isEmpty
            ? const CommandResult.error(HandoffSendCode.none)
            : CommandResult.ok({'items': items});
      },
    ),
    AppCommand(
      name: HandoffSendCommands.send,
      roles: CommandRoles.members,
      permission: 'control',
      enabled: enabled,
      args: const {'id': CommandArg(ArgType.string, required: true, max: 64)},
      run: (c, a) async {
        if (locked?.call() ?? false) {
          return const CommandResult.error(CommandError.locked);
        }
        final id = wireString(a['id']);
        if (!RegExp(r'^[0-9a-f]{16}$').hasMatch(id)) {
          return const CommandResult.error(CommandError.bad);
        }
        if (sending) return const CommandResult.error(HandoffSendCode.busy);
        sending = true;
        try {
          final code = await host.send(id);
          if (code == HandoffSendCode.moved) {
            return const CommandResult.ok({'code': HandoffSendCode.moved});
          }
          return CommandResult.error(HandoffSendCode.errors.contains(code)
              ? code
              : HandoffSendCode.failed);
        } catch (_) {
          return const CommandResult.error(HandoffSendCode.failed);
        } finally {
          sending = false;
        }
      },
    ),
  ];
}
