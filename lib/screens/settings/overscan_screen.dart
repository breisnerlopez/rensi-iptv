import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';

import 'settings_app_frame.dart';

const double _step = 0.5;

String overscanLabel(double v) =>
    '${v == v.roundToDouble() ? v.round() : v.toStringAsFixed(1)} %';

/// «Márgenes de pantalla»: las marcas de las esquinas deben verse enteras.
/// La cruceta mueve el borde de toda la app en vivo; se guarda al pulsar OK o
/// ATRÁS.
class OverscanScreen extends StatefulWidget {
  const OverscanScreen({super.key});

  @override
  State<OverscanScreen> createState() => _OverscanScreenState();
}

class _OverscanScreenState extends State<OverscanScreen> {
  ValueNotifier<double> get _margin => SettingsAppFrame.overscan;

  void _move(double by) =>
      _margin.value = (_margin.value + by).clamp(0, tvOverscanMax).toDouble();

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    // Arriba y derecha agrandan la imagen; abajo e izquierda la encogen.
    final by = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp || LogicalKeyboardKey.arrowRight => -_step,
      LogicalKeyboardKey.arrowDown || LogicalKeyboardKey.arrowLeft => _step,
      _ => 0.0,
    };
    if (by == 0) return KeyEventResult.ignored;
    if (event is! KeyUpEvent) _move(by);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) tvOverscan.write(_margin.value);
      },
      child: RensiScreen(
        child: Builder(builder: (context) {
          final c = RensiColors.of(context);
          final t = RensiType.of(context);
          return Stack(
            children: [
              for (final corner in const [
                Alignment.topLeft,
                Alignment.topRight,
                Alignment.bottomLeft,
                Alignment.bottomRight,
              ])
                Align(
                  alignment: corner,
                  child: CustomPaint(
                    size: const Size.square(48),
                    painter: _CornerPainter(corner, c.focus),
                  ),
                ),
              Center(
                child: SizedBox(
                  width: RensiPanelWidth.dialog,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(loc.aju_overscan,
                          textAlign: TextAlign.center, style: t.title),
                      const SizedBox(height: RensiSpace.s3),
                      Text(loc.aju_overscan_instructions,
                          textAlign: TextAlign.center,
                          style: t.bodyLarge.copyWith(color: c.text2)),
                      const SizedBox(height: RensiSpace.s5),
                      ValueListenableBuilder<double>(
                        valueListenable: _margin,
                        builder: (context, v, _) => Focus(
                          canRequestFocus: false,
                          onKeyEvent: _onKey,
                          child: RensiButton(
                            key: const ValueKey('f:margenes:listo'),
                            label: v == 0
                                ? loc.aju_overscan_none
                                : overscanLabel(v),
                            autofocus: true,
                            onPressed: () => Navigator.of(context).maybePop(),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        }),
      ),
    );
  }
}

class _CornerPainter extends CustomPainter {
  _CornerPainter(this.corner, this.color);
  final Alignment corner;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const w = 4.0;
    final paint = Paint()..color = color;
    final right = corner.x > 0, bottom = corner.y > 0;
    canvas
      ..drawRect(
          Rect.fromLTWH(0, bottom ? size.height - w : 0, size.width, w), paint)
      ..drawRect(
          Rect.fromLTWH(right ? size.width - w : 0, 0, w, size.height), paint);
  }

  @override
  bool shouldRepaint(_CornerPainter old) =>
      old.corner != corner || old.color != color;
}
