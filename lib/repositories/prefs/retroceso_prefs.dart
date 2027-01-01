import 'package:rensi_iptv/playback/timeshift/live_shift.dart';

import 'pref_key.dart';
import 'setting_descriptor.dart';

String _gb(int bytes) => (bytes / (1024 * 1024 * 1024)).toStringAsFixed(1);

/// Minutos de un canal en directo que se guardan para retroceder; 0 = apagado.
/// Depende de la memoria del aparato: no se aplica en otro modelo.
final liveShiftMinutes = PrefKey<int>(
  'live_shift_min',
  defaultValue: 0,
  scope: PrefScope.backupPerModel,
  normalize: (v) => liveShiftChoices.contains(v) ? v : null,
  setting: SettingDescriptor<int>.choice(
    section: SettingSection.playback,
    title: (l) => l.ret_setting,
    subtitle: (l) => l.ret_setting_help,
    order: 40,
    options: [
      SettingOption(0, (l) => l.ret_off),
      for (final m in liveShiftChoices.skip(1))
        SettingOption(m, (l) => l.ret_option(m, _gb(liveShiftTypicalBytes(m)))),
    ],
  ),
);

/// Carpeta donde se guardan las grabaciones; vacío = la de la app en la
/// memoria interna. Es una ruta de este aparato.
const recordingsLocation = PrefKey<String>(
  'rec_location',
  defaultValue: '',
  scope: PrefScope.backupPerModel,
);

final retrocesoPrefs = PrefsFragment(
  'retroceso',
  keys: [liveShiftMinutes, recordingsLocation],
);
