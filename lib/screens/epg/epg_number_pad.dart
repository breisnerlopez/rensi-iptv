import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';

/// Teclado numérico propio para «Ir al canal…»: el mando no tiene dígitos.
/// Devuelve el número, o null si se cancela.
Future<int?> showEpgNumberPad(BuildContext context, {required int max}) =>
    remoteNavigable(context, () => showRensiPanel<int>(
      context,
      title: context.loc.epg_go_number,
      width: 288,
      builder: (context) => const _Pad(),
    ));

class _Pad extends StatefulWidget {
  const _Pad();
  @override
  State<_Pad> createState() => _PadState();
}

class _PadState extends State<_Pad> {
  String _value = '';

  void _add(int digit) {
    if (_value.length >= 5 || (_value.isEmpty && digit == 0)) return;
    setState(() => _value += '$digit');
  }

  void _delete() {
    if (_value.isNotEmpty) {
      setState(() => _value = _value.substring(0, _value.length - 1));
    }
  }

  void _go() {
    final n = int.tryParse(_value);
    if (n != null) Navigator.of(context).pop(n);
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final digit = int.tryParse(e.character ?? '');
    if (digit != null) {
      _add(digit);
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.backspace) {
      _delete();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    Widget key(int digit) => Expanded(
          child: Padding(
            padding: const EdgeInsets.all(RensiSpace.s1),
            child: RensiFocusable(
              key: ValueKey('f:numero:$digit'),
              autofocus: digit == 1,
              fill: c.surface2,
              semanticLabel: '$digit',
              onPressed: () => _add(digit),
              child: SizedBox(
                height: RensiMetrics.of(context).buttonHeight,
                child: Center(child: Text('$digit', style: t.heading)),
              ),
            ),
          ),
        );
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.only(bottom: RensiSpace.s2),
            child: Text(
              _value.isEmpty ? '—' : _value,
              key: const ValueKey('epg:numero'),
              style: t.title.copyWith(
                  fontFamily: RensiFonts.ui, color: c.text),
            ),
          ),
          for (final row in const [
            [1, 2, 3],
            [4, 5, 6],
            [7, 8, 9],
          ])
            Row(children: [for (final d in row) key(d)]),
          Row(children: [
            Expanded(
              child: Center(
                child: RensiIconButton(
                  key: const ValueKey('f:numero:borrar'),
                  icon: RensiIcons.backspace,
                  label: context.loc.key_backspace,
                  onPressed: _delete,
                ),
              ),
            ),
            key(0),
            Expanded(
              child: Center(
                child: RensiIconButton(
                  key: const ValueKey('f:numero:ir'),
                  icon: RensiIcons.check,
                  label: context.loc.epg_go,
                  onPressed: _go,
                ),
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}
