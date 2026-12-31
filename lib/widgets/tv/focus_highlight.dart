import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:rensi_iptv/utils/app_themes.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

/// Wraps [child] with a TV-grade focus ring + slight zoom and pulls the
/// child into view whenever any descendant takes focus.
///
/// The wrapper observes its subtree with a non-focusable [Focus] node
/// (`canRequestFocus: false`), so the real focus target stays the child's
/// own button / InkWell — this keeps ripple, semantics and the theme focus
/// overlay intact while adding the loud border the framework defaults lack
/// on [Card] / [InkWell]. On phones the visual is a no-op so the heavier
/// stroke never bleeds into a touch UI.
class FocusHighlight extends StatefulWidget {
  const FocusHighlight({
    super.key,
    required this.child,
    this.borderRadius,
    this.shape,
    this.scale = ResponsiveHelper.focusZoom,
  });

  final Widget child;
  final BorderRadius? borderRadius;

  /// Overrides [borderRadius] when the child is not a plain rounded rect —
  /// a FilledButton defaults to a StadiumBorder, and ringing a pill with a
  /// 20dp rounded rectangle leaves visibly non-concentric corners.
  final OutlinedBorder? shape;
  final double scale;

  @override
  State<FocusHighlight> createState() => _FocusHighlightState();
}

class _FocusHighlightState extends State<FocusHighlight> {
  bool _focused = false;

  void _onFocusChange(bool focused) {
    if (focused) {
      // Pull the freshly focused tile into view across every enclosing
      // scrollable (the vertical category list *and* the horizontal
      // carousel), so D-pad travel never leaves the highlight off-screen.
      //
      // Only when it is actually off-screen. Centring unconditionally meant
      // that simply *landing* on an already-visible control yanked the page —
      // on Home, autofocusing the hero's Play button scrolled the whole header
      // (logo, search, avatar) out of the list's build range, so it stopped
      // existing. Netflix and Google TV anchor the focused row instead of
      // recentring on every focus change.
      final box = context.findRenderObject();
      final size = box is RenderBox && box.hasSize ? box.size : Size.zero;
      final big = ResponsiveHelper.isDesktopOrTV(context);
      // The ring is painted on the element once GROWN, so that is the box that
      // has to fit, not the one the layout knows about.
      final growth = big ? (widget.scale - 1) / 2 : 0.0;
      FocusReveal.reveal(
        context,
        margin: EdgeInsets.symmetric(
          horizontal: size.width * growth,
          vertical: size.height * growth,
        ),
        alignment: 0.5,
        // Inside a [FocusRevealRow] the row owns the vertical position.
        horizontalOnly:
            context.findAncestorWidgetOfExactType<FocusRevealRow>() != null,
      );
    }
    if (focused != _focused) {
      setState(() => _focused = focused);
    }
  }

  @override
  Widget build(BuildContext context) {
    final radius = widget.borderRadius ?? BorderRadius.circular(12);

    final observer = Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: _onFocusChange,
      child: widget.child,
    );

    if (!ResponsiveHelper.isDesktopOrTV(context)) return observer;

    // Single, commercial-grade focus language (Netflix / Google TV): a clean
    // ring + a neutral "lift" shadow, no saturated colour glow (the old amber
    // clashed with the warm brand). White reads at 3 m on the dark theme; on the
    // light theme (white surfaces) fall back to the brand accent so the ring
    // never vanishes into a white card.
    // Same token the theme uses, so the ring cannot drift per widget.
    final ring = AppThemes.focusRing(Theme.of(context).brightness,
        Theme.of(context).colorScheme.primary);

    // RepaintBoundary is load-bearing here, not decoration. The scale is a
    // compositing transform: with the child isolated in its own layer, a focus
    // hop re-composites a cached raster instead of re-painting the poster (and
    // its image) every one of the 160ms animation's frames. The whole tile is
    // also boundaried so its animation never repaints its rail neighbours —
    // nav-rail items and hero buttons live in plain Columns, which (unlike
    // ListView.builder) add no implicit boundary of their own.
    return RepaintBoundary(
      child: AnimatedScale(
        scale: _focused ? widget.scale : 1.0,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.all(3),
          decoration: ShapeDecoration(
            shape: (widget.shape ?? RoundedRectangleBorder(borderRadius: radius))
                .copyWith(
              side: BorderSide(
                color: _focused ? ring : Colors.transparent,
                width: 3,
              ),
            ),
            // No shadow. An animated blurRadius:18 drop-shadow repainted on
            // every focus frame was the single biggest source of D-pad lag on
            // a weak TV GPU; the ring + scale carry the focus affordance on
            // their own (Netflix / Google TV do essentially this).
          ),
          child: RepaintBoundary(child: observer),
        ),
      ),
    );
  }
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
