import 'pref_key.dart';

/// Claves, secretos y tablas del flujo «controles».
/// Cómo se añade uno: lib/repositories/prefs/README.md
const controlesPrefs = PrefsFragment(
  'controles',
  keys: [
    PrefKey<String>('player_menu_duration', defaultValue: 'normal'),
    PrefKey<bool>('autoplay_next', defaultValue: true),
    PrefKey<int>('next_episode_card_s', defaultValue: 30),
    PrefKey<bool>('still_there_enabled', defaultValue: true),
    PrefKey<bool>('zap_invert', defaultValue: false),
    PrefKey<String>('skip_intro_by_series', defaultValue: '{}'),
  ],
);
