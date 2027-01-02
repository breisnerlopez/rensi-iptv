import 'pref_key.dart';
import 'setting_descriptor.dart';

/// Los tres interruptores de «Detalles con alma» (Ajustes › Apariencia).
/// Viajan en la copia. Quien los lee es `lib/alma/interruptores.dart`.
/// Todo lo nuevo obedece a su interruptor, también las horas de fin nuevas
/// (fichas, Inicio, pausa, velocidad…): a [almaDetalles]. Solo la hora de fin
/// que ya existía en la cabecera del reproductor de TV se muestra siempre. La
/// regla entera y su único punto de consulta: `Alma.permite`
/// (`lib/alma/detalle.dart`). La fila de cada interruptor no se enseña hasta
/// que haya algo detrás (`awaitingConsumer` en `external_entries.dart`).
/// Cómo se añade uno: lib/repositories/prefs/README.md

/// Las frases sobre lo que se ve y las horas de fin nuevas.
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

/// La mejor marca de «El Acomodador», el juego de la sala de atrás. No es un
/// ajuste: es de quien juega en este aparato, y no viaja.
final almaAcomodadorRecord = PrefKey<int>(
  'alma_acomodador_record',
  defaultValue: 0,
  scope: PrefScope.device,
  reason: 'La mejor marca de un juego se gana en cada aparato: no es una '
      'elección del usuario que deba aplicarse en otro.',
  normalize: (v) => v < 0 ? null : v,
);

final almaPrefs = PrefsFragment(
  'alma',
  keys: [almaDetalles, almaHuevos, almaJuegos, almaAcomodadorRecord],
);
