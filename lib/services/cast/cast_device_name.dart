// Nombre legible de este aparato para el otro extremo del casting.
import 'dart:io';

class CastDeviceName {
  CastDeviceName._();

  static String? _model;

  /// Modelo del aparato («HISENSE 65A6K»), o '' si no se puede saber.
  static Future<String> model() async {
    final cached = _model;
    if (cached != null) return cached;
    if (!Platform.isAndroid) return _model = '';
    final brand = await _prop('ro.product.manufacturer');
    final model = await _prop('ro.product.model');
    return _model = describe(brand, model);
  }

  /// Junta marca y modelo sin repetir la marca.
  static String describe(String brand, String model) {
    if (model.isEmpty) return brand;
    if (brand.isEmpty || model.toLowerCase().startsWith(brand.toLowerCase())) {
      return model;
    }
    return '${brand[0].toUpperCase()}${brand.substring(1)} $model';
  }

  static Future<String> _prop(String name) async {
    try {
      final r = await Process.run('getprop', [name])
          .timeout(const Duration(seconds: 1));
      return (r.stdout as String).trim();
    } catch (_) {
      return '';
    }
  }
}
