import 'pref_key.dart';

/// Claves, secretos y tablas del flujo «nav».
/// Cómo se añade uno: lib/repositories/prefs/README.md
const navPrefs = PrefsFragment(
  'nav',
  keys: [
    PrefKey<String>(
      'last_section',
      defaultValue: '',
      scope: PrefScope.device,
      reason: 'dónde estaba la app en este aparato al cerrarse: posición, no '
          'preferencia',
    ),
    PrefKey<String>(
      'focus_memory',
      defaultValue: '',
      scope: PrefScope.device,
      reason: 'dónde se quedó el foco en este aparato',
    ),
  ],
);
