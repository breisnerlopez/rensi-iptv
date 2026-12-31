// El foco de Rensi (decisión D-01): UN color (crema) y dos formas.
//
//  - PLACA (`RensiFocusKind.plate`): elementos de texto — fila, botón, chip,
//    tecla. Relleno crema del tamaño exacto; el contenido pasa a tinta oscura.
//  - ANILLO (`RensiFocusKind.ring`): elementos de imagen — póster, miniatura,
//    logo. 3 dp de crema separados 2 dp de la imagen.
//
// Nada se escala ni se mueve al enfocar. Piezas:
//  - RensiFocusable: elemento enfocable completo (OK, OK largo, MENU, toque).
//  - RensiFocusFrame: solo el dibujo, para hijos que ya traen su propio foco
//    (TextField, widgets de Material).
//  - RensiTone: colores de texto/icono correctos según haya placa o no.
//  - RensiReveal / RensiFocusSection: cómo se desplaza la página al enfocar.
//  - RensiTraversalPolicy: recorrido de cruceta (incluido ya en RensiScreen).
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/rensi_key_pace.dart';
import 'package:rensi_iptv/design/rensi_focus_memory.dart';
import 'package:rensi_iptv/design/rensi_tokens.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

enum RensiFocusKind { plate, ring }

/// Medidas del foco.
abstract final class RensiFocusSpec {
  static const double ringWidth = 3;
  static const double ringGap = 2;

  /// Lo que un anillo ocupa por cada lado de la imagen, SIEMPRE reservado en
  /// TV: un póster de 110 dp mide 120 de ancho como widget. Para alinear la
  /// imagen con el margen, resta esto al margen; entre tarjetas deja
  /// `RensiMetrics.cardGap - 2 * ringReserve`.
  static const double ringReserve = ringWidth + ringGap;

  /// Filo oscuro por FUERA del anillo: con el hueco oscuro de dentro, la crema
  /// queda entre dos líneas oscuras y se ve también sobre blanco.
  static const double ringEdge = 1;

  /// ¿Debe verse el foco? En TV siempre; en móvil/tableta, solo si se navega con
  /// teclado o mando.
  static bool shows(BuildContext context) =>
      ResponsiveHelper.isTenFoot(context) ||
      FocusManager.instance.highlightMode == FocusHighlightMode.traditional;

  /// Pinta el anillo de TV dentro de [outer], que incluye [ringReserve].
  static void paintRing(Canvas canvas, RRect outer,
      {required Color ring, required Color dark, double opacity = 1}) {
    void stroke(double inset, double width, Color color) => canvas.drawRRect(
          outer.deflate(inset),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = width
            ..color = color.withValues(alpha: color.a * opacity),
        );
    stroke(-ringEdge / 2, ringEdge, dark);
    // Medio punto de solape: sin él asoma el fondo entre las dos líneas.
    stroke(ringWidth + ringGap / 2 - 0.25, ringGap + 0.5, dark);
    stroke(ringWidth / 2, ringWidth, ring);
  }

  /// Anillo en móvil/tableta con teclado o mando.
  static const double touchRingWidth = 2;

  /// Barra de brasa: la marca de «estás aquí».
  static const Size emberVertical = Size(3, 20);
  static const Size emberHorizontal = Size(24, 3);

  static double reserveOf(BuildContext context) =>
      ResponsiveHelper.isTenFoot(context) ? ringReserve : 0;
}

/// Colores de texto e iconos en el punto actual. Dentro de una placa enfocada
/// son tintas oscuras; fuera, los del tema. TODO componente los lee de aquí.
@immutable
class RensiToneData {
  const RensiToneData({
    required this.primary,
    required this.secondary,
    required this.tertiary,
    required this.accent,
    required this.gold,
    required this.focused,
    required this.onPlate,
  });

  factory RensiToneData.resting(RensiColors c, {bool focused = false}) =>
      RensiToneData(
        primary: c.text,
        secondary: c.text2,
        tertiary: c.text3,
        accent: c.accentText,
        gold: c.gold,
        focused: focused,
        onPlate: false,
      );

  factory RensiToneData.plate(RensiColors c) => RensiToneData(
        primary: c.onFocus,
        secondary: c.onFocus2,
        tertiary: c.onFocus2,
        accent: c.onFocusAccent,
        gold: c.goldInk,
        focused: true,
        onPlate: true,
      );

  /// Texto deshabilitado: todo apagado.
  factory RensiToneData.disabled(RensiColors c) => RensiToneData(
        primary: c.textDisabled,
        secondary: c.textDisabled,
        tertiary: c.textDisabled,
        accent: c.textDisabled,
        gold: c.textDisabled,
        focused: false,
        onPlate: false,
      );

