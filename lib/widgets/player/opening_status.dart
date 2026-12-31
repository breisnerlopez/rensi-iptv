import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';

/// Lo que se ve mientras un vídeo se abre, tarda o no arranca: un estado, sus
/// datos y su botón, legibles desde el sofá. Va sobre el vídeo: oscuro también
/// con el tema claro, y opaco, porque detrás puede girar otro aro.
class PlayerOpeningStatus extends StatelessWidget {
  const PlayerOpeningStatus({
    super.key,
    required this.message,
    this.icon,
    this.color,
    this.detail,
    this.progress,
    this.note,
    this.actions,
  });

  /// Sin [icon], el aro de carga.
  final IconData? icon;

  /// Tono de [icon] y [message]; sin él, el del texto.
  final Color Function(RensiColors c)? color;
  final String message;

  /// Velocidad, o qué pasa si tarda.
  final String? detail;

  /// Colchón, de 0 a 1.
  final double? progress;
  final String? note;
  final Widget? actions;

  /// Ancho de la barra y de los botones.
  static const double width = 280;

  @override
  Widget build(BuildContext context) =>
      RensiDarkScope(child: Builder(builder: _build));

  Widget _build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final tone = color?.call(c);
    return ColoredBox(
      color: c.bg,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(RensiSpace.s6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null)
                Icon(icon, color: tone ?? c.text, size: 44)
              else
                CircularProgressIndicator(color: c.accent),
              const SizedBox(height: RensiSpace.s4),
              Text(message,
                  textAlign: TextAlign.center,
                  style: t.title.copyWith(color: tone ?? c.text)),
              if (detail != null) ...[
                const SizedBox(height: RensiSpace.s3),
                Text(detail!,
                    textAlign: TextAlign.center,
                    style: t.bodyLarge.copyWith(color: c.text)),
              ],
              if (progress != null) ...[
                const SizedBox(height: RensiSpace.s3),
                SizedBox(
                  width: width,
                  child: ClipRRect(
                    borderRadius: RensiRadius.fullAll,
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 6,
                      backgroundColor: c.surface3,
                      color: c.accent,
                    ),
                  ),
                ),
              ],
              if (note != null) ...[
                const SizedBox(height: RensiSpace.s2),
                Text(note!,
                    textAlign: TextAlign.center,
                    style: t.bodyLarge.copyWith(color: c.text2)),
              ],
              if (actions != null) ...[
                const SizedBox(height: RensiSpace.s6),
                actions!,
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// Botón de estos avisos, para `TvOverlayActions(ring: false)`.
  static Widget action(String label, VoidCallback onPressed,
          {FocusNode? node, bool primary = true}) =>
      SizedBox(
        width: width,
        child: primary
            ? RensiButton.primary(
                label: label,
                focusNode: node,
                expand: true,
                onPressed: onPressed)
            : RensiButton(
                label: label,
                focusNode: node,
                expand: true,
                onPressed: onPressed),
      );
}
