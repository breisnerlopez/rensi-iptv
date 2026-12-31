import 'pref_key.dart';

/// Claves, secretos y tablas del flujo «fichas».
/// Cómo se añade uno: lib/repositories/prefs/README.md
const fichasPrefs = PrefsFragment(
  'fichas',
  keys: [
    PrefKey<String>(
      'fichas.series_fetched',
      defaultValue: '',
      scope: PrefScope.cache,
      reason: 'cuándo se descargó cada serie en este aparato; se vuelve a pedir',
    ),
  ],
);
