// Las dos marcas con las que una pantalla de la TV dice cómo se deja manejar
// desde fuera (el móvil o la página, con `nav.key` y `text.*`).
//
// Por defecto: las pantallas corrientes se recorren; todo lo emergente
// (diálogos, paneles, menús) es una pregunta a quien está delante y contesta
// `busy`. Las marcas son las dos excepciones, y se ponen EN EL SITIO:
//
//  * [TvOnlyScreen]: esta pantalla concede permisos, guarda claves o borra:
//    solo se maneja con el mando de la TV.
//  * [RemoteNavigable]: este panel emergente ni concede ni destruye nada
//    (elegir pista, día de la guía, «Enviar a…»): sí se recorre desde fuera.
//
// El registro es uno solo: `TvOnlyPrompts` (`text_commands.dart`).
import 'package:flutter/widgets.dart';

import '../../services/commands/areas/text_commands.dart' show TvOnlyPrompts;

/// Pantalla que solo se maneja delante de la TV. Mientras esté montada (y
/// también con lo que se abra encima desde ella), las teclas de fuera
/// contestan `busy`, salvo «atrás», que solo sirve para salir.
class TvOnlyScreen extends StatefulWidget {
  const TvOnlyScreen({
    super.key,
    required this.reason,
    required this.child,
    this.allowsText = false,
    this.whileFocused = false,
  });

  /// Para el registro y las pruebas (`conectar-movil`, `parental`…).
  final String reason;
  final Widget child;

  /// Un formulario: desde fuera se puede escribir en el campo que enfocó
  /// quien está delante de la TV, pero no moverse, ni enviarlo, ni guardarlo.
  final bool allowsText;

  /// La marca solo cuenta mientras el foco esté dentro: para un trozo de una
  /// pantalla (un apartado de Ajustes) por el que se puede pasar de largo.
  final bool whileFocused;

  @override
  State<TvOnlyScreen> createState() => _TvOnlyScreenState();
}

class _TvOnlyScreenState extends State<TvOnlyScreen> {
  Object? _handle;

  void _set(bool on) {
    if (on == (_handle != null)) return;
    if (on) {
      _handle = TvOnlyPrompts.enterScreen(widget.reason,
          allowsText: widget.allowsText);
    } else {
      TvOnlyPrompts.leave(_handle!);
      _handle = null;
    }
  }

  @override
  void initState() {
    super.initState();
    if (!widget.whileFocused) _set(true);
  }

  @override
  void dispose() {
    _set(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.whileFocused) return widget.child;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: _set,
      child: widget.child,
    );
  }
}

/// Panel emergente que sí se recorre desde fuera. Va dentro del `builder`
/// del panel. Solo para lo que ni concede ni destruye nada.
class RemoteNavigable extends StatefulWidget {
  const RemoteNavigable({super.key, required this.child});

  final Widget child;

  @override
  State<RemoteNavigable> createState() => _RemoteNavigableState();
}

class _RemoteNavigableState extends State<RemoteNavigable> {
  Route<Object?>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (identical(route, _route)) return;
    _forget();
    _route = route;
    if (route != null) TvOnlyPrompts.navigable.add(route);
  }

  void _forget() {
    final route = _route;
    if (route != null) TvOnlyPrompts.navigable.remove(route);
    _route = null;
  }

  @override
  void dispose() {
    _forget();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
