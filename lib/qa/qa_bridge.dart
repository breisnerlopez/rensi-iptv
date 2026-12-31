import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';

/// Lado Dart del puente nativo de la variante QA (`QaBridge.kt`, que solo
/// existe en `android/app/src/qa/`), y emisor de balizas.
class QaBridge {
  QaBridge._();
  static final QaBridge instance = QaBridge._();

  static const channel = MethodChannel('info.breisner.rensi.iptv/qa');

  bool _connected = false;

  /// Datos del proceso, o null si la app no es la variante QA (sin puente
  /// nativo no hay nada que atender). El puente se registra en el primer
  /// `onResume`, que puede llegar después de `main()`: de ahí los reintentos.
  Future<Map<String, Object?>?> connect({
    int attempts = 50,
    Duration every = const Duration(milliseconds: 200),
  }) async {
    for (var i = 0; i < attempts; i++) {
      try {
        final info = await channel.invokeMapMethod<String, Object?>('info');
        final pkg = info?['pkg'];
        if (pkg is! String || !pkg.endsWith('.qa')) return null;
        _connected = true;
        return info;
      } on MissingPluginException {
        await Future<void>.delayed(every);
      } on PlatformException {
        return null;
      }
    }
    return null;
  }

  /// Órdenes pendientes; el lado nativo entrega cada una una sola vez.
  Future<List<({Map<String, String> extras, String? uri})>> take() async {
    final raw = await channel.invokeListMethod<Object?>('take') ?? const [];
    return [
      for (final item in raw.whereType<Map<Object?, Object?>>())
        (
          extras: (item['extras'] as Map?)?.cast<String, String>() ?? const {},
          uri: item['uri'] as String?,
        ),
    ];
  }

  /// Mantiene pulsada una tecla; false si [key] no existe.
  Future<bool> hold(String key, int ms) async =>
      await channel.invokeMethod<bool>('hold', {'key': key, 'ms': ms}) ?? false;

  static Object? _scrub(Object? value) => switch (value) {
        final String s => scrubCredentials(s),
        final Map<Object?, Object?> m => {
            for (final MapEntry(:key, :value) in m.entries) '$key': _scrub(value),
          },
        final Iterable<Object?> l => [for (final v in l) _scrub(v)],
        // JSON no admite NaN ni infinito, y mpv devuelve ambos.
        final double d when !d.isFinite => null,
        _ => value,
      };

  /// Una línea JSON por evento en logcat, con etiqueta `RENSI_QA`.
  void beacon(String event, [Map<String, Object?> data = const {}]) {
    if (!_connected) return;
    final line = jsonEncode({
      'e': event,
      for (final MapEntry(:key, :value) in data.entries)
        if (value != null) key: _scrub(value),
    });
    unawaited(channel.invokeMethod<void>('log', line).catchError((_) {}));
  }

  @visibleForTesting
  void resetForTest() => _connected = false;
}
