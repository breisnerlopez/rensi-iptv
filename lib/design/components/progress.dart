import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/rensi_tokens.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';

/// Barra de progreso lineal: 3 dp en tarjetas, 4 en el reproductor. Con [value]
/// null es indeterminada (segmento del 30 % que se desplaza).
class RensiProgressBar extends StatelessWidget {
  const RensiProgressBar({
    super.key,
    required this.value,
    this.height = 3,
    this.width,
    this.onImage = false,
    this.semanticLabel,
  });

  /// Avance de 0 a 1, o null si no se conoce.
  final double? value;
  final double height;
  final double? width;

  /// Sobre una carátula la pista es negro translúcido.
  final bool onImage;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final v = value?.clamp(0.0, 1.0);
    final track =
        onImage ? Colors.black.withValues(alpha: 0.5) : c.surface3;
    return Semantics(
      label: semanticLabel ??
          (v == null ? AppLocalizations.of(context)?.dis_loading : null),
      value: v == null ? null : '${(v * 100).round()} %',
      child: SizedBox(
        width: width,
        height: height,
        child: v == null
            ? _Indeterminate(track: track, bar: c.accent)
            : CustomPaint(
                painter: _BarPainter(0, v, track, c.accent,
                    Directionality.of(context) == TextDirection.rtl),
                child: const SizedBox.expand(),
              ),
      ),
    );
  }
}

class _BarPainter extends CustomPainter {
  _BarPainter(this.from, this.to, this.track, this.bar, this.rtl);
  final double from, to;
  final Color track, bar;
  final bool rtl;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Radius.circular(size.height / 2);
    final full = RRect.fromRectAndRadius(Offset.zero & size, r);
    canvas.drawRRect(full, Paint()..color = track);
    if (to <= from) return;
    canvas.save();
    canvas.clipRRect(full);
    final a = from * size.width, b = to * size.width;
    canvas.drawRRect(
      RRect.fromLTRBR(rtl ? size.width - b : a, 0, rtl ? size.width - a : b,
          size.height, r),
      Paint()..color = bar,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BarPainter o) =>
      o.from != from ||
      o.to != to ||
      o.track != track ||
      o.bar != bar ||
      o.rtl != rtl;
}

class _Indeterminate extends StatefulWidget {
  const _Indeterminate({required this.track, required this.bar});
  final Color track, bar;
  @override
  State<_Indeterminate> createState() => _IndeterminateState();
}

class _IndeterminateState extends State<_Indeterminate>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: RensiMotion.skeleton);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (RensiMotion.reduced(context)) {
      _c.value = 0.5;
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final start = _c.value * 1.3 - 0.3;
            return CustomPaint(
              painter: _BarPainter(start, start + 0.3, widget.track, widget.bar,
                  Directionality.of(context) == TextDirection.rtl),
              child: const SizedBox.expand(),
            );
          },
        ),
      );
}
