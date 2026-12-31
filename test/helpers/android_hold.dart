import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Un mando de Android TV de verdad: `repeatCount > 0` a los 400 ms y después
/// cada 50, y la marca de tiempo tal como la entrega el motor (milisegundos de
/// `getEventTime()` que Dart lee como microsegundos). `sendKeyRepeatEvent` las
/// manda todas a cero, y por eso no veía el fallo.
Future<int> holdAndroidKey(
    WidgetTester tester, LogicalKeyboardKey key, Duration time) async {
  var ms = 93784211; // el aparato lleva un día encendido
  Future<void> send(ui.KeyEventType type) async {
    final raw = KeyEventSimulator.getKeyData(key,
        platform: 'android', isDown: type != ui.KeyEventType.up);
    ServicesBinding.instance.keyEventManager.handleKeyData(ui.KeyData(
      type: type,
      physical: _physical[key]!.usbHidUsage,
      logical: key.keyId,
      timeStamp: Duration(microseconds: ms),
      character: null,
      synthesized: false,
    ));
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        SystemChannels.keyEvent.name,
        SystemChannels.keyEvent.codec.encodeMessage(raw),
        (_) {});
  }

  Future<void> wait(int step) async {
    ms += step;
    await tester.pump(Duration(milliseconds: step));
  }

  var repeats = 0;
  await send(ui.KeyEventType.down);
  await wait(400);
  for (var t = 400; t < time.inMilliseconds; t += 50) {
    await send(ui.KeyEventType.repeat);
    repeats++;
    await wait(50);
  }
  await send(ui.KeyEventType.up);
  await tester.pump();
  return repeats;
}

final _physical = {
  LogicalKeyboardKey.arrowUp: PhysicalKeyboardKey.arrowUp,
  LogicalKeyboardKey.arrowDown: PhysicalKeyboardKey.arrowDown,
  LogicalKeyboardKey.arrowLeft: PhysicalKeyboardKey.arrowLeft,
  LogicalKeyboardKey.arrowRight: PhysicalKeyboardKey.arrowRight,
  LogicalKeyboardKey.select: PhysicalKeyboardKey.select,
};