  final Color primary, secondary, tertiary, accent, gold;

  /// El elemento tiene el foco visible (en placa o en anillo).
  final bool focused;

  /// Se está pintando ENCIMA de la placa crema.
  final bool onPlate;

  @override
  bool operator ==(Object other) =>
      other is RensiToneData &&
      other.primary == primary &&
      other.secondary == secondary &&
      other.tertiary == tertiary &&
      other.accent == accent &&
      other.gold == gold &&
      other.focused == focused &&
      other.onPlate == onPlate;

  @override
  int get hashCode => Object.hash(
      primary, secondary, tertiary, accent, gold, focused, onPlate);
}

/// Publica un [RensiToneData] y lo aplica también a `DefaultTextStyle` e
/// `IconTheme`, así un `Text` o un `Icon` sin color ya salen bien.
class RensiTone extends StatelessWidget {
  const RensiTone({super.key, required this.data, required this.child});

  final RensiToneData data;
  final Widget child;

  static RensiToneData of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_ToneScope>()?.data ??
      RensiToneData.resting(RensiColors.of(context));

  @override
  Widget build(BuildContext context) => _ToneScope(
        data: data,
        child: DefaultTextStyle.merge(
          style: TextStyle(color: data.primary),
          child: IconTheme.merge(
            data: IconThemeData(color: data.primary),
            child: child,
          ),
        ),
      );
}

class _ToneScope extends InheritedWidget {
  const _ToneScope({required this.data, required super.child});
  final RensiToneData data;

  @override
  bool updateShouldNotify(_ToneScope old) => old.data != data;
}

// ---------------------------------------------------------------------------
// Desplazamiento al enfocar
// ---------------------------------------------------------------------------

/// Qué hace la página cuando el elemento recibe el foco.
@immutable
sealed class RensiReveal {
  const RensiReveal();

  /// Nada: lo gestiona la pantalla.
  const factory RensiReveal.none() = RensiRevealNone;

  /// Lo mínimo para que se vea entero dentro de la zona segura.
  const factory RensiReveal.minimal() = RensiRevealMinimal;

  /// Deja el borde superior a [y] dp del borde superior de la PANTALLA.
  /// En horizontal, lo mínimo.
  const factory RensiReveal.anchorTop(double y) = RensiRevealAnchorTop;

  /// Lleva la caja de [context] a la vista según esta política.
  void apply(BuildContext context, {bool horizontalOnly = false});
}

class RensiRevealNone extends RensiReveal {
  const RensiRevealNone();
  @override
  void apply(BuildContext context, {bool horizontalOnly = false}) {}
}

class RensiRevealMinimal extends RensiReveal {
  const RensiRevealMinimal();
  @override
  void apply(BuildContext context, {bool horizontalOnly = false}) =>
      _reveal(context, null, horizontalOnly);
}

class RensiRevealAnchorTop extends RensiReveal {
  const RensiRevealAnchorTop(this.y);
  final double y;
  @override
  void apply(BuildContext context, {bool horizontalOnly = false}) =>
      _reveal(context, y, horizontalOnly);
}

