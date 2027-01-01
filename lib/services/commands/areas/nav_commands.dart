// Cruceta, OK, Atrás y Menú desde el móvil: el respaldo cuando algo no tiene
// botón propio. Entran por el mismo camino que las teclas del mando.
//
// «Atrás» nunca saca del vídeo: con el reproductor delante contesta
// `in_player` y no hace nada; dejar de ver es otra orden (`player.release`),
// que quien la pide confirma antes.
//
// Dart puro (sin Flutter).
import '../../cast/cast_protocol_v2.dart';
import '../app_commands.dart';
import 'companion_commands.dart' show CompanionCode;

/// Lo que hace la app con una tecla que llega de fuera.
abstract class NavHost {
  /// El reproductor está delante y «Atrás» saldría de él (no hay un panel
  /// suyo abierto que cerrar).
  bool get backLeavesPlayer;

  /// Aplica [key] (una de [NavCommands.keys]). false si no pudo.
  bool press(String key);
}

abstract final class NavCommands {
  /// `{key}` con una de [keys] → `{}` · error `in_player`, `bad`.
  static const key = 'nav.key';

  static const names = [key];

  static const up = 'up', down = 'down', left = 'left', right = 'right';
  static const ok = 'ok', back = 'back', menu = 'menu';
  static const keys = {up, down, left, right, ok, back, menu};
}

List<AppCommand> navCommands(NavHost host) => [
      AppCommand(
        name: NavCommands.key,
        // Recorrer la app es ver historial y ajustes: no para una visita.
        roles: CommandRoles.members,
        args: const {'key': CommandArg(ArgType.string, required: true, max: 8)},
        run: (c, a) {
          final key = wireString(a['key']);
          if (!NavCommands.keys.contains(key)) {
            return const CommandResult.error(CommandError.bad);
          }
          if (key == NavCommands.back && host.backLeavesPlayer) {
            return const CommandResult.error(CompanionCode.inPlayer);
          }
          return host.press(key)
              ? const CommandResult.ok()
              : const CommandResult.error(CommandError.failed);
        },
      ),
    ];
