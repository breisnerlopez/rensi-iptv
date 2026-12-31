import 'dart:async';

import 'package:flutter/services.dart';

/// Lo que los controles táctiles piden al teléfono: brillo de ESTA ventana (no el
/// del sistema), volumen multimedia y botones de la imagen en imagen. Lado
/// nativo: `TouchPlayerPlugin.kt`. Sin él (tests, otras plataformas) no hace nada.
class TouchDevice {
  TouchDevice._() {
    channel.setMethodCallHandler((call) async {
      if (call.method == 'pipAction') _pip.add(call.arguments as String);
    });
  }

  static final TouchDevice instance = TouchDevice._();
  static const channel = MethodChannel('info.breisner.rensi.iptv/touch_player');

  final StreamController<String> _pip = StreamController.broadcast();

  /// `toggle`, `back` o `forward`, desde la ventana flotante.
  Stream<String> get pipActions => _pip.stream;

  Future<double?> brightness() => _call<double>('getBrightness');
  Future<double?> volume() => _call<double>('getVolume');

  /// Si hay una pantalla táctil conectada; null si no se sabe.
  Future<bool?> hasTouchscreen() => _call<bool>('hasTouchscreen');

  Future<void> setBrightness(double v) =>
      _call<void>('setBrightness', v.clamp(0.01, 1.0));

  /// Devuelve el brillo al que tenga puesto el teléfono.
  Future<void> resetBrightness() => _call<void>('setBrightness', -1.0);

  Future<void> setVolume(double v) =>
      _call<void>('setVolume', v.clamp(0.0, 1.0));

  /// Botones de la ventana flotante, con sus nombres para el lector de pantalla.
  Future<void> setPipControls({
    required bool playing,
    required bool seekable,
    required String toggle,
    required String back,
    required String forward,
  }) => _call<void>('pipControls', {
    'playing': playing,
    'seekable': seekable,
    'toggle': toggle,
    'back': back,
    'forward': forward,
  });

  Future<T?> _call<T>(String method, [Object? args]) async {
    try {
      return await channel.invokeMethod<T>(method, args);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}

/// Orientación pedida con el botón «Girar». Sin pedirla manda el teléfono.
///
/// Es global porque el reproductor puede volver a montar sus controles (al
/// reintentar, por ejemplo) y la pantalla no debe girar dos veces por eso.
abstract final class TouchOrientation {
  static List<DeviceOrientation>? _forced;
  static Timer? _release;

  static bool get isForced => _forced != null;

  static void attach() => _release?.cancel();

  static Future<void> force({required bool landscape}) {
    _forced = landscape
        ? const [
            DeviceOrientation.landscapeLeft,
            DeviceOrientation.landscapeRight,
          ]
        : const [DeviceOrientation.portraitUp];
    return SystemChrome.setPreferredOrientations(_forced!);
  }

  static Future<void> free() {
    _forced = null;
    return SystemChrome.setPreferredOrientations(const []);
  }

  static void detach() {
    if (_forced == null) return;
    _release?.cancel();
    _release = Timer(const Duration(milliseconds: 600), free);
  }
}
