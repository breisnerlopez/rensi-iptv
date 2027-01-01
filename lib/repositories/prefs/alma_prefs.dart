import 'pref_key.dart';
import 'setting_descriptor.dart';

/// Los tres interruptores de «Detalles con alma» (Ajustes › Apariencia).
/// Viajan en la copia. Quien los lee es `lib/alma/interruptores.dart`.
/// La hora de fin no depende de ninguno: es información, no adorno.
/// Cómo se añade uno: lib/repositories/prefs/README.md

/// Las frases sobre lo que se ve (fichas, Inicio), salvo los relojes.
final almaDetalles = PrefKey<bool>(
  'alma_detalles',
  defaultValue: true,
  setting: SettingDescriptor<bool>.toggle(
    section: SettingSection.appearance,
    title: (l) => l.alma_set_details,
    subtitle: (l) => l.alma_set_details_help,
    order: 90,
  ),
);

/// Las sorpresas escondidas.
final almaHuevos = PrefKey<bool>(
  'alma_huevos',
  defaultValue: true,
  setting: SettingDescriptor<bool>.toggle(
    section: SettingSection.appearance,
    title: (l) => l.alma_set_eggs,
    subtitle: (l) => l.alma_set_eggs_help,
    order: 91,
  ),
);

/// Los juegos de la sala de atrás.
final almaJuegos = PrefKey<bool>(
  'alma_juegos',
  defaultValue: true,
  setting: SettingDescriptor<bool>.toggle(
    section: SettingSection.appearance,
    title: (l) => l.alma_set_games,
    subtitle: (l) => l.alma_set_games_help,
    order: 92,
  ),
);

final almaPrefs = PrefsFragment(
  'alma',
  keys: [almaDetalles, almaHuevos, almaJuegos],
);
