import 'pref_key.dart';

/// Claves, secretos y tablas del flujo «trakt».
/// Cómo se añade uno: lib/repositories/prefs/README.md
final traktPrefs = PrefsFragment(
  'trakt',
  keys: [
    for (final name in const [
      'trakt_enabled',
      'trakt_sync_scrobble',
      'trakt_sync_history',
      'trakt_sync_progress',
      'trakt_sync_watchlist',
    ])
      PrefKey<bool>(name, defaultValue: true),
    const PrefKey<String>(
      'trakt_client_id_custom',
      defaultValue: '',
      isAccount: true,
    ),
    // Títulos que el usuario emparejó a mano.
    const PrefKey<String>('trakt_matches', defaultValue: ''),
    const PrefKey<String>(
      'qa_base_trakt',
      defaultValue: '',
      scope: PrefScope.device,
      reason: 'dirección del Trakt simulado, solo en compilaciones QA',
    ),
  ],
  secrets: const [SecretPref('trakt.tokens', isAccount: true)],
);
