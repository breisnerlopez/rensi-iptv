import '../../playback/live_buffer.dart';
import 'pref_key.dart';
import 'setting_descriptor.dart';

/// Segundos de colchón de la TV en vivo ([LiveBuffer]). Una elección del
/// usuario: viaja en la copia.
final liveBufferSeconds = PrefKey<int>(
  'live_buffer_seconds',
  defaultValue: LiveBuffer.defaultSeconds,
  normalize: (v) => LiveBuffer.choices.contains(v) ? v : null,
  setting: SettingDescriptor<int>.choice(
    section: SettingSection.playback,
    title: (l) => l.buf_live_title,
    subtitle: (l) => l.buf_live_hint,
    order: 70,
    options: [
      for (final n in LiveBuffer.choices)
        SettingOption(n, (l) => l.buf_live_seconds(n)),
    ],
  ),
);

/// Claves del flujo «búfer del directo».
/// Cómo se añade uno: lib/repositories/prefs/README.md
final buferPrefs = PrefsFragment('bufer', keys: [liveBufferSeconds]);
