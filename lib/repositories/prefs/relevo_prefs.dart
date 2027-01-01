import 'pref_key.dart';
import 'setting_descriptor.dart';

/// El relevo local del directo (`LiveRelay`): encendido de fábrica. Se apaga
/// solo para diagnosticar; está junto a «Desarrollador», en Avanzado.
final liveRelayEnabled = PrefKey<bool>(
  'live_relay',
  defaultValue: true,
  setting: SettingDescriptor<bool>.toggle(
    section: SettingSection.advanced,
    title: (l) => l.rel_switch_title,
    subtitle: (l) => l.rel_switch_hint,
    order: 51,
  ),
);

/// Claves del flujo «relevo del directo».
/// Cómo se añade uno: lib/repositories/prefs/README.md
final relevoPrefs = PrefsFragment('relevo', keys: [liveRelayEnabled]);
