import 'package:flutter/material.dart';

/// Degradados fijos sobre el vídeo para que título y controles se lean con
/// cualquier imagen debajo. Paradas medidas sobre 540 dp de alto.
class RensiVideoScrim extends StatelessWidget {
  const RensiVideoScrim({super.key, this.top = true, this.bottom = true});

  final bool top, bottom;

  static Color _k(double a) => Color.fromRGBO(0, 0, 0, a);

  static final LinearGradient topGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [_k(0.85), _k(0.80), _k(0)],
    stops: const [0, 56 / 540, 120 / 540],
  );

  static final LinearGradient bottomGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [_k(0), _k(0.80), _k(0.90), _k(0.90)],
    stops: const [300 / 540, 392 / 540, 420 / 540, 1],
  );

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: Stack(fit: StackFit.expand, children: [
          if (top) DecoratedBox(decoration: BoxDecoration(gradient: topGradient)),
          if (bottom)
            DecoratedBox(decoration: BoxDecoration(gradient: bottomGradient)),
        ]),
      );
}