/// Recorre los contenedores desplazables de dentro afuera. Compara contra la
/// pantalla MENOS la zona segura, no contra el contenedor más cercano: un
/// póster cortado por el borde inferior de la página se ve «entero» dentro de
/// su carril horizontal.
void _reveal(BuildContext context, double? anchorTop, bool horizontalOnly) {
  final target = context.findRenderObject();
  if (target is! RenderBox || !target.attached || !target.hasSize) return;
  final screen = MediaQuery.sizeOf(context);
  final m = RensiMetrics.of(context);
  // El anillo puede entrar en la zona segura los 5 dp que tiene reservados.
  final bleed = m.isTv ? RensiFocusSpec.ringReserve : 0.0;
  final safe = m.isTv
      ? Rect.fromLTRB(m.marginH - bleed, m.marginV - bleed,
          screen.width - m.marginH + bleed, screen.height - m.marginV + bleed)
      : Offset.zero & screen;
  final duration = RensiKeyRepeat.active
      ? Duration.zero
      : RensiMotion.resolve(context, RensiMotion.scroll);

  var anchored = false;
  var scrollable = Scrollable.maybeOf(context);
  while (scrollable != null) {
    final position = scrollable.position;
    final direction = scrollable.axisDirection;
    final vertical = axisDirectionToAxis(direction) == Axis.vertical;
    final viewport = _viewportOf(target, scrollable);
    if (viewport is RenderBox &&
        position.hasContentDimensions &&
        !(vertical && horizontalOnly)) {
      final box = viewport as RenderBox;
      final port = box.localToGlobal(Offset.zero) & box.size;
      final before = switch (direction) {
        AxisDirection.down => safe.top - port.top,
        AxisDirection.up => port.bottom - safe.bottom,
        AxisDirection.right => safe.left - port.left,
        AxisDirection.left => port.right - safe.right,
      };
      final after = switch (direction) {
        AxisDirection.down => port.bottom - safe.bottom,
        AxisDirection.up => safe.top - port.top,
        AxisDirection.right => port.right - safe.right,
        AxisDirection.left => safe.left - port.left,
      };
      final rv = viewport as RenderAbstractViewport;
      final inset = vertical ? 0.0 : RensiRevealInset._of(context);
      final lead = rv.getOffsetToReveal(target, 0).offset;
      final start = lead - math.max(inset, before);
      final end = rv.getOffsetToReveal(target, 1).offset + math.max(0, after);
      final now = position.pixels;

      double? to;
      if (vertical && anchorTop != null && !anchored) {
        anchored = true;
        to = lead - (anchorTop - port.top);
      } else {
        final fits = end <= start + precisionErrorTolerance;
        if (!fits) {
          // Más alto que la pantalla: manda el borde de abajo, donde una
          // sección tiene las tarjetas.
          to = end;
        } else if (now < end - precisionErrorTolerance) {
          to = end;
        } else if (now > start + precisionErrorTolerance) {
          to = start;
        }
      }
      if (to != null) {
        to = to.clamp(position.minScrollExtent, position.maxScrollExtent);
        if ((to - now).abs() > precisionErrorTolerance) {
          if (duration == Duration.zero) {
            position.jumpTo(to);
          } else {
            position.animateTo(to,
                duration: duration, curve: RensiMotion.enter);
          }
        }
      }
    }
    scrollable = Scrollable.maybeOf(scrollable.context);
  }
}

RenderAbstractViewport? _viewportOf(
    RenderObject target, ScrollableState scrollable) {
  final limit = scrollable.context.findRenderObject();
  RenderAbstractViewport? found;
  RenderObject? node = target;
  while (node != null && node != limit) {
    node = node.parent;
    if (node is RenderAbstractViewport) found = node;
  }
  return found;
}

/// Margen inicial de un carril: al retroceder, la tarjeta enfocada se detiene ahí,
/// alineada con su cabecera, y no contra el borde. `RensiCarousel` ya lo pone.
class RensiRevealInset extends InheritedWidget {
  const RensiRevealInset({
    super.key,
    required this.start,
    required super.child,
  });

  final double start;

  static double _of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<RensiRevealInset>()?.start ?? 0;

  @override
  bool updateShouldNotify(RensiRevealInset old) => old.start != start;
}

/// Un bloque (cabecera + carril, franja, grupo) que entra en pantalla como una
/// unidad cuando el foco entra en él. Dentro, los elementos solo desplazan en
/// horizontal.
class RensiFocusSection extends StatelessWidget {
  const RensiFocusSection({
    super.key,
    required this.child,
    this.reveal = const RensiReveal.minimal(),
    this.onFocusChange,
  });

  final Widget child;
  final RensiReveal reveal;

  /// El foco entra o sale del bloque.
  final ValueChanged<bool>? onFocusChange;

  static bool _isIn(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_SectionScope>() != null;

  @override
  Widget build(BuildContext context) => _SectionScope(
        child: Builder(
          builder: (context) => Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onFocusChange: (focused) {
              onFocusChange?.call(focused);
              if (focused && context.mounted) reveal.apply(context);
            },
            child: child,
          ),
        ),
      );
}

class _SectionScope extends InheritedWidget {
  const _SectionScope({required super.child});
  @override
  bool updateShouldNotify(_SectionScope oldWidget) => false;
}

// ---------------------------------------------------------------------------
// Recorrido
// ---------------------------------------------------------------------------

/// Sabe si el último evento de teclado es una REPETICIÓN (tecla mantenida). Con
/// repetición, el foco y el desplazamiento no se animan: se encolarían.
abstract final class RensiKeyRepeat {
  static int _users = 0;
  static bool _active = false;
  static KeyEvent? _event;

  static bool get active => _active;

  /// Dónde estaba el foco al bajar OK, mientras siga apretado.
  static FocusNode? _okOrigin;

  /// Última tecla que bajó y la pantalla en la que lo hizo.
  static PhysicalKeyboardKey? _lastDown;
  static PageStorageBucket? _downScreen;

