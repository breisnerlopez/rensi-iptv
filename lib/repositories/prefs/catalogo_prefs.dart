import 'pref_key.dart';

/// Claves, secretos y tablas del flujo «catalogo».
/// Cómo se añade uno: lib/repositories/prefs/README.md
const catalogoPrefs = PrefsFragment(
  'catalogo',
  keys: [
    PrefKey<String>('catalog_view_movies', defaultValue: ''),
    PrefKey<String>('catalog_view_series', defaultValue: ''),
    PrefKey<String>(
      'catalog_focus_memory',
      defaultValue: '',
      scope: PrefScope.device,
      reason: 'dónde se quedó el foco en este aparato',
    ),
  ],
);
