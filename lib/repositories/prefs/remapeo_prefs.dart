import 'pref_key.dart';

/// Claves, secretos y tablas del flujo «remapeo».
/// Cómo se añade uno: lib/repositories/prefs/README.md
const remapeoPrefs = PrefsFragment(
  'remapeo',
  keys: [
    // Viaja entero: cada tecla aprendida lleva el modelo donde se aprendió, y
    // en otro queda inactiva (`KeyBindings.deviceModel`).
    PrefKey<String>('remote_bindings_v1', defaultValue: ''),
    PrefKey<String>(
      'remote_keys_seen_v1',
      defaultValue: '',
      scope: PrefScope.device,
      reason: 'qué botones manda este mando en este aparato',
    ),
  ],
);
