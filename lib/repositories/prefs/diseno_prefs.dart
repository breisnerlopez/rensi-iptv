import 'pref_key.dart';

/// Claves, secretos y tablas del flujo «diseno».
/// Cómo se añade uno: lib/repositories/prefs/README.md

/// La escribe `TelevisionSignal`; aquí solo se declara para la copia.
const deviceIsTelevision = PrefKey<bool>(
  'device_is_television',
  defaultValue: false,
  scope: PrefScope.device,
  reason: 'qué clase de aparato es este, no una elección',
);

final disenoPrefs = PrefsFragment('diseno', keys: [deviceIsTelevision]);
