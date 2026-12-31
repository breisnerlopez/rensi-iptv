import 'package:rensi_iptv/input/rensi_action.dart';

/// Lo que hace una tecla en un contexto: pulsación corta y mantenida.
class KeyBinding {
  const KeyBinding(this.short, {this.long = RensiAction.none})
      : inherits = false;
  const KeyBinding._inherit()
      : short = RensiAction.none,
        long = RensiAction.none,
        inherits = true;

  /// El contexto no redefine la tecla: vale la tabla global.
  static const inherit = KeyBinding._inherit();

  /// Declarada a propósito sin acción.
  static const unassigned = KeyBinding(RensiAction.none);

  /// La atiende el sistema.
  static const system = KeyBinding(RensiAction.system);

  final RensiAction short;
  final RensiAction long;
  final bool inherits;

  RensiAction of(KeyPress press) => press == KeyPress.short ? short : long;
}
