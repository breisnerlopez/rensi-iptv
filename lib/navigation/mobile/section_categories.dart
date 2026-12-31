import 'package:flutter/widgets.dart';

/// Quién abre la lista de categorías de una sección cuando se toca su pestaña
/// estando ya arriba del todo. El armazón pregunta del último registrado al
/// primero, igual que con ATRÁS (`SectionBackController`).
class SectionCategoriesController {
  final List<_SectionCategoriesState> _handlers = [];

  /// True si la sección ha abierto sus categorías.
  bool open() {
    for (final h in _handlers.reversed.toList()) {
      final open = h.widget.onOpen;
      if (h.mounted && open != null) {
        open();
        return true;
      }
    }
    return false;
  }
}

/// Pone un [SectionCategoriesController] al alcance de una sección.
class SectionCategoriesScope extends InheritedWidget {
  const SectionCategoriesScope(
      {super.key, required this.controller, required super.child});

  final SectionCategoriesController controller;

  @override
  bool updateShouldNotify(SectionCategoriesScope old) =>
      old.controller != controller;
}

/// Lo pone la sección que tiene categorías. [onOpen] nulo = ahora mismo ya están
/// a la vista (panel fijo de la tableta) o no hay. Fuera del armazón no hace
/// nada.
class SectionCategories extends StatefulWidget {
  const SectionCategories(
      {super.key, required this.onOpen, required this.child});

  final VoidCallback? onOpen;
  final Widget child;

  @override
  State<SectionCategories> createState() => _SectionCategoriesState();
}

class _SectionCategoriesState extends State<SectionCategories> {
  SectionCategoriesController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = context
        .dependOnInheritedWidgetOfExactType<SectionCategoriesScope>()
        ?.controller;
    if (next == _controller) return;
    _controller?._handlers.remove(this);
    _controller = next;
    next?._handlers.add(this);
  }

  @override
  void dispose() {
    _controller?._handlers.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Sube al principio todo lo que se desplaza en vertical bajo [root]. Devuelve
/// false si ya estaba arriba.
///
/// Se mira el árbol en vez de pedir a cada sección su `ScrollController`: así
/// vale para todas, también las que lo tienen interno.
bool scrollSectionToTop(BuildContext root, {Duration duration = Duration.zero}) {
  var moved = false;
  void visit(Element e) {
    if (e is StatefulElement && e.state is ScrollableState) {
      final s = e.state as ScrollableState;
      if (axisDirectionToAxis(s.axisDirection) == Axis.vertical &&
          s.position.hasPixels &&
          s.position.hasViewportDimension) {
        final p = s.position;
        if (p.pixels > p.minScrollExtent + 1) {
          moved = true;
          // Desde la fila 5.000 no se recorre el catálogo entero (pediría todas
          // sus páginas): se salta cerca y solo se anima el final.
          final near = p.minScrollExtent + p.viewportDimension * 2;
          if (p.pixels > near) p.jumpTo(near);
          if (duration == Duration.zero) {
            p.jumpTo(p.minScrollExtent);
          } else {
            p.animateTo(p.minScrollExtent,
                duration: duration, curve: Curves.easeOutCubic);
          }
        }
      }
    }
    e.visitChildElements(visit);
  }

  root.visitChildElements(visit);
  return moved;
}
