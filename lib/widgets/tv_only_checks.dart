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
//
// También lo delicado de «Mi grupo» (`GroupSensitive`): el código para otro
// aparato mío y las confirmaciones de traspasar, quitar un aparato, expulsar
// y borrar el grupo, las abra quien las abra.
import '../design/design.dart';
import '../screens/groups/group_sensitive.dart';
import '../services/commands/tv_only_prompts.dart';

/// Una confirmación con botón destructivo abierta por una orden del asistente.
bool _destructive() => RensiDestructivePrompts.open;

const _checks = <bool Function()>[_destructive];

/// El asa de la pregunta solo-TV abierta por «Mi grupo» (el código para otro
/// aparato mío y las confirmaciones de traspasar, quitar, expulsar y borrar el
/// grupo): `GroupSensitive` avisa sin argumentos y `TvOnlyPrompts` da y pide
/// un asa, así que se guarda aquí. Una sola: `GroupSensitive` ya cuenta y
/// solo avisa al pasar de cero a una y de una a cero.
Object? _groupPrompt;

void _groupEnter() {
  _groupLeave(); // por si quedó un asa vieja (p. ej. tras `TvOnlyPrompts.reset`)
  _groupPrompt = TvOnlyPrompts.enter('grupo: código o confirmación delicada');
}

void _groupLeave() {
  final handle = _groupPrompt;
  _groupPrompt = null;
  if (handle != null) TvOnlyPrompts.leave(handle);
}

/// Se llama al arrancar (main.dart). Repetirla no las duplica.
void installTvOnlyChecks() {
  RensiDestructivePrompts.tvOnly = () => TvOnlyPrompts.originating;
  // Lo delicado de «Mi grupo» solo se contesta delante de este aparato: ni el
  // mando del móvil ni ninguna orden de fuera lo pulsan mientras esté abierto.
  GroupSensitive.onEnter = _groupEnter;
  GroupSensitive.onLeave = _groupLeave;
  for (final check in _checks) {
    if (!TvOnlyPrompts.checks.contains(check)) TvOnlyPrompts.checks.add(check);
  }
}
