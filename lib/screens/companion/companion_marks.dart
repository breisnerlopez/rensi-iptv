// Las dos marcas con las que una pantalla de la TV dice cómo se deja manejar
// desde fuera (el móvil o la página, con `nav.key` y `text.*`).
//
// Por defecto: las pantallas corrientes se recorren; todo lo emergente
// (diálogos, paneles, menús) es una pregunta a quien está delante y contesta
// `busy`. Las marcas son las dos excepciones, y se ponen EN EL SITIO:
//
//  * [TvOnlyScreen]: esta pantalla concede permisos, guarda claves o borra:
//    solo se maneja con el mando de la TV.
//  * [remoteNavigable] (o [RemoteNavigable] dentro del `builder`): esta
//    ventana emergente ni concede ni destruye nada (elegir día de la guía,
//    ordenar, «Enviar a…»): sí se recorre desde fuera.
//
// `test/screens/companion/remote_popups_guard_test.dart` enumera todas las
// ventanas emergentes de `lib/` y exige una decisión para cada una.
//
// El registro es `TvOnlyScreens` (`tv_only_screens.dart`); el de las preguntas,
// `TvOnlyPrompts`, es de la base.
import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../services/commands/areas/tv_only_screens.dart';

/// Pantalla que solo se maneja delante de la TV. Mientras SE VEA (también con
/// un diálogo o un panel abierto encima desde ella), las teclas de fuera
/// contestan `busy`, salvo «atrás», que solo sirve para salir.
///
/// Cuenta lo que se ve, no lo montado: una sección que el armazón deja
/// montada pero oculta, o una pantalla tapada por otra página, no cierra
/// nada (se sabe por `Visibility`, lo oculto por el armazón, y por
/// `TickerMode`, apagado bajo una página opaca y encendido bajo un emergente).
class TvOnlyScreen extends StatefulWidget {
  const TvOnlyScreen({
    super.key,
    required this.reason,
    required this.child,
    this.allowsText = false,
    this.whileFocused = false,
    this.enabled = true,
    this.action = false,
  });

  /// UNA fila o botón que desde fuera no se pulsa (descargar, abrir en otra
  /// app, refrescar la guía): con el foco encima, OK contesta `busy`; la
  /// cruceta y «atrás» pasan, para seguir de largo.
  const TvOnlyScreen.action({
    super.key,
    required this.reason,
    required this.child,
    this.enabled = true,
  })  : allowsText = false,
        whileFocused = true,
        action = true;

  /// Para el registro y las pruebas (`conectar-movil`, `parental`…).
  final String reason;
  final Widget child;

  /// Un formulario: desde fuera se puede escribir en el campo que enfocó
  /// quien está delante de la TV, pero no moverse, ni enviarlo, ni guardarlo.
  final bool allowsText;

  /// La marca solo cuenta mientras el foco esté dentro: para un trozo de una
  /// pantalla (un apartado de Ajustes) por el que se puede pasar de largo.
  final bool whileFocused;

  /// false = no marca nada (misma forma de árbol: para un panel cuyo
  /// contenido cambia entre apartados que sí y que no).
  final bool enabled;

  /// Ver [TvOnlyScreen.action].
  final bool action;

  @override
  State<TvOnlyScreen> createState() => _TvOnlyScreenState();
}

class _TvOnlyScreenState extends State<TvOnlyScreen> {
  Object? _handle;
  bool _focused = false;

  /// El foco estaba dentro cuando se abrió algo encima (un selector): sigue
  /// contando hasta que esta pantalla vuelva a ser la de arriba.
  bool _held = false;

  /// Se ve: ni oculta por el armazón ni tapada por otra página.
  bool _shown = true;

  void _sync() => _set(widget.whileFocused ? _focused || _held : true);

  void _set(bool on) {
    on = on && widget.enabled && _shown;
    if (on == (_handle != null)) return;
    if (on) {
      _handle = TvOnlyScreens.enter(widget.reason,
          allowsText: widget.allowsText, action: widget.action);
    } else {
      TvOnlyScreens.leave(_handle!);
      _handle = null;
    }
  }

  bool get _covered => !(ModalRoute.of(context)?.isCurrent ?? true);

  void _onFocus(bool focused) {
    if (!focused && _focused && _covered) _held = true;
    if (focused) _held = false;
    _focused = focused;
    _set(_focused || _held);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _shown = TickerMode.of(context) && Visibility.of(context);
    if (!widget.whileFocused) return _sync();
    if (_covered) {
      // Algo se abre encima con el foco dentro: se retiene desde ya, sin
      // esperar a que el foco salte a lo nuevo.
      if (_focused) _held = true;
    } else if (_held && !_focused) {
      _held = false;
    }
    _set(_focused || _held);
  }

  @override
  void didUpdateWidget(TvOnlyScreen old) {
    super.didUpdateWidget(old);
    if (old.reason != widget.reason || old.allowsText != widget.allowsText) {
      _set(false);
    }
    _sync();
  }

  @override
  void dispose() {
    if (_handle != null) TvOnlyScreens.leave(_handle!);
    _handle = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.whileFocused) return widget.child;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: _onFocus,
      child: widget.child,
    );
  }
}

Route<Object?>? _topOf(NavigatorState nav) {
  Route<Object?>? top;
  nav.popUntil((r) {
    top = r;
    return true;
  });
  return top;
}

/// Abre con [open] una ventana emergente (diálogo, panel, menú, hoja) que sí
/// se recorre desde fuera, y la apunta mientras esté abierta:
///
/// ```dart
/// final day = await remoteNavigable(
///     context, () => showRensiChoice<DateTime>(context, …));
/// ```
///
/// Solo para lo que ni concede ni destruye nada. Sin esto, lo emergente es
/// una pregunta a quien está delante de la TV y las teclas de fuera contestan
/// `busy`.
Future<T> remoteNavigable<T>(BuildContext context, Future<T> Function() open) {
  final nav = Navigator.maybeOf(context, rootNavigator: true);
  final before = nav == null ? null : _topOf(nav);
  final future = open();
  if (nav == null) return future;
  Route<Object?>? marked;
  var closed = false;
  void mark() {
    if (marked != null || closed || !nav.mounted) return;
    final top = _topOf(nav);
    if (top is PopupRoute && !identical(top, before)) {
      marked = top;
      TvOnlyScreens.navigable.add(top);
    }
  }

  mark();
  // Por si quien abre espera algo antes de poner la ruta.
  if (marked == null) scheduleMicrotask(mark);
  void forget() {
    closed = true;
    final route = marked;
    if (route != null) TvOnlyScreens.navigable.remove(route);
  }

  unawaited(future.then<void>((_) => forget(), onError: (_) => forget()));
  return future;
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
    if (route != null) TvOnlyScreens.navigable.add(route);
  }

  void _forget() {
    final route = _route;
    if (route != null) TvOnlyScreens.navigable.remove(route);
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
