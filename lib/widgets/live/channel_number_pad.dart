import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';

/// Teclado de cifras propio para ir a un canal por su número. Devuelve null si
/// se cierra sin elegir.
Future<int?> showChannelNumberPad(BuildContext context) => remoteNavigable(context, () => showDialog<int>(
      context: context,
      barrierColor: RensiColors.of(context).scrim,
      builder: (_) => const RensiTextScale(child: _NumberPad()),
    ));

class _NumberPad extends StatefulWidget {
  const _NumberPad();

  @override
  State<_NumberPad> createState() => _NumberPadState();
}

class _NumberPadState extends State<_NumberPad> {
  static const int _max = 5;
  String _value = '';

  void _add(String digit) {
    if (_value.length < _max) setState(() => _value += digit);
  }

  void _erase() {
    if (_value.isEmpty) return;
    setState(() => _value = _value.substring(0, _value.length - 1));
  }

  void _go() {
    final n = int.tryParse(_value);
    if (n != null) Navigator.of(context).pop(n);
  }

  /// Un mando con cifras escribe sin pasar por las teclas dibujadas.
  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final ch = event.character ?? event.logicalKey.keyLabel;
    if (RegExp(r'^[0-9]$').hasMatch(ch)) {
      _add(ch);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.backspace) {
      _erase();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final loc = context.loc;

    Widget cell(String id, Widget child, VoidCallback onTap,
            {bool autofocus = false, String? label}) =>
        Padding(
          padding: const EdgeInsets.all(4),
          child: RensiFocusable(
            key: ValueKey('f:number:$id'),
            autofocus: autofocus,
            reveal: const RensiReveal.none(),
            fill: c.surface2,
            onPressed: onTap,
            semanticLabel: label,
            child: SizedBox(
                width: 72, height: 48, child: Center(child: child)),
          ),
        );
    Widget digit(String d) =>
        cell(d, Text(d, style: t.heading), () => _add(d), autofocus: d == '1');

    return Dialog(
      backgroundColor: c.surface,
      shape: const RoundedRectangleBorder(borderRadius: RensiRadius.containerAll),
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: Padding(
          padding: const EdgeInsets.all(RensiSpace.s5),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(loc.nav_live_jump,
                  style: t.heading.copyWith(color: c.text)),
              const SizedBox(height: RensiSpace.s2),
              Text(_value.isEmpty ? '—' : _value,
                  key: const ValueKey('number_value'),
                  style: t.display.copyWith(
                      color: _value.isEmpty ? c.text3 : c.text)),
              const SizedBox(height: RensiSpace.s3),
              // Un teclado de cifras se lee de izquierda a derecha en todos los
              // idiomas.
              Directionality(
                textDirection: TextDirection.ltr,
                child: Column(children: [
                  for (final row in const ['123', '456', '789'])
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      for (final d in row.split('')) digit(d),
                    ]),
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    cell('erase', const Icon(RensiIcons.backspace), _erase,
                        label: loc.key_backspace),
                    digit('0'),
                    cell('go', const Icon(RensiIcons.check), _go,
                        label: loc.confirm),
                  ]),
                ]),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
