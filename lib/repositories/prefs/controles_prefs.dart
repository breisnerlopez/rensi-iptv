import 'dart:convert';

import 'pref_key.dart';

int? _card(int v) => v.clamp(0, 120);
int? _longPress(int v) => v.clamp(300, 600);
int? _step(int v) => v.clamp(5, 60);
int? _stepLong(int v) => v.clamp(5, 300);
String? _jsonMap(String v) => jsonDecode(v) is Map ? v : null;

/// Claves, secretos y tablas del flujo «controles».
/// Cómo se añade uno: lib/repositories/prefs/README.md
const controlesPrefs = PrefsFragment(
  'controles',
  keys: [
    PrefKey<String>('player_menu_duration', defaultValue: 'normal'),
    PrefKey<bool>('autoplay_next', defaultValue: true),
    PrefKey<int>('next_episode_card_s', defaultValue: 30, normalize: _card),
    PrefKey<bool>('still_there_enabled', defaultValue: true),
    PrefKey<bool>('zap_invert', defaultValue: false),
    PrefKey<String>(
      'skip_intro_by_series',
      defaultValue: '{}',
      normalize: _jsonMap,
    ),
    PrefKey<bool>('player_exit_confirm', defaultValue: false),
    PrefKey<int>('long_press_ms', defaultValue: 450, normalize: _longPress),
    PrefKey<int>('seek_step_s', defaultValue: 10, normalize: _step),
    PrefKey<int>('seek_step_long_s', defaultValue: 30, normalize: _stepLong),
  ],
  // La clave de OpenSubtitles que escribe el usuario.
  secrets: [SecretPref('opensubtitles.api_key')],
);
