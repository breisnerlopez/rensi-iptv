import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:rensi_iptv/design/rensi_focus.dart';
import 'package:rensi_iptv/design/rensi_tokens.dart';
import 'package:rensi_iptv/utils/app_themes.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

/// Anillo de foco para pantallas ANTERIORES al sistema de diseño: observa a un
/// hijo que ya es enfocable (botón, InkWell), le pinta el anillo crema de Rensi
/// y lo lleva a la vista. Las pantallas nuevas usan `RensiFocusable`
/// (lib/design/), que además pone la placa en los elementos de texto.
///
/// Es el ÚNICO borde de foco: al botón de Material que lleve dentro se le quita
/// el suyo. Los dos a la vez dejaban cuatro rayitas sueltas junto al anillo.
///
/// No escala ni anima: un salto de foco solo repinta este anillo. En móvil no
/// ocupa sitio ni pinta nada.
class FocusHighlight extends StatefulWidget {
  const FocusHighlight({
    super.key,
    required this.child,
    this.borderRadius,
    this.shape,
  });

  final Widget child;
  final BorderRadius? borderRadius;

  /// Sustituye a [borderRadius] cuando el hijo no es un rectángulo redondeado
  /// (un FilledButton es un StadiumBorder).
  final OutlinedBorder? shape;

  @override
  State<FocusHighlight> createState() => _FocusHighlightState();
}

