import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/rensi_tokens.dart';

/// Texto de una línea que, si no cabe y está [active], se desplaza (espera
/// 800 ms, 30 dp/s). En reposo se corta con «…». Solo para filas de lista.
class RensiMarquee extends StatefulWidget {
  const RensiMarquee(this.text, {super.key, required this.active, this.style});

  final String text;
  final bool active;
  final TextStyle? style;

  @override
  State<RensiMarquee> createState() => _RensiMarqueeState();
}

class _RensiMarqueeState extends State<RensiMarquee>
    with SingleTickerProviderStateMixin {
  static const double _gap = 40;
  static const double _speed = 30;
  AnimationController? _c;
  double _running = 0;

  void _run(double distance) {
    if (_running == distance) return;
    _running = distance;
    final c = _c ??= AnimationController(vsync: this);
    // La espera va dentro del ciclo del animador: ningún temporizador suelto.
    c.value = 0;
    c.repeat(
      period:
          Duration(milliseconds: 800 + (distance / _speed * 1000).round()),
    );
  }

  void _stop() {
    _running = 0;
    _c?.stop();
    _c?.value = 0;
  }

  @override
  void didUpdateWidget(RensiMarquee old) {
    super.didUpdateWidget(old);
    if (!widget.active || old.text != widget.text) _stop();
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = Text(widget.text,
        maxLines: 1, overflow: TextOverflow.ellipsis, style: widget.style);
    if (!widget.active || RensiMotion.reduced(context)) return still;
    return LayoutBuilder(builder: (context, box) {
      final style = DefaultTextStyle.of(context).style.merge(widget.style);
      final painter = TextPainter(
        text: TextSpan(text: widget.text, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final width = painter.width, height = painter.height;
      painter.dispose();
      if (width <= box.maxWidth) return still;
      final distance = width + _gap;
      _run(distance);
      final c = _c!;
      final wait = 800 / (800 + distance / _speed * 1000);
      final line = Text(widget.text,
          maxLines: 1, softWrap: false, style: widget.style);
      final sign =
          Directionality.of(context) == TextDirection.rtl ? 1.0 : -1.0;
      return SizedBox(
        width: box.maxWidth,
        height: height,
        child: ClipRect(
          child: OverflowBox(
            maxWidth: double.infinity,
            alignment: AlignmentDirectional.centerStart,
            child: AnimatedBuilder(
              animation: c,
              child: RepaintBoundary(
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  line,
                  const SizedBox(width: _gap),
                  ExcludeSemantics(child: line),
                ]),
              ),
              builder: (context, child) {
                final t =
                    c.value <= wait ? 0.0 : (c.value - wait) / (1 - wait);
                return Transform.translate(
                    offset: Offset(sign * t * distance, 0), child: child);
              },
            ),
          ),
        ),
      );
    });
  }
}