  /// Cada ruta tiene el suyo. Se busca así, y no con `ModalRoute.of`, para no
  /// atar el widget enfocado a los cambios de su ruta.
  static PageStorageBucket? _screen() {
    final context = FocusManager.instance.primaryFocus?.context;
    return context == null || !context.mounted
        ? null
        : PageStorage.maybeOf(context);
  }

  static final Set<LogicalKeyboardKey> _arrows = {
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
  };

  static void _attach() {
    if (_users++ > 0) return;
    HardwareKeyboard.instance.addHandler(_onKey);
    FocusManager.instance.addEarlyKeyEventHandler(_onEarlyKey);
  }

  static void _detach() {
    if (--_users == 0) {
      HardwareKeyboard.instance.removeHandler(_onKey);
      FocusManager.instance.removeEarlyKeyEventHandler(_onEarlyKey);
      _okOrigin = null;
      _lastDown = null;
      _downScreen = null;
      _active = false;
    }
  }

  static bool _onKey(KeyEvent event) {
    _active = event is KeyRepeatEvent;
    _event = event;
    return false;
  }

  /// Un OK mantenido solo cuenta donde empezó. Si abrió una pantalla o un menú,
  /// sus repeticiones no pulsan lo que haya allí: los botones de Material las
  /// aceptan y la ficha recién abierta se ponía a reproducir sola.
  ///
  /// La cruceta mantenida acaba donde se pulsa otra tecla o se abre otra
  /// pantalla: OK con ABAJO apretado abre el título que se ve, sin que la
  /// rejilla baje otra fila ni la ficha empiece a recorrerse.
  static KeyEventResult _onEarlyKey(KeyEvent event) {
    if (event is KeyDownEvent) {
      _lastDown = event.physicalKey;
      _downScreen = _screen();
    } else if (event is KeyRepeatEvent && _arrows.contains(event.logicalKey)) {
      final now = _screen();
      final other = _lastDown != null && _lastDown != event.physicalKey;
      final moved =
          now != null && _downScreen != null && !identical(now, _downScreen);
      if (other || moved) return KeyEventResult.handled;
    }
    if (!_RensiFocusableState._ok.contains(event.logicalKey)) {
      return KeyEventResult.ignored;
    }
    final now = FocusManager.instance.primaryFocus;
    if (event is KeyDownEvent) {
      _okOrigin = now;
    } else if (event is KeyRepeatEvent &&
        _okOrigin != null &&
        !identical(now, _okOrigin)) {
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }
}

/// Recorrido de cruceta: geométrico y sin retorno circular, sin el salto de
/// desplazamiento que Flutter hace por su cuenta (de eso se ocupa
/// [RensiReveal]) y con un máximo de 12 movimientos por segundo al mantener.
class RensiTraversalPolicy extends ReadingOrderTraversalPolicy {
  RensiTraversalPolicy()
      : super(requestFocusCallback: (node,
            {alignmentPolicy, alignment, duration, curve}) {
          final target = _nearestRow(node);
          if (_blocked(target)) return;
          RensiFocusMemory.redirect(target).requestFocus();
        });

  /// Dirección en curso, solo mientras dura [inDirection].
  static TraversalDirection? _moving;
  static bool _rejected = false;

  /// Al subir o bajar, Flutter prefiere lo que está en la MISMA columna aunque
  /// quede dos filas más allá: desde la 6.ª tarjeta, un carril de una sola se
  /// saltaba. Aquí, si entre el origen y [found] hay una fila cuya BANDA (el
  /// carril o `Row` entero, no solo sus tarjetas) pasa por debajo del origen, el
  /// foco va a ella. Una columna vecina no cuenta: su banda no pasa por debajo.
  static FocusNode _nearestRow(FocusNode found) {
    final direction = _moving;
    final origin = FocusManager.instance.primaryFocus;
    final scope = origin?.nearestScope;
    if (origin == null ||
        scope == null ||
        origin == scope ||
        direction == null ||
        direction == TraversalDirection.left ||
        direction == TraversalDirection.right) {
      return found;
    }
    final down = direction == TraversalDirection.down;
    final from = origin.rect;
    final to = found.rect;
    const slack = 1.0;
    double gap(Rect r) => down ? r.top - from.bottom : from.top - r.bottom;
    final limit = gap(to) - slack;
    if (limit <= 0) return found;

    // Entre medias DEL TODO: ni solapa con el origen ni con el destino.
    bool between(Rect r) =>
        !r.isEmpty &&
        gap(r) >= -slack &&
        (down ? r.bottom <= to.top + slack : r.top >= to.bottom - slack);
    final rows = [
      for (final n in scope.traversalDescendants)
        if (n != found && n != origin && n.context != null && between(n.rect))
          n,
    ]..sort((a, b) => gap(a.rect).compareTo(gap(b.rect)));

    Rect? row;
    FocusNode? best;
    var bestDistance = double.infinity;
    for (final n in rows) {
      final r = n.rect;
      if (row != null && (r.center.dy < row.top || r.center.dy > row.bottom)) {
        continue;
      }
      final band = _bandOf(n);
      if (band.right <= from.left || band.left >= from.right) continue;
      row ??= r;
      final distance = (r.center.dx - from.center.dx).abs();
      if (distance < bestDistance) {
        bestDistance = distance;
        best = n;
      }
    }
    return best ?? found;
  }

