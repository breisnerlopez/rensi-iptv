// Lo que la app apunta en `TvOnlyPrompts.checks`: preguntas que ya existían y
// que solo se contestan delante de la TV, con su mando. Mientras haya una en
// pantalla, ni el mando del móvil (`CastRemoteInput`) ni ninguna orden que
// maneje la pantalla desde fuera (`yieldsToPrompts`) pulsan o escriben.
//
// Las preguntas nuevas con un principio y un final claros usan
// `TvOnlyPrompts.enter/leave` (el código de emparejar, «¿Recibir la
// configuración?», las confirmaciones del asistente). Aquí va lo que se abre
// desde muchos sitios.
import '../design/design.dart';
import '../services/app_lock.dart';
import '../services/commands/tv_only_prompts.dart';
import 'parental_pin_dialog.dart';

/// El PIN parental, lo pida quien lo pida.
bool _parentalPin() => ParentalPinPrompt.open;

/// La app cerrada con su PIN: la pantalla de bloqueo es un teclado de PIN.
bool _appLocked() => AppLock.locked.value;

/// Una confirmación con botón destructivo («Borrar», «Restaurar», «Quitar»):
/// lo que no se deshace lo acepta quien está delante.
bool _destructive() => RensiDestructivePrompts.open;

const _checks = <bool Function()>[_parentalPin, _appLocked, _destructive];

/// Se llama al arrancar (main.dart). Repetirla no las duplica.
void installTvOnlyChecks() {
  for (final check in _checks) {
    if (!TvOnlyPrompts.checks.contains(check)) TvOnlyPrompts.checks.add(check);
  }
}
