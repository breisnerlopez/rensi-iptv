// Lo que la app apunta en `TvOnlyPrompts.checks`: preguntas que solo se
// contestan delante de la TV, con su mando. Mientras haya una en pantalla, ni
// el mando del móvil (`CastRemoteInput`) ni ninguna orden que maneje la
// pantalla desde fuera (`yieldsToPrompts`) pulsan o escriben, y el móvil
// recibe «Contesta en la TV».
//
// Son solo-TV, las abra quien las abra: el código de emparejar, «¿Recibir la
// configuración?», las preguntas del asistente, toda confirmación con botón
// destructivo (`showRensiDialog`), todo teclado del PIN parental (pedirlo,
// ponerlo o cambiarlo) y la app cerrada con su PIN. Las zonas delicadas
// (`TvOnlyGuard`: listas y cuentas, PIN y parental, aparatos, copia y
// restaurar) dejan al móvil moverse y salir, nada más. La lista la fija
// test/security/tv_only_structure_test.dart.
//
// También lo delicado de «Mi grupo» (`GroupSensitive`): el código para otro
// aparato mío y las confirmaciones de traspasar, quitar un aparato, expulsar
// y borrar el grupo, las abra quien las abra.
import '../design/design.dart';
import '../screens/groups/group_sensitive.dart';
import '../services/app_lock.dart';
import '../services/commands/tv_only_prompts.dart';

/// Una confirmación con botón destructivo, la abra quien la abra.
bool _destructive() => RensiDestructivePrompts.open;

/// La app cerrada con su PIN: la pantalla de bloqueo solo la abre quien está
/// delante.
bool _appLocked() => AppLock.locked.value;

const _checks = <bool Function()>[_destructive, _appLocked];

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
  // Lo delicado de «Mi grupo» solo se contesta delante de este aparato: ni el
  // mando del móvil ni ninguna orden de fuera lo pulsan mientras esté abierto.
  GroupSensitive.onEnter = _groupEnter;
  GroupSensitive.onLeave = _groupLeave;
  for (final check in _checks) {
    if (!TvOnlyPrompts.checks.contains(check)) TvOnlyPrompts.checks.add(check);
  }
}
