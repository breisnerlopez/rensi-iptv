import '../../playback/live_buffer.dart';
import 'pref_key.dart';
import 'setting_descriptor.dart';

/// Segundos de colchón de la TV en vivo ([LiveBuffer]). Una elección del
/// usuario: viaja en la copia. Sin valor guardado (nunca se tocó, o una copia
/// de antes de existir el ajuste) vale el de fábrica; lo elegido a mano se
/// respeta, también 15.
final liveBufferSeconds = PrefKey<int>(
  'live_buffer_seconds',
  defaultValue: LiveBuffer.defaultSeconds,
  // Como el resto de ajustes de número: se acota, y quien lo usa toma la
  // opción más cercana ([LiveBuffer.nearest]).
  normalize: (v) => v.clamp(LiveBuffer.choices.first, LiveBuffer.choices.last),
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