  /// La caja más ancha que contiene a [node] sin ser mucho más alta que él: su
  /// carril, su `Row` o su `Wrap`.
  static Rect _bandOf(FocusNode node) {
    final own = node.rect;
    var band = own;
    RenderObject? box = node.context?.findRenderObject()?.parent;
    while (box != null) {
      if (box is RenderBox && box.hasSize) {
        if (box.size.height > own.height * 1.5) break;
        final r = MatrixUtils.transformRect(
            box.getTransformTo(null), Offset.zero & box.size);
        if (r.width > band.width) band = r;
      }
      box = box.parent;
    }
    return band;
  }

  static bool _blocked(FocusNode target) {
    final direction = _moving;
    if (direction == null) return false;
    final zone = RensiFocusZone._of(FocusManager.instance.primaryFocus?.context);
    if (zone == null || zone.widget.exits.contains(direction)) return false;
    var other = RensiFocusZone._of(target.context);
    while (other != null) {
      if (identical(other, zone)) return false;
      other = RensiFocusZone._of(other.context);
    }
    return _rejected = true;
  }

  @override
  bool inDirection(FocusNode currentNode, TraversalDirection direction) {
    final event = RensiKeyRepeat._event;
    if (event != null && RensiKeyPace.tooSoon(event)) return true;
    _moving = direction;
    _rejected = false;
    try {
      final moved = super.inDirection(currentNode, direction);
      if (!_rejected) return moved;
      // Flutter ya apuntó el movimiento en su historial: sin borrarlo, la
      // siguiente pulsación contraria se perdería.
      final scope = currentNode.nearestScope;
      if (scope != null) invalidateScopeData(scope);
      return true;
    } finally {
      _moving = null;
    }
  }
}

/// Zona de la que la cruceta solo sale por [exits]. Úsala en columnas y paneles
/// que conviven lado a lado: sin ella, ABAJO en el último elemento salta al
/// panel vecino si este tiene algo más abajo.
class RensiFocusZone extends StatefulWidget {
  const RensiFocusZone({
    super.key,
    required this.child,
    this.exits = const {TraversalDirection.left, TraversalDirection.right},
  });

  final Widget child;
  final Set<TraversalDirection> exits;

  static _RensiFocusZoneState? _of(BuildContext? context) =>
      context != null && context.mounted
          ? context.findAncestorStateOfType<_RensiFocusZoneState>()
          : null;

  @override
  State<RensiFocusZone> createState() => _RensiFocusZoneState();
}

class _RensiFocusZoneState extends State<RensiFocusZone> {
  @override
  Widget build(BuildContext context) => widget.child;
}

// ---------------------------------------------------------------------------
// Dibujo del foco
// ---------------------------------------------------------------------------

class _FocusVisual extends StatefulWidget {
  const _FocusVisual({
    required this.kind,
    required this.active,
    required this.pressed,
    required this.enabled,
    required this.selected,
    required this.ember,
    required this.fill,
    required this.tone,
    required this.radius,
    required this.circle,
    required this.child,
    this.footer,
  });

  final RensiFocusKind kind;
  final bool active, pressed, enabled, selected, ember, circle;
  final Color? fill;
  final RensiToneData? tone;
  final double radius;
  final Widget child;
  final Widget? footer;

