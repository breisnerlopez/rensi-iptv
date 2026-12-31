import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/detail/detail_widgets.dart';

/// Dígito 0–9 de una tecla (fila superior o teclado numérico), o null.
int? digitOf(LogicalKeyboardKey key) {
  final row = _row.indexOf(key);
  if (row >= 0) return row;
  final pad = _pad.indexOf(key);
  return pad >= 0 ? pad : null;
}

final _row = [
  LogicalKeyboardKey.digit0,
  LogicalKeyboardKey.digit1,
  LogicalKeyboardKey.digit2,
  LogicalKeyboardKey.digit3,
  LogicalKeyboardKey.digit4,
  LogicalKeyboardKey.digit5,
  LogicalKeyboardKey.digit6,
  LogicalKeyboardKey.digit7,
  LogicalKeyboardKey.digit8,
  LogicalKeyboardKey.digit9,
];
final _pad = [
  LogicalKeyboardKey.numpad0,
  LogicalKeyboardKey.numpad1,
  LogicalKeyboardKey.numpad2,
  LogicalKeyboardKey.numpad3,
  LogicalKeyboardKey.numpad4,
  LogicalKeyboardKey.numpad5,
  LogicalKeyboardKey.numpad6,
  LogicalKeyboardKey.numpad7,
  LogicalKeyboardKey.numpad8,
  LogicalKeyboardKey.numpad9,
];

/// Teclado numérico propio para saltar a un episodio. Devuelve un número que
/// existe en [numbers], o null si se cierra. Admite también los dígitos del
/// mando («123») y se puede manejar entero con la cruceta.
Future<int?> showGotoEpisode(
  BuildContext context, {
  required List<int> numbers,
  required String seasonName,
  int? firstDigit,
}) => showDetailPanel<int>(
  context,
  title: context.loc.fic_goto_title,
  subtitle:
      '$seasonName · '
      '${context.loc.fic_goto_range(numbers.first, numbers.last)}',
  width: 300,
  builder: (context) => _Keypad(numbers: numbers, firstDigit: firstDigit),
);

class _Keypad extends StatefulWidget {
  const _Keypad({required this.numbers, this.firstDigit});
  final List<int> numbers;
  final int? firstDigit;

  @override
  State<_Keypad> createState() => _KeypadState();
}

class _KeypadState extends State<_Keypad> {
  late String _typed = widget.firstDigit?.toString() ?? '';
  bool _missing = false;

  // Con un dígito ya marcado desde el mando, OK debe ir directo.
  late final _go = FocusNode(debugLabel: 'ir');

  int get _maxLength => widget.numbers.last.toString().length;

  @override
  void dispose() {
    _go.dispose();
    super.dispose();
  }

  void _digit(int d) {
    setState(() {
      _missing = false;
      // Con el campo lleno se empieza otro número: corregir no exige borrar.
      _typed = _typed.length >= _maxLength ? '$d' : '$_typed$d';
      if (_typed == '0' && !widget.numbers.contains(0)) _typed = '';
    });
    // Ya no caben más cifras: el siguiente OK es «Ir».
    if (_typed.length >= _maxLength) _go.requestFocus();
  }

  void _erase() => setState(() {
    _missing = false;
    if (_typed.isNotEmpty) _typed = _typed.substring(0, _typed.length - 1);
  });

  void _submit() {
    final n = int.tryParse(_typed);
    if (n == null) return;
    if (!widget.numbers.contains(n)) {
      setState(() => _missing = true);
      return;
    }
    Navigator.of(context).pop(n);
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    Widget key(
      String id,
      Widget child,
      VoidCallback onPressed, {
      bool autofocus = false,
      FocusNode? node,
      Color? fill,
      RensiToneData? tone,
    }) => Expanded(
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: RensiFocusable(
          key: ValueKey('f:ir:$id'),
          autofocus: autofocus,
          focusNode: node,
          fill: fill ?? c.surface2,
          tone: tone,
          onPressed: onPressed,
          child: SizedBox(height: 44, child: Center(child: child)),
        ),
      ),
    );
    Widget digit(int d) => key(
      '$d',
      Text('$d', style: t.heading),
      () => _digit(d),
      autofocus: d == 1 && widget.firstDigit == null,
    );

    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, e) {
        final d = digitOf(e.logicalKey);
        if (d != null) {
          if (e is KeyDownEvent) _digit(d);
          return KeyEventResult.handled;
        }
        if (e.logicalKey == LogicalKeyboardKey.backspace) {
          if (e is! KeyUpEvent) _erase();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              height: 52,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: c.surfaceLow,
                borderRadius: RensiRadius.controlAll,
                border: Border.all(color: _missing ? c.error : c.hairline2),
              ),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  _typed.isEmpty ? '–' : _typed,
                  key: const ValueKey('ir:valor'),
                  style: t.heading.copyWith(
                    fontSize: 24,
                    color: _typed.isEmpty ? c.text3 : c.text,
                  ),
                ),
              ),
            ),
            SizedBox(
              height: linesHeight(context, t.label, 2) + 8,
              child: Center(
                child: _missing
                    ? Text(
                        loc.fic_goto_missing(int.parse(_typed)),
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        style: t.label.copyWith(color: c.errorText),
                      )
                    : null,
              ),
            ),
            for (final row in const [
              [1, 2, 3],
              [4, 5, 6],
              [7, 8, 9],
            ])
              Row(children: [for (final d in row) digit(d)]),
            Row(
              children: [
                key(
                  'borrar',
                  Icon(
                    Icons.backspace_outlined,
                    size: 20,
                    semanticLabel: loc.fic_goto_erase,
                  ),
                  _erase,
                ),
                digit(0),
                key(
                  'ir',
                  Text(loc.fic_goto_go, style: t.bodyStrong),
                  _submit,
                  node: _go,
                  autofocus: widget.firstDigit != null,
                  fill: c.accentInk,
                  tone: RensiToneData(
                    primary: c.onAccent,
                    secondary: c.onAccent,
                    tertiary: c.onAccent,
                    accent: c.onAccent,
                    gold: c.onAccent,
                    focused: false,
                    onPlate: false,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
