import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart'
    show RensiColors, RensiFocusSpec, RensiMetrics;
import 'package:rensi_iptv/redesign/rensi_widgets.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

/// Padding of a settings page. On a television the far side and the bottom sit
/// under the overscan crop, so the 12dp of the touch layout would cut the rows
/// (and their focus) off; the near side belongs to the rail.
EdgeInsetsGeometry settingsPagePadding(BuildContext context) {
  if (!ResponsiveHelper.isTenFoot(context)) {
    return const EdgeInsets.symmetric(vertical: 8, horizontal: 12);
  }
  return EdgeInsetsDirectional.fromSTEB(
    16,
    8,
    RensiMetrics.tv.marginH,
    MediaQuery.sizeOf(context).height * ResponsiveHelper.overscanFraction + 8,
  );
}

/// Grouped-rows container for the settings screens.
///
/// Replaces the Material [Card] the legacy settings used (which painted the
/// theme `surface` with a drop shadow / rounded shape). This paints a
/// `surface2` panel — one warm step above the page background — with a
/// `hairline` border instead of elevation, matching the cinematic redesign's
/// flat, bordered surfaces (see [RensiPoster], [RensiEmptyState]).
///
/// It is a [Material] on purpose, not a [Container]: the [ListTile] /
/// [SwitchListTile] rows it wraps look up the nearest [Material] to paint their
/// ink splash and to resolve `tileColor`. A bare coloured box would leave the
/// splash painting on the Scaffold behind the panel, outside the rounded
/// corners. `clipBehavior` keeps the row dividers and splashes inside the
/// radius.
class RensiSettingsCard extends StatelessWidget {
  const RensiSettingsCard({super.key, required this.child, this.margin});

  final Widget child;

  /// Optional outer spacing, for callers that relied on the old [Card]'s margin
  /// to provide their screen gutter. Left null where the host scroll view
  /// already supplies the gutter.
  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) {
    final r = rensi(context);
    final card = Material(
      color: r.surface2,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: r.hairline),
      ),
      child: ResponsiveHelper.isTenFoot(context)
          ? CustomPaint(
              foregroundPainter: _RowRing(context, RensiColors.of(context)),
              child: child,
            )
          : child,
    );
    if (margin == null) return card;
    return Padding(padding: margin!, child: card);
  }
}

/// El anillo de foco de la app sobre las filas de Material, que por su cuenta
/// solo se aclaran un poco y de lejos no se distinguen.
class _RowRing extends CustomPainter {
  _RowRing(this.card, this.colors) : super(repaint: FocusManager.instance);

  final BuildContext card;
  final RensiColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused == null || !focused.mounted || !card.mounted) return;
    var row = false, here = false;
    focused.visitAncestorElements((e) {
      row = row || e.widget is ListTile || e.widget is DropdownButton;
      here = identical(e, card);
      return !here;
    });
    if (!row || !here) return;
    final box = focused.findRenderObject();
    final own = card.findRenderObject();
    if (box is! RenderBox || own is! RenderBox || !box.hasSize) return;
    final rect = box.localToGlobal(Offset.zero, ancestor: own) & box.size;
    RensiFocusSpec.paintRing(
      canvas,
      RRect.fromRectAndRadius(rect.deflate(2), const Radius.circular(14)),
      ring: colors.focus,
      dark: colors.bg,
    );
  }

  @override
  bool shouldRepaint(_RowRing old) => true;
}
