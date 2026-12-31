import 'dart:io';

import 'package:flutter/foundation.dart';

/// Modelo de este aparato («Hisense 65A6H»), para etiquetar en la copia los
/// ajustes que dependen de él.
abstract final class DeviceModel {
  /// Simula otro aparato (pruebas y órdenes de QA).
  static String? override;

  static Future<String>? _cached;

  static Future<String> current() async =>
      override ?? await (_cached ??= _read());

  static Future<String> _read() async {
    if (!Platform.isAndroid) return Platform.operatingSystem;
    try {
      final maker = await _prop('ro.product.manufacturer');
      final model = await _prop('ro.product.model');
      return join(maker, model);
    } catch (_) {
      return 'Android';
    }
  }

  // `getprop` es ejecutable por cualquier app y evita un canal nativo.
  static Future<String> _prop(String name) async {
    final result = await Process.run('/system/bin/getprop', [name]);
    return '${result.stdout}'.trim();
  }

  @visibleForTesting
  static String join(String maker, String model) {
    if (model.isEmpty) return maker.isEmpty ? 'Android' : maker;
    if (maker.isEmpty ||
        model.toLowerCase().startsWith(maker.toLowerCase())) {
      return model;
    }
    return '$maker $model';
  }
}
