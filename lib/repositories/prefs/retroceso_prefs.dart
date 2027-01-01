import 'package:rensi_iptv/playback/timeshift/live_shift.dart';

import 'pref_key.dart';
import 'setting_descriptor.dart';

String _gb(int bytes) => (bytes / (1024 * 1024 * 1024)).toStringAsFixed(1);

/// Cuánto de un canal en directo se guarda para retroceder: posición en
/// [liveShiftChoices] (0 = apagado, 1 = 15 min, 2 = 30 min, 3 = 60 min).
/// Depende de la memoria del aparato: no se aplica en otro modelo.
///
/// De fábrica, ENCENDIDO (15 min). Quien nunca tocó el ajuste no tiene la
/// clave guardada y pasa a encendido; quien eligió «Apagado» tiene un 0
/// guardado y se respeta, también en su copia de seguridad. Una copia sin la
/// clave es «de fábrica».
const liveShiftDefaultLevel = 1;

final liveShiftLevel = PrefKey<int>(
  'live_shift_level',
  defaultValue: liveShiftDefaultLevel,
  scope: PrefScope.backupPerModel,
  normalize: (v) => v >= 0 && v < liveShiftChoices.length ? v : null,
  setting: SettingDescriptor<int>.choice(
    section: SettingSection.playback,
    title: (l) => l.ret_setting,
    // Si en este aparato guarda menos de lo elegido, aquí se dice por qué.
    subtitle: (l) => switch (liveShiftLimit.value) {
      LiveShiftLimit.noSpace => '${l.ret_setting_help}\n${l.ret_limit_space}',
      LiveShiftLimit.noPunch => '${l.ret_setting_help}\n${l.ret_limit_storage}',
      null => l.ret_setting_help,
    },
    order: 40,
    options: [
      SettingOption(0, (l) => l.ret_off),
      for (final (i, m) in liveShiftChoices.indexed.skip(1))
        SettingOption(i, (l) => l.ret_option(m, _gb(liveShiftTypicalBytes(m)))),
    ],
  ),
);

/// Minutos elegidos (0 = apagado).
Future<int> liveShiftMinutes() async {
  final level = await liveShiftLevel.read();
  return level >= 0 && level < liveShiftChoices.length
      ? liveShiftChoices[level]
      : liveShiftChoices[liveShiftDefaultLevel];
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
