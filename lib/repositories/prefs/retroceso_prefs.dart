import 'package:intl/intl.dart' show NumberFormat;
import 'package:rensi_iptv/playback/timeshift/live_shift.dart';

import 'pref_key.dart';
import 'setting_descriptor.dart';

/// [bytes] en GB con un decimal y el separador de [locale] («0,7» en español).
String gbLabel(int bytes, String locale) =>
    NumberFormat('0.0', locale).format(bytes / (1024 * 1024 * 1024));

/// Cuánto de un canal en directo se guarda para retroceder: posición en
/// [liveShiftChoices] (0 = apagado, 1 = 15 min, 2 = 30 min, 3 = 60 min).
/// Depende de la memoria del aparato: no se aplica en otro modelo.
final liveShiftLevel = PrefKey<int>(
  'live_shift_level',
  defaultValue: 0,
  scope: PrefScope.backupPerModel,
  normalize: (v) => v >= 0 && v < liveShiftChoices.length ? v : null,
  setting: SettingDescriptor<int>.choice(
    section: SettingSection.playback,
    title: (l) => l.ret_setting,
    subtitle: (l) => l.ret_setting_help,
    order: 40,
    options: [
      SettingOption(0, (l) => l.ret_off),
      for (final (i, m) in liveShiftChoices.indexed.skip(1))
        SettingOption(i, (l) => l.ret_option(
            m, gbLabel(liveShiftTypicalBytes(m), l.localeName))),
    ],
  ),
);

/// Minutos elegidos (0 = apagado).
Future<int> liveShiftMinutes() async {
  final level = await liveShiftLevel.read();
  return level >= 0 && level < liveShiftChoices.length
      ? liveShiftChoices[level]
      : 0;
}

/// Carpeta donde se guardan las grabaciones; vacío = la de la app en la
/// memoria interna. Es una ruta de este aparato.
const recordingsLocation = PrefKey<String>(
  'rec_location',
  defaultValue: '',
  scope: PrefScope.backupPerModel,
);

final retrocesoPrefs = PrefsFragment(
  'retroceso',
  keys: [liveShiftLevel, recordingsLocation],
);
