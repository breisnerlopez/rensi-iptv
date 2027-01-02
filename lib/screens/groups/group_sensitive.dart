import 'package:flutter/widgets.dart';

/// Lo que solo debe verse en ESTE aparato, delante de quien lo maneja: el
/// código para otro aparato mío (es una llave de mi sitio), y las
/// confirmaciones de traspasar, quitar, expulsar y borrar el grupo. Mientras
/// haya algo así en pantalla, la app no debe dejar que se conteste o se vea
/// desde fuera (mando a distancia por la red, pantalla enviada, etc.).
///
/// Es la puerta hacia `TvOnlyPrompts.enter/leave` del servicio de control
/// (`lib/services/commands/tv_only_prompts.dart`). La enchufa, una vez al
/// arrancar, `installTvOnlyChecks()` (`lib/widgets/tv_only_checks.dart`, que
/// `main` llama): un adaptador que guarda el asa que `TvOnlyPrompts.enter`
/// devuelve y `leave` pide. Lo demuestra
/// `test/screens/groups/group_sensitive_tv_only_test.dart`.
///
/// Sin nadie enchufado no hace nada. Cada [enter] lleva su [leave]; se avisa
/// fuera solo al pasar de cero a una y de una a cero.
abstract final class GroupSensitive {
  static VoidCallback? onEnter;
  static VoidCallback? onLeave;

  static int _open = 0;

  /// Cuántas hay abiertas ahora.
  static int get open => _open;

  static void enter() {
    if (++_open == 1) onEnter?.call();
  }

  static void leave() {
    if (_open > 0 && --_open == 0) onLeave?.call();
  }

  /// Mientras dura [body] (un diálogo de confirmación y lo que desencadena).
  static Future<T> during<T>(Future<T> Function() body) async {
    enter();
    try {
      return await body();
    } finally {
      leave();
    }
  }

  @visibleForTesting
  static void reset() {
    _open = 0;
    onEnter = null;
    onLeave = null;
  }
}

/// Marca [child] como sensible mientras esté montado.
class GroupSensitiveScope extends StatefulWidget {
  const GroupSensitiveScope({super.key, required this.child});
  final Widget child;

  @override
  State<GroupSensitiveScope> createState() => _GroupSensitiveScopeState();
}

class _GroupSensitiveScopeState extends State<GroupSensitiveScope> {
  @override
  void initState() {
    super.initState();
    GroupSensitive.enter();
  }

  @override
  void dispose() {
    GroupSensitive.leave();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
