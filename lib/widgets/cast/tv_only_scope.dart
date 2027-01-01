// Una parte de la pantalla que solo maneja quien está delante de la TV: lo
// que decide quién entra y qué puede (interruptores de «Conectar el móvil» y
// de «Enviar a otro aparato», permisos por aparato, «Olvidar»). Mientras está
// montada, las órdenes del móvil y de la página que mueven o escriben
// contestan `busy` (registro `TvOnlyPrompts` de las órdenes de texto).
import 'package:flutter/widgets.dart';

import '../../services/commands/areas/text_commands.dart' show TvOnlyPrompts;

class TvOnlyScope extends StatefulWidget {
  const TvOnlyScope({super.key, required this.reason, required this.child});

  /// Para el registro (`conectar-movil`, `ajustes-enviar`).
  final String reason;
  final Widget child;

  @override
  State<TvOnlyScope> createState() => _TvOnlyScopeState();
}

class _TvOnlyScopeState extends State<TvOnlyScope> {
  late final Object _handle = TvOnlyPrompts.enter(widget.reason);

  @override
  void initState() {
    super.initState();
    _handle; // se apunta al montarse, no al primer uso
  }

  @override
  void dispose() {
    TvOnlyPrompts.leave(_handle);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
