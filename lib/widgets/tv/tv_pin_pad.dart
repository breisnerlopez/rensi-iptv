import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/redesign/rensi_widgets.dart';
import 'package:rensi_iptv/utils/app_themes.dart';
import 'package:rensi_iptv/widgets/tv/focus_highlight.dart';

/// Numeric entry for a remote: a 3×4 pad worked with the D-pad and OK, which
/// also takes digit keys from remotes that have them.
///
/// The system keyboard is the wrong tool for four digits: it covers half the
/// panel and needs an extra press to open and another to close.
class TvPinPad extends StatefulWidget {
  const TvPinPad({
    super.key,
    required this.value,
    required this.onChanged,
    required this.onSubmit,
    this.maxLength = 12,
    this.firstKey,
  });

  final String value;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmit;
  final int maxLength;

  /// El foco del «1», para volver a él al empezar otra vez.
  final FocusNode? firstKey;

  @override
  State<TvPinPad> createState() => _TvPinPadState();
}

class _TvPinPadState extends State<TvPinPad> {
  static const double _keyWidth = 72;
  static const double _keyHeight = 44;
  static const double _gap = 6;

  static final Map<LogicalKeyboardKey, String> _digits = {
    LogicalKeyboardKey.digit0: '0',
    LogicalKeyboardKey.digit1: '1',
    LogicalKeyboardKey.digit2: '2',
    LogicalKeyboardKey.digit3: '3',
    LogicalKeyboardKey.digit4: '4',
    LogicalKeyboardKey.digit5: '5',
    LogicalKeyboardKey.digit6: '6',
    LogicalKeyboardKey.digit7: '7',
    LogicalKeyboardKey.digit8: '8',
    LogicalKeyboardKey.digit9: '9',
    LogicalKeyboardKey.numpad0: '0',
    LogicalKeyboardKey.numpad1: '1',
    LogicalKeyboardKey.numpad2: '2',
    LogicalKeyboardKey.numpad3: '3',
    LogicalKeyboardKey.numpad4: '4',
    LogicalKeyboardKey.numpad5: '5',
    LogicalKeyboardKey.numpad6: '6',
    LogicalKeyboardKey.numpad7: '7',
    LogicalKeyboardKey.numpad8: '8',
    LogicalKeyboardKey.numpad9: '9',
  };

  void _add(String digit) {
    if (widget.value.length < widget.maxLength) {
      widget.onChanged(widget.value + digit);
    }
  }

  void _erase() {
    if (widget.value.isNotEmpty) {
      widget.onChanged(widget.value.substring(0, widget.value.length - 1));
    }
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final digit = _digits[event.logicalKey];
    if (digit != null) {
      _add(digit);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.backspace ||
        event.logicalKey == LogicalKeyboardKey.delete) {
      _erase();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Widget _key(String label,
      {required VoidCallback onTap,
      IconData? icon,
      bool autofocus = false,
      FocusNode? focusNode}) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(_gap / 2),
      child: SizedBox(
        width: _keyWidth,
        height: _keyHeight,
        child: FocusHighlight(
          borderRadius: BorderRadius.circular(12),
          child: Material(
            color: rensi(context).surface2,
            borderRadius: BorderRadius.circular(9),
            child: Semantics(
              button: true,
              label: label,
              excludeSemantics: true,
              child: InkWell(
                autofocus: autofocus,
                focusNode: focusNode,
                borderRadius: BorderRadius.circular(9),
                onTap: onTap,
                child: Center(
                  child: icon != null
                      ? Icon(icon, size: 22, color: theme.colorScheme.onSurface)
                      : Text(
                          label,
                          style: TextStyle(
                            fontSize: AppThemes.h3Size,
                            fontWeight: FontWeight.w600,
                            color: theme.colorScheme.onSurface,
                          ),
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurface;
    final length = widget.value.length;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // What has been typed, never the digits: the room can see the panel.
          SizedBox(
            height: 28,
            child: Semantics(
              label: '$length',
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < (length < 4 ? 4 : length); i++)
                    Container(
                      width: 12,
                      height: 12,
                      margin: const EdgeInsets.symmetric(horizontal: 5),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: i < length ? color : Colors.transparent,
                        border: Border.all(color: color, width: 1.5),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          // A keypad reads left to right in every locale.
          Directionality(
            textDirection: TextDirection.ltr,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final row in const ['123', '456', '789'])
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final d in row.split(''))
                        _key(d,
                            onTap: () => _add(d),
                            autofocus: d == '1',
                            focusNode: d == '1' ? widget.firstKey : null),
                    ],
                  ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _key(context.loc.key_backspace,
                        icon: Icons.backspace_outlined, onTap: _erase),
                    _key('0', onTap: () => _add('0')),
                    _key(context.loc.confirm,
                        icon: Icons.check, onTap: widget.onSubmit),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
