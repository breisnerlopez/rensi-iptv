import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/components/cards.dart';
import 'package:rensi_iptv/design/rensi_focus.dart';
import 'package:rensi_iptv/design/rensi_tokens.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';

/// Hace latir TODA la capa de esqueletos a la vez (un solo animador). Pon uno
/// por pantalla o por zona que carga, con [RensiSkeletonBox] dentro.
class RensiSkeleton extends StatefulWidget {
  const RensiSkeleton({super.key, required this.child});
  final Widget child;
  @override
  State<RensiSkeleton> createState() => _RensiSkeletonState();
}

class _RensiSkeletonState extends State<RensiSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: RensiMotion.skeleton ~/ 2,
    lowerBound: 0.40,
    upperBound: 0.70,
    value: 0.55,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (RensiMotion.reduced(context)) {
      _c.stop();
      _c.value = 0.55;
    } else if (!_c.isAnimating) {
      _c.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
        label: AppLocalizations.of(context)?.dis_loading,
        child: ExcludeSemantics(
          child: RepaintBoundary(
            child: FadeTransition(opacity: _c, child: widget.child),
          ),
        ),
      );
}

/// Hueco con la forma del contenido que va a llegar.
class RensiSkeletonBox extends StatelessWidget {
  const RensiSkeletonBox(
      {super.key, this.width, this.height, this.radius = RensiRadius.image});

  /// Línea de texto de [height] dp de interlínea.
  const RensiSkeletonBox.line({super.key, this.width, double lineHeight = 18})
      : height = lineHeight * 0.6,
        radius = RensiRadius.badge;

  final double? width, height;
  final double radius;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: width,
        height: height,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: RensiColors.of(context).surface3,
            borderRadius: BorderRadius.circular(radius),
          ),
        ),
      );
}

/// Un carril de pósteres (o tarjetas 16:9) cargando: mismas medidas que
/// `RensiCarousel`, así nada salta cuando llega el contenido.
class RensiSkeletonRail extends StatelessWidget {
  const RensiSkeletonRail({super.key, this.landscape = false, this.leading});

  final bool landscape;
  final double? leading;

  @override
  Widget build(BuildContext context) {
    final m = RensiMetrics.of(context);
    final reserve = RensiFocusSpec.reserveOf(context);
    final w = landscape ? m.landscapeWidth : m.posterWidth;
    final h = landscape ? m.landscapeHeight : m.posterHeight;
    final size = landscape
        ? RensiLandscapeCard.sizeOf(context)
        : RensiPosterCard.sizeOf(context);
    return RensiSkeleton(
      child: SizedBox(
        height: size.height,
        child: ClipRect(
          child: OverflowBox(
            maxWidth: double.infinity,
            alignment: AlignmentDirectional.topStart,
            child: Padding(
              padding: EdgeInsetsDirectional.only(
                  start: leading ?? m.marginH, top: reserve),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < 9; i++)
                    Padding(
                      padding: EdgeInsetsDirectional.only(end: m.cardGap),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          RensiSkeletonBox(width: w, height: h),
                          SizedBox(height: RensiSpace.s2 + reserve),
                          RensiSkeletonBox.line(width: w * 0.7),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