class _FocusHighlightState extends State<FocusHighlight> {
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addHighlightModeListener(_onMode);
  }

  @override
  void dispose() {
    FocusManager.instance.removeHighlightModeListener(_onMode);
    super.dispose();
  }

  void _onMode(FocusHighlightMode _) {
    if (mounted && _focused) setState(() {});
  }

  void _onFocusChange(bool focused) {
    if (focused) {
      // Solo se desplaza si no se ve entero: centrar siempre movía la página al
      // aterrizar en un control ya visible.
      FocusReveal.reveal(
        context,
        alignment: 0.5,
        // Dentro de un [FocusRevealRow], la vertical es de la fila.
        horizontalOnly:
            context.findAncestorWidgetOfExactType<FocusRevealRow>() != null,
      );
    }
    if (focused != _focused) setState(() => _focused = focused);
  }

  @override
  Widget build(BuildContext context) {
    final observer = Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: _onFocusChange,
      child: widget.child,
    );
    // El SITIO del anillo depende de la maquetación (ancha o de TV); que se vea,
    // de si se navega con mando o teclado.
    if (!ResponsiveHelper.isDesktopOrTV(context)) return observer;

    final theme = Theme.of(context);
    final visible = _focused && RensiFocusSpec.shows(context);
    final ring =
        AppThemes.focusRing(theme.brightness, theme.colorScheme.primary);
    // Concéntrico con el hijo: su radio más el anillo.
    const grown = Radius.circular(RensiFocusSpec.ringWidth);
    final shape = switch (widget.shape) {
      null => RoundedRectangleBorder(
          borderRadius: (widget.borderRadius ??
                  BorderRadius.circular(RensiRadius.control)) +
              const BorderRadius.all(grown)),
      final own => own,
    };
    return RepaintBoundary(
      child: DecoratedBox(
        decoration: ShapeDecoration(
          shape: shape.copyWith(
            side: BorderSide(
              color: visible ? ring : Colors.transparent,
              width: RensiFocusSpec.ringWidth,
            ),
          ),
        ),
        child: CustomPaint(
          foregroundPainter: _DarkEdges(
            color: visible ? RensiColors.of(context).bg : null,
            shape: shape,
          ),
          child: Padding(
            // El sitio del anillo está siempre reservado: nada se mueve.
            padding: const EdgeInsets.all(RensiFocusSpec.ringWidth),
            // La carátula no se repinta cuando cambia el anillo.
            child: RepaintBoundary(
              child: Theme(
                data: AppThemes.insideRing(theme,
                    tenFoot: ResponsiveHelper.isTenFoot(context)),
                child: observer,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Las dos líneas oscuras que separan la crema de lo que haya a cada lado, para
/// que el foco se vea también en un botón blanco. La de dentro se pinta SOBRE los
/// 2 dp exteriores del hijo: reservarle sitio agrandaría filas y formularios de
/// alto fijo de las pantallas antiguas.
class _DarkEdges extends CustomPainter {
  const _DarkEdges({required this.color, required this.shape});

  /// Null = sin foco.
  final Color? color;
  final OutlinedBorder shape;

  @override
  void paint(Canvas canvas, Size size) {
    final c = color;
    if (c == null) return;
    final box = Offset.zero & size;
    void line(double inset, double width) => shape
        .copyWith(
            side: BorderSide(
                color: c, width: width, strokeAlign: BorderSide.strokeAlignInside))
        .paint(canvas, box.deflate(inset));
    line(-RensiFocusSpec.ringEdge, RensiFocusSpec.ringEdge);
    line(RensiFocusSpec.ringWidth - 0.5, RensiFocusSpec.ringGap + 0.5);
  }

  @override
  bool shouldRepaint(_DarkEdges old) => old.color != color || old.shape != shape;
}

/// Top/bottom margin a television may crop: 5% of the panel, 27dp at 540dp.
double tvVerticalInset(BuildContext context) => math.max(
    27.0,
    MediaQuery.sizeOf(context).height * ResponsiveHelper.overscanFraction);

/// Scrolls focused things into view, one scrollable at a time.
abstract final class FocusReveal {
  /// Brings the box of [context], grown by [margin], inside every enclosing
  /// viewport. Viewports that already show it whole are left alone.
  ///
  /// Works from scroll offsets rather than painted positions: directional
  /// traversal jumps the scrollables just before the focus change is notified,
  /// so whatever is on screen at this point is one frame out of date. The old
  /// check read those stale positions, and only for the innermost viewport —
  /// a poster cut by the bottom of the page counted as visible because its
  /// horizontal carousel showed it whole.
  ///
  /// With [alignment] null it scrolls the minimum distance; otherwise it places
  /// the box at that fraction of the viewport.
  static void reveal(
    BuildContext context, {
    EdgeInsets margin = EdgeInsets.zero,
    double? alignment,
    bool horizontalOnly = false,
  }) {
    final target = context.findRenderObject();
    if (target is! RenderBox || !target.hasSize) return;
    final rect = margin.inflateRect(Offset.zero & target.size);

    var scrollable = Scrollable.maybeOf(context);
    while (scrollable != null) {
      final position = scrollable.position;
      final vertical = axisDirectionToAxis(scrollable.axisDirection) ==
          Axis.vertical;
      final viewport = _viewportOf(target, scrollable);
      if (viewport != null &&
          position.hasContentDimensions &&
          !(vertical && horizontalOnly)) {
        double offsetAt(double a) =>
            viewport.getOffsetToReveal(target, a, rect: rect).offset;
        final start = offsetAt(0); // leading edge flush with the viewport's
        final end = offsetAt(1); // trailing edge flush with the viewport's
        final now = position.pixels;
        final fits = end <= start + precisionErrorTolerance;
        final visible = fits &&
            now >= end - precisionErrorTolerance &&
            now <= start + precisionErrorTolerance;
        if (!visible) {
          final to = alignment != null
              ? offsetAt(alignment)
              // Too tall to fit: keep the trailing edge, where a row has its
              // posters, rather than the title.
              : (!fits || now < end ? end : start);
          position.animateTo(
            to.clamp(position.minScrollExtent, position.maxScrollExtent),
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeInOut,
          );
        }
      }
      scrollable = Scrollable.maybeOf(scrollable.context);
    }
  }

  /// The viewport that belongs to [scrollable], walking up from [target].
  static RenderAbstractViewport? _viewportOf(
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
}

/// A block (title + carousel, or the hero) that scrolls into view as a unit
/// when the focus enters it, clear of the overscan margin.
class FocusRevealRow extends StatelessWidget {
  const FocusRevealRow({super.key, required this.child, this.topMargin});

  final Widget child;

  /// Room kept above the block. Defaults to the overscan margin.
  final double? topMargin;

  @override
  Widget build(BuildContext context) {
    if (!ResponsiveHelper.isDesktopOrTV(context)) return child;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) {
        if (!focused) return;
        final safe = tvVerticalInset(context);
        FocusReveal.reveal(
          context,
          margin: EdgeInsets.only(top: topMargin ?? safe, bottom: safe),
        );
      },
      child: child,
    );
  }
}
