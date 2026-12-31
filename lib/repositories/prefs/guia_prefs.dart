import 'pref_key.dart';

/// Claves, secretos y tablas del flujo «guia».
/// Cómo se añade uno: lib/repositories/prefs/README.md
const guiaPrefs = PrefsFragment(
  'guia',
  keys: [
    PrefKey<String>('epg_sources', defaultValue: '[]'),
    // Canales asignados a mano a una guía.
    PrefKey<String>('epg_overrides', defaultValue: '{}'),
    PrefKey<int>('epg_retention_days', defaultValue: 1),
    PrefKey<int>('epg_future_days', defaultValue: 7),
    PrefKey<int>('epg_auto_refresh_h', defaultValue: 12),
    PrefKey<bool>('epg_phone_list', defaultValue: false),
  ],
);
