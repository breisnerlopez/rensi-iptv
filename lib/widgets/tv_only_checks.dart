// Lo que la app apunta en `TvOnlyPrompts.checks`: preguntas que solo se
// contestan delante de la TV, con su mando. Mientras haya una en pantalla, ni
// el mando del móvil (`CastRemoteInput`) ni ninguna orden que maneje la
// pantalla desde fuera (`yieldsToPrompts`) pulsan o escriben, y el móvil
// recibe «Contesta en la TV».
//
// Son solo-TV las preguntas que ORIGINA el asistente: su confirmación y el
// PIN o la confirmación destructiva que la app abra como consecuencia de una
// orden suya (`TvOnlyPrompts.originate`), además del código de emparejar y
// «¿Recibir la configuración?». El PIN y las confirmaciones que abre la
// persona con su mando —también con el del móvil— se contestan como siempre.
import '../design/design.dart';
import '../services/commands/tv_only_prompts.dart';

/// Una confirmación con botón destructivo abierta por una orden del asistente.
bool _destructive() => RensiDestructivePrompts.open;

const _checks = <bool Function()>[_destructive];

/// Se llama al arrancar (main.dart). Repetirla no las duplica.
void installTvOnlyChecks() {
  RensiDestructivePrompts.tvOnly = () => TvOnlyPrompts.originating;
  for (final check in _checks) {
    if (!TvOnlyPrompts.checks.contains(check)) TvOnlyPrompts.checks.add(check);
  }
}
