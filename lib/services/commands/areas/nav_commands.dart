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
import '../../cast/cast_handoff.dart' show HandoffCode;
import 'companion_commands.dart' show CompanionCode;
import 'tv_only_screens.dart';

/// Lo que hace la app con una tecla que llega de fuera.
abstract class NavHost {
  /// El reproductor está delante y «Atrás» saldría de él (no hay un panel
  /// suyo abierto que cerrar).
  bool get backLeavesPlayer;

  /// «Atrás» saldría de la app (se está en su primera pantalla).
  bool get backLeavesApp;

  /// Aplica [key] (una de [NavCommands.keys]). false si no pudo.
  bool press(String key);
}

abstract final class NavCommands {
  /// `{key}` con una de [keys] → `{}` · error `in_player` (Atrás con el vídeo
  /// delante), `at_root` (Atrás en la primera pantalla: no se sale de la
  /// app), `busy` (hay una pregunta que se contesta delante de la TV), `bad`.
  static const key = 'nav.key';

  static const names = [key];

  static const up = 'up', down = 'down', left = 'left', right = 'right';
  static const ok = 'ok', back = 'back', menu = 'menu';
  static const keys = {up, down, left, right, ok, back, menu};

  /// La cruceta: mueve el foco, no activa nada.
  static const moves = {up, down, left, right};
}

List<AppCommand> navCommands(NavHost host) => [
      // Recorrer la app es ver historial y ajustes: no para una visita.
      AppCommand(
        name: NavCommands.key,
        roles: CommandRoles.members,
        yieldsToPrompts: true,
        args: const {'key': CommandArg(ArgType.string, required: true, max: 8)},
        run: (c, a) {
          final key = wireString(a['key']);
          if (!NavCommands.keys.contains(key)) {
            return const CommandResult.error(CommandError.bad);
          }
          // Lo que la TV pregunta al que está delante no lo contesta otro.
          if (TvOnlyScreens.blocksKey(
              back: key == NavCommands.back,
              move: NavCommands.moves.contains(key))) {
            return const CommandResult.error(HandoffCode.busy);
          }
          if (key == NavCommands.back) {
            if (host.backLeavesPlayer) {
              return const CommandResult.error(CompanionCode.inPlayer);
            }
            if (host.backLeavesApp) {
              return const CommandResult.error(CompanionCode.atRoot);
            }
          }
          return host.press(key)
              ? const CommandResult.ok()
              : const CommandResult.error(CommandError.failed);
        },
      ),
    ];
