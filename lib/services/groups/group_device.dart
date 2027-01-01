import 'dart:io';

import 'package:rensi_iptv/utils/responsive_helper.dart';

String? _model;

/// El nombre comercial del aparato («Chromecast», «SHIELD Android TV»), para
/// que los demás sepan desde dónde ve cada uno. No identifica a nadie.
Future<String> groupDeviceName() async => _model ??= await _read();

Future<String> _read() async {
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
    final name = full.trim();
    return name.length > 40 ? name.substring(0, 40) : name;
  } catch (_) {
    return fallback;
  }
}