  @override
  State<_FocusVisual> createState() => _FocusVisualState();
}

class _FocusVisualState extends State<_FocusVisual>
    with SingleTickerProviderStateMixin {
  late final AnimationController _alpha = AnimationController(
    vsync: this,
    duration: RensiMotion.focus,
    value: widget.active ? 1 : 0,
  );

  @override
  void didUpdateWidget(_FocusVisual old) {
    super.didUpdateWidget(old);
    if (old.active == widget.active) return;
    if (!widget.active || RensiKeyRepeat.active || RensiMotion.reduced(context)) {
      _alpha.value = widget.active ? 1 : 0;
    } else {
      _alpha.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _alpha.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final tenFoot = ResponsiveHelper.isTenFoot(context);
    final onPlate =
        widget.kind == RensiFocusKind.plate && widget.active && tenFoot;
    final tone = !widget.enabled
        ? RensiToneData.disabled(c)
        : onPlate
            ? RensiToneData.plate(c)
            : widget.tone ??
                RensiToneData.resting(c, focused: widget.active);

    final painter = _FocusPainter(
      alpha: _alpha,
      kind: widget.kind,
      tenFoot: tenFoot,
      focusColor: tenFoot ? c.focus : c.accentText,
      ringGapColor: c.bg,
      pressed: widget.pressed,
      fill: widget.enabled ? widget.fill : null,
      // En claro los rellenos casi no se separan del fondo: llevan filo.
      edge: widget.enabled &&
              widget.fill != null &&
              c.brightness == Brightness.light
          ? c.hairline
          : null,
      ember: widget.selected && widget.ember
          ? (onPlate ? c.onFocusAccent : c.accent)
          : null,
      radius: widget.radius,
      circle: widget.circle,
      rtl: Directionality.maybeOf(context) == TextDirection.rtl,
      foreground: false,
    );

    Widget content = CustomPaint(
      painter: painter,
      foregroundPainter: painter.asForeground(),
      child: widget.kind == RensiFocusKind.ring && tenFoot
          ? Padding(
              padding: const EdgeInsets.all(RensiFocusSpec.ringReserve),
              child: widget.child,
            )
          : widget.child,
    );
    content = RepaintBoundary(child: content);
    if (widget.footer != null) {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [content, widget.footer!],
      );
    }
    return RensiTone(data: tone, child: content);
  }
}

class _FocusPainter extends CustomPainter {
  _FocusPainter({
    required this.alpha,
    required this.kind,
    required this.tenFoot,
    required this.focusColor,
    required this.ringGapColor,
    required this.pressed,
    required this.fill,
    required this.edge,
    required this.ember,
    required this.radius,
    required this.circle,
    required this.rtl,
    required this.foreground,
  }) : super(repaint: alpha);

  final Animation<double> alpha;
  final RensiFocusKind kind;
  final bool tenFoot, pressed, circle, rtl, foreground;
  final Color focusColor, ringGapColor;
  final Color? fill, edge, ember;
  final double radius;

  _FocusPainter asForeground() => _FocusPainter(
        alpha: alpha,
        kind: kind,
        tenFoot: tenFoot,
        focusColor: focusColor,
        ringGapColor: ringGapColor,
        pressed: pressed,
        fill: fill,
        edge: edge,
        ember: ember,
        radius: radius,
        circle: circle,
        rtl: rtl,
        foreground: true,
      );

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    RRect shape(double inset, double r) => circle
        ? RRect.fromRectAndRadius(
            rect.deflate(inset), Radius.circular(size.longestSide))
        : RRect.fromRectAndRadius(
            rect.deflate(inset), Radius.circular(math.max(0, r)));
    final a = alpha.value;

    if (!foreground) {
      final f = fill;
      if (f != null) canvas.drawRRect(shape(0, radius), Paint()..color = f);
      final line = edge;
      if (line != null) {
        canvas.drawRRect(
          shape(0.5, radius - 0.5),
          Paint()
            ..style = PaintingStyle.stroke
            ..color = line,
        );
      }
      if (kind == RensiFocusKind.plate && tenFoot && a > 0) {
        canvas.drawRRect(
          shape(0, radius),
          Paint()
            ..color = focusColor.withValues(alpha: a * (pressed ? 0.85 : 1)),
        );
      }
      return;
    }

    if (a > 0 && (kind == RensiFocusKind.ring || !tenFoot)) {
      final opacity = a * (pressed ? 0.85 : 1);
      if (tenFoot) {
        RensiFocusSpec.paintRing(
          canvas,
          shape(0, radius + RensiFocusSpec.ringReserve),
          ring: focusColor,
          dark: ringGapColor,
          opacity: opacity,
        );
      } else {
        const w = RensiFocusSpec.touchRingWidth;
        canvas.drawRRect(
          shape(w / 2, radius - w / 2),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = w
            ..color = focusColor.withValues(alpha: opacity),
        );
      }
    }
    final e = ember;
    if (e != null) {
      const bar = RensiFocusSpec.emberVertical;
      final h = math.min(bar.height, size.height);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(rtl ? size.width - bar.width : 0,
              (size.height - h) / 2, bar.width, h),
          Radius.circular(bar.width / 2),
        ),
        Paint()..color = e,
      );
    }
  }

  @override
  bool shouldRepaint(_FocusPainter old) =>
      old.kind != kind ||
      old.tenFoot != tenFoot ||
      old.focusColor != focusColor ||
      old.ringGapColor != ringGapColor ||
      old.pressed != pressed ||
      old.fill != fill ||
      old.edge != edge ||
      old.ember != ember ||
      old.radius != radius ||
      old.circle != circle ||
      old.rtl != rtl;
}

