import 'package:flutter/material.dart';
import 'package:rensi_iptv/alma/arranque.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

/// Preferencias de presentación que afectan a TODA la interfaz: tamaño de texto
/// en TV y reducción de animaciones. Se cargan una vez al arrancar ([load]) y
/// notifican al cambiar.
class RensiDisplay extends ChangeNotifier {
  RensiDisplay._();

  static final RensiDisplay instance = RensiDisplay._();

  /// Valores que ofrece el ajuste «Tamaño del texto» en TV.
  static const List<double> textScales = [1.0, 1.15, 1.3];

  double _tvTextScale = 1.0;
  bool _reduceMotion = false;

  double get tvTextScale => _tvTextScale;
  bool get reduceMotion => _reduceMotion;

  /// Lee lo guardado. Llamar al arrancar y tras restaurar una copia.
  ///
  /// Quien tenía agrandado el texto del sistema veía «todo grande» (el antiguo
  /// escalado de TV se apagaba); si aún no eligió tamaño, empieza en 1,15.
  Future<void> load() async {
    var scale = await UserPreferences.getTvTextScale();
    if (scale == null) {
      final system = WidgetsBinding
          .instance.platformDispatcher.textScaleFactor;
      if (ResponsiveHelper.isTelevisionDevice && system != 1.0) {
        scale = 1.15;
        await UserPreferences.setTvTextScale(scale);
      }
    }
    _tvTextScale = scale ?? 1.0;
    _reduceMotion = await UserPreferences.getTvReduceMotion();
    // Con las mismas preferencias, ya en memoria: así los interruptores de
    // «Detalles con alma» son los buenos desde el primer fotograma y ninguna
    // pantalla salta de «apagado» a «encendido» al pintarse por primera vez.
    // Nunca lanza: un fallo aquí no puede tumbar el arranque.
    await AlmaSwitches.readOrFactory();
    notifyListeners();
  }

  Future<void> setTvTextScale(double value) async {
    _tvTextScale = value.clamp(1.0, 1.3);
    notifyListeners();
    await UserPreferences.setTvTextScale(_tvTextScale);
  }

  Future<void> setReduceMotion(bool value) async {
    _reduceMotion = value;
    notifyListeners();
    await UserPreferences.setTvReduceMotion(value);
  }

  /// Fija valores sin persistir (tests y galería).
  @visibleForTesting
  void debugSet({double tvTextScale = 1.0, bool reduceMotion = false}) {
    _tvTextScale = tvTextScale;
    _reduceMotion = reduceMotion;
    notifyListeners();
  }
}
