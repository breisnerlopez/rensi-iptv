import 'package:flutter/services.dart';

/// Atajos del teclado físico en teléfono y tableta. En TV no existen: el mando
/// no los tiene y no pueden interferir con sus teclas.
sealed class ShellShortcut {
  const ShellShortcut();

  static const List<LogicalKeyboardKey> _digits = [
    LogicalKeyboardKey.digit1, LogicalKeyboardKey.digit2, //
    LogicalKeyboardKey.digit3, LogicalKeyboardKey.digit4,
    LogicalKeyboardKey.digit5,
  ];

  /// Ctrl (o Cmd) + 1…5: sección. Ctrl+F: Buscar. Ctrl+coma: Ajustes.
  static ShellShortcut? of(KeyEvent event, HardwareKeyboard keyboard) {
    if (event is! KeyDownEvent ||
        !(keyboard.isControlPressed || keyboard.isMetaPressed) ||
        keyboard.isAltPressed ||
        keyboard.isShiftPressed) {
      return null;
    }
    final at = _digits.indexOf(event.logicalKey);
    if (at >= 0) return ShortcutSection(at);
    if (event.logicalKey == LogicalKeyboardKey.keyF) {
      return const ShortcutSearch();
    }
    if (event.logicalKey == LogicalKeyboardKey.comma) {
      return const ShortcutSettings();
    }
    return null;
  }
}

class ShortcutSection extends ShellShortcut {
  const ShortcutSection(this.index);

  /// Posición en la barra, desde 0.
  final int index;
}

class ShortcutSearch extends ShellShortcut {
  const ShortcutSearch();
}

class ShortcutSettings extends ShellShortcut {
  const ShortcutSettings();
}