bool _showsFocus(BuildContext context) => RensiFocusSpec.shows(context);

mixin _HighlightModeAware<T extends StatefulWidget> on State<T> {
  @override
  void initState() {
    super.initState();
    RensiKeyRepeat._attach();
    FocusManager.instance.addHighlightModeListener(_onMode);
  }

  @override
  void dispose() {
    FocusManager.instance.removeHighlightModeListener(_onMode);
    RensiKeyRepeat._detach();
    super.dispose();
  }

  bool get hasFocusNow;

  void _onMode(FocusHighlightMode _) {
    if (mounted && hasFocusNow) setState(() {});
  }

  void _applyReveal(RensiReveal reveal) =>
      reveal.apply(context, horizontalOnly: RensiFocusSection._isIn(context));
}

// ---------------------------------------------------------------------------
// RensiFocusable
// ---------------------------------------------------------------------------

/// Elemento enfocable completo. Responde a OK, OK mantenido y MENU
/// ([onLongPress]), y al toque. Con [kind] `ring`, [child] es la imagen y
/// [footer] lo que va debajo (rótulo), fuera del anillo.
///
/// ```dart
/// RensiFocusable(
///   key: const ValueKey('f:ficha:reproducir'),
///   onPressed: _play,
///   fill: c.surface2,
///   child: Padding(..., child: Text('Reproducir')),
/// )
/// ```
class RensiFocusable extends StatefulWidget {
  const RensiFocusable({
    super.key,
    required this.child,
    required this.onPressed,
    this.onLongPress,
    this.onFocusChange,
    this.onKeyEvent,
    this.kind = RensiFocusKind.plate,
    this.reveal = const RensiReveal.minimal(),
    this.footer,
    this.focusNode,
    this.autofocus = false,
    this.enabled = true,
    this.selected = false,
    this.showEmber = true,
    this.fill,
    this.tone,
    this.radius,
    this.circle = false,
    this.semanticLabel,
    this.isButton = true,
  });

  final Widget child;

  /// OK o toque. Null = no hace nada pero sigue siendo enfocable.
  final VoidCallback? onPressed;

  /// OK mantenido 500 ms, tecla MENU o toque largo: menú contextual.
  final VoidCallback? onLongPress;
  final ValueChanged<bool>? onFocusChange;

  /// Teclas propias (p. ej. IZQUIERDA/DERECHA en un deslizador). Se consulta
  /// antes que OK y MENU.
  final FocusOnKeyEventCallback? onKeyEvent;
  final RensiFocusKind kind;
  final RensiReveal reveal;

  /// Solo con `ring`: contenido bajo la imagen, fuera del anillo.
  final Widget? footer;
  final FocusNode? focusNode;
  final bool autofocus;

  /// Deshabilitado: texto apagado y el foco lo salta.
  final bool enabled;

  /// «Estás aquí»: pinta la barra de brasa (salvo [showEmber] = false).
  final bool selected;
  final bool showEmber;

  /// Relleno en reposo. La placa del foco lo tapa.
  final Color? fill;

  /// Tonos en reposo cuando no son los del tema (p. ej. sobre `accentInk`).
  final RensiToneData? tone;

  /// Por defecto, `control` (10) en placa e `image` (6) en anillo.
  final double? radius;
  final bool circle;
  final String? semanticLabel;
  final bool isButton;

  @override
  State<RensiFocusable> createState() => _RensiFocusableState();
}

