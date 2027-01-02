// Modo Mando: aplica en la TV las teclas y el texto que envía el teléfono.
//
// Las teclas entran por el mismo camino que las del mando físico (los mensajes
// del motor), así que las reciben el foco, los atajos y el reproductor sin
// distinguirlas.
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import '../../design/design.dart';
import '../../services/app_lock.dart';
import '../../services/commands/tv_only_prompts.dart';

class CastRemoteInput {
  CastRemoteInput._();

  // nombre → (tecla física, tecla lógica, KEYCODE de Android)
  static final _keys = <String, (PhysicalKeyboardKey, LogicalKeyboardKey, int)>{
    'up': (PhysicalKeyboardKey.arrowUp, LogicalKeyboardKey.arrowUp, 19),
    'down': (PhysicalKeyboardKey.arrowDown, LogicalKeyboardKey.arrowDown, 20),
    'left': (PhysicalKeyboardKey.arrowLeft, LogicalKeyboardKey.arrowLeft, 21),
    'right': (
      PhysicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.arrowRight,
      22
    ),
    'ok': (PhysicalKeyboardKey.select, LogicalKeyboardKey.select, 23),
    'menu': (PhysicalKeyboardKey.contextMenu, LogicalKeyboardKey.contextMenu, 82),
  };

  /// Aplica la orden. Devuelve false si la tecla no se conoce o no había campo
  /// de texto con el foco.
  static bool handle(String key, {String? text}) {
    if (refuses(key)) return false;
    if (key == 'text') return _type(text ?? '');
    if (key == 'enter') return _submit();
    if (key == 'back') {
      // ATRÁS en Android llega como orden de navegación, no como tecla.
      ui.channelBuffers.push(
          SystemChannels.navigation.name,
          const JSONMethodCodec().encodeMethodCall(const MethodCall('popRoute')),
          (_) {});
      return true;
    }
    final k = _keys[key];
    if (k == null) return false;
    _send(k, ui.KeyEventType.down);
    _send(k, ui.KeyEventType.up);
    return true;
  }

  /// En una zona delicada el móvil puede subir, bajar y salir; nada más.
  static const _moves = {'up', 'down', 'back'};

  /// ¿Cede esta tecla ante lo que hay en la TV? Con la app cerrada con PIN o
  /// con una confirmación destructiva o el PIN en pantalla, todas; en una
  /// zona delicada (listas y cuentas, aparatos, copia), todas menos moverse y
  /// salir. La guarda está aquí para que valga por cualquier camino.
  static bool refuses(String key) {
    if (AppLock.locked.value || RensiDestructivePrompts.open) return true;
    if (!TvOnlyPrompts.active) return false;
    return !(TvOnlyPrompts.navigable && _moves.contains(key));
  }

  static void _send(
      (PhysicalKeyboardKey, LogicalKeyboardKey, int) k, ui.KeyEventType type) {
    final (physical, logical, code) = k;
    // Cada tecla llega del motor en dos mensajes: el dato y su forma antigua,
    // que es la que dispara el reparto al foco.
    ui.PlatformDispatcher.instance.onKeyData?.call(ui.KeyData(
      type: type,
      physical: physical.usbHidUsage,
      logical: logical.keyId,
      timeStamp: Duration.zero,
      character: null,
      synthesized: false,
    ));
    ui.channelBuffers.push(
        SystemChannels.keyEvent.name,
        SystemChannels.keyEvent.codec.encodeMessage(<String, Object>{
          'type': type == ui.KeyEventType.down ? 'keydown' : 'keyup',
          'keymap': 'android',
          'keyCode': code,
          'scanCode': 0,
          'plainCodePoint': 0,
          'codePoint': 0,
          'flags': 0,
          'metaState': 0,
          'source': 0x101,
          'deviceId': -1,
          'repeatCount': 0,
        }),
        (_) {});
  }

  static EditableTextState? get _field {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context is StatefulElement && context.state is EditableTextState) {
      return context.state as EditableTextState;
    }
    return context?.findAncestorStateOfType<EditableTextState>();
  }

  static bool _type(String text) {
    final field = _field;
    if (field == null) return false;
    field.userUpdateTextEditingValue(
      TextEditingValue(
          text: text, selection: TextSelection.collapsed(offset: text.length)),
      SelectionChangedCause.keyboard,
    );
    return true;
  }

  static bool _submit() {
    final field = _field;
    if (field == null) return false;
    field.performAction(field.widget.textInputAction ?? TextInputAction.done);
    return true;
  }
}
