import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/tv/focus_highlight.dart';

class SliderTileWidget extends StatelessWidget {
  final IconData icon;
  final String label;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;

  /// How much one LEFT/RIGHT press changes the value on a television. Defaults
  /// to one division.
  final double? step;

  const SliderTileWidget({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
    this.step,
  });

  /// A stock [Slider] takes all four arrows (outside directional navigation
  /// mode, which Android TV does not report): UP/DOWN changed the value and the
  /// focus could never leave. With a remote the whole tile is one stop: LEFT and
  /// RIGHT adjust, UP and DOWN move on.
  KeyEventResult _onKey(BuildContext context, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final forward = Directionality.of(context) == TextDirection.ltr
        ? LogicalKeyboardKey.arrowRight
        : LogicalKeyboardKey.arrowLeft;
    if (event.logicalKey != LogicalKeyboardKey.arrowRight &&
        event.logicalKey != LogicalKeyboardKey.arrowLeft) {
      return KeyEventResult.ignored;
    }
    final by = step ?? (max - min) / divisions;
    final next = (event.logicalKey == forward ? value + by : value - by)
        .clamp(min, max)
        .toDouble();
    if (next != value) onChanged(next);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    if (!ResponsiveHelper.isTenFoot(context)) return _tile(context);
    return FocusHighlight(
      scale: 1,
      child: Focus(
        onKeyEvent: (_, event) => _onKey(context, event),
        child: ExcludeFocus(child: _tile(context)),
      ),
    );
  }

  Widget _tile(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Üst kısım: Icon, Label ve Value
          Row(
            children: [
              Icon(
                icon,
                size: 18,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  value.toStringAsFixed(1),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SliderTheme(
            data: SliderTheme.of(context),
            child: Slider(
              value: value.clamp(min, max).toDouble(),
              min: min,
              max: max,
              divisions: divisions,
              label: value.toStringAsFixed(1),
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }
}