class _RensiFocusableState extends State<RensiFocusable>
    with _HighlightModeAware {
  bool _focused = false;
  bool _pressed = false;
  bool _down = false; // vimos bajar OK aquí
  Timer? _hold;

  static final Set<LogicalKeyboardKey> _ok = {
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.gameButtonA,
    LogicalKeyboardKey.space,
  };

  @override
  bool get hasFocusNow => _focused;

  @override
  void didUpdateWidget(RensiFocusable old) {
    super.didUpdateWidget(old);
    if (!widget.enabled) _release();
  }

  @override
  void dispose() {
    _hold?.cancel();
    super.dispose();
  }

  void _release() {
    _hold?.cancel();
    _hold = null;
    _down = false;
    _pressed = false;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final own = widget.onKeyEvent?.call(node, event);
    if (own != null && own != KeyEventResult.ignored) return own;
    // Con un campo de texto dentro, sus teclas son suyas.
    if (!node.hasPrimaryFocus) return KeyEventResult.ignored;

    if (event.logicalKey == LogicalKeyboardKey.contextMenu &&
        widget.onLongPress != null) {
      if (event is KeyDownEvent) widget.onLongPress!();
      return KeyEventResult.handled;
    }
    if (!_ok.contains(event.logicalKey)) return KeyEventResult.ignored;

    if (event is KeyDownEvent) {
      _down = true;
      setState(() => _pressed = true);
      if (widget.onLongPress == null) {
        widget.onPressed?.call();
      } else {
        _hold?.cancel();
        _hold = Timer(RensiMotion.longPress, () {
          if (!mounted || !_down) return;
          setState(_release);
          widget.onLongPress?.call();
        });
      }
    } else if (event is KeyUpEvent) {
      final tap = _down && widget.onLongPress != null;
      if (_pressed || _down) setState(_release);
      if (tap) widget.onPressed?.call();
    }
    // Las repeticiones se tragan: OK mantenido no pulsa muchas veces.
    return KeyEventResult.handled;
  }

  void _onFocus(bool focused) {
    if (!mounted) return;
    setState(() {
      _focused = focused;
      if (!focused) _release();
    });
    if (focused) _applyReveal(widget.reveal);
    widget.onFocusChange?.call(focused);
  }

  @override
  Widget build(BuildContext context) {
    final radius = widget.radius ??
        (widget.kind == RensiFocusKind.ring
            ? RensiRadius.image
            : RensiRadius.control);
    final visual = _FocusVisual(
      kind: widget.kind,
      active: _focused && _showsFocus(context),
      pressed: _pressed,
      enabled: widget.enabled,
      selected: widget.selected,
      ember: widget.showEmber,
      fill: widget.fill,
      tone: widget.tone,
      radius: radius,
      circle: widget.circle,
      footer: widget.footer,
      child: widget.child,
    );

    final onTap = widget.enabled ? widget.onPressed : null;
    final onLong = widget.enabled ? widget.onLongPress : null;
    final Widget tappable;
    if (ResponsiveHelper.isTenFoot(context)) {
      tappable = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPress: onLong,
        child: visual,
      );
    } else {
      tappable = Stack(
        // El toque va ENCIMA para que la onda se vea sobre imágenes.
        fit: StackFit.passthrough,
        children: [
          visual,
          Positioned.fill(
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                canRequestFocus: false,
                onTap: onTap,
                onLongPress: onLong,
                customBorder: widget.circle ? const CircleBorder() : null,
                borderRadius:
                    widget.circle ? null : BorderRadius.circular(radius),
                highlightColor: RensiColors.of(context).pressed,
              ),
            ),
          ),
        ],
      );
    }

    return MergeSemantics(
      child: Semantics(
        button: widget.isButton,
        enabled: widget.enabled,
        selected: widget.selected ? true : null,
        label: widget.semanticLabel,
        child: Focus(
          focusNode: widget.focusNode,
          autofocus: widget.autofocus,
          canRequestFocus: widget.enabled,
          onFocusChange: _onFocus,
          onKeyEvent: _onKey,
          child: tappable,
        ),
      ),
    );
  }
}

/// Dibuja el foco alrededor de un hijo que YA es enfocable (campo de texto,
/// widget de Material) y lo lleva a la vista. No añade otro punto de foco.
class RensiFocusFrame extends StatefulWidget {
  const RensiFocusFrame({
    super.key,
    required this.child,
    this.kind = RensiFocusKind.ring,
    this.reveal = const RensiReveal.minimal(),
    this.radius,
    this.fill,
    this.onFocusChange,
  });

  final Widget child;
  final RensiFocusKind kind;
  final RensiReveal reveal;
  final double? radius;
  final Color? fill;
  final ValueChanged<bool>? onFocusChange;

  @override
  State<RensiFocusFrame> createState() => _RensiFocusFrameState();
}

class _RensiFocusFrameState extends State<RensiFocusFrame>
    with _HighlightModeAware {
  bool _focused = false;

  @override
  bool get hasFocusNow => _focused;

  @override
  Widget build(BuildContext context) => _FocusVisual(
        kind: widget.kind,
        active: _focused && _showsFocus(context),
        pressed: false,
        enabled: true,
        selected: false,
        ember: false,
        fill: widget.fill,
        tone: null,
        radius: widget.radius ?? RensiRadius.control,
        circle: false,
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onFocusChange: (focused) {
            if (!mounted) return;
            setState(() => _focused = focused);
            if (focused) _applyReveal(widget.reveal);
            widget.onFocusChange?.call(focused);
          },
          child: widget.child,
        ),
      );
}
