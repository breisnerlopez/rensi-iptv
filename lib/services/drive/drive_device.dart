import 'dart:io';

import 'package:rensi_iptv/repositories/prefs/drive_prefs.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

/// La identidad de este aparato: la única, para las copias, para «Mis
/// aparatos» y para la red local (que la lee, no la escribe). Contrato en
/// `docs/dev/servicio-de-control.md` de la rama de la red local.
class DriveDevice {
  const DriveDevice({required this.id, required this.name});

  /// Identificador estable de la instalación (el mismo de casting).
  final String id;
  final String name;

  static String? _model;

  /// Lo más largo que admite un nombre: cabe en una marca de Drive (124 bytes
  /// con su clave) aunque cada letra ocupe cuatro.
  static const maxNameLength = 24;

  static Future<DriveDevice> current() async {
    final id = await UserPreferences.getCastDeviceId();
    var name = cleanName(await driveDeviceName.read());
    // Quien ya le puso nombre a la tele para recibir envíos lo conserva.
    if (name.isEmpty) name = cleanName(await UserPreferences.getCastTvName());
    return DriveDevice(id: id, name: name.isEmpty ? await model() : name);
  }

  /// El nombre de fábrica: marca y modelo.
  static Future<String> model() async =>
      cleanName(_model ??= await _readModel());

  /// Pone nombre a este aparato. Vacío = volver al modelo.
  static Future<void> rename(String name) =>
      driveDeviceName.write(cleanName(name));

  /// Una línea, sin espacios de sobra y con un largo que Drive admite.
  static String cleanName(String raw) {
    final one = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    final runes = one.runes.toList();
    return runes.length <= maxNameLength
        ? one
        : String.fromCharCodes(runes.take(maxNameLength)).trim();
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
