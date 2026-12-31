import 'dart:io';

import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

/// Cómo se presenta este aparato en la lista de copias.
class DriveDevice {
  const DriveDevice({required this.id, required this.name});

  /// Identificador estable de la instalación (el mismo de casting).
  final String id;
  final String name;

  static String? _model;

  static Future<DriveDevice> current() async {
    final id = await UserPreferences.getCastDeviceId();
    _model ??= await _readModel();
    return DriveDevice(id: id, name: _model!);
  }

  static Future<String> _readModel() async {
    final fallback = ResponsiveHelper.isTelevisionDevice ? 'TV' : 'Android';
    if (!Platform.isAndroid) return fallback;
    try {
      // Sin complemento nativo: `getprop` es legible por cualquier app.
      Future<String> prop(String key) async =>
          '${(await Process.run('getprop', [key])).stdout}'.trim();
      final brand = await prop('ro.product.manufacturer');
      final model = await prop('ro.product.model');
      if (model.isEmpty) return fallback;
      final full = model.toLowerCase().startsWith(brand.toLowerCase())
          ? model
          : '$brand $model';
      return full.trim();
    } catch (_) {
      return fallback;
    }
  }
}
