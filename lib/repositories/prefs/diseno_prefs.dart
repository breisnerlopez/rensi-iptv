import 'pref_key.dart';

/// Claves, secretos y tablas del flujo «diseno».
/// Cómo se añade uno: lib/repositories/prefs/README.md
const disenoPrefs = PrefsFragment(
  'diseno',
  keys: [
    PrefKey<double>('tv_text_scale', defaultValue: 1),
    PrefKey<bool>('tv_reduce_motion', defaultValue: false),
  ],
);
