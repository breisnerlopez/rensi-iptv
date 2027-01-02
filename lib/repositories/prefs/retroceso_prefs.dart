import 'package:intl/intl.dart' show NumberFormat;
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift.dart';
import 'package:rensi_iptv/playback/timeshift/live_store.dart';

import 'pref_key.dart';
import 'setting_descriptor.dart';

/// [bytes] en GB con un decimal y el separador de [locale] («0,7» en español).
String gbLabel(int bytes, String locale) =>
    NumberFormat('0.0', locale).format(bytes / (1024 * 1024 * 1024));

/// Cuánto de un canal en directo se guarda para retroceder: posición en
/// [liveShiftChoices] (0 = apagado, 1 = 15 min, 2 = 30 min, 3 = 60 min).
/// Viaja a cualquier aparato: si en el de destino no cabe lo elegido, guarda
/// menos y lo dice ([liveShiftLimit]); eso se mide allí y no viaja.
///
/// De fábrica, ENCENDIDO (15 min). Quien nunca tocó el ajuste no tiene la
/// clave guardada y pasa a encendido; quien eligió «Apagado» tiene un 0
/// guardado y se respeta, también en su copia de seguridad. Una copia sin la
/// clave es «de fábrica».
const liveShiftDefaultLevel = 1;

final liveShiftLevel = PrefKey<int>(
  'live_shift_level',
  defaultValue: liveShiftDefaultLevel,
  normalize: (v) => v >= 0 && v < liveShiftChoices.length ? v : null,
  setting: SettingDescriptor<int>.choice(
    section: SettingSection.playback,
    title: (l) => l.ret_setting,
    // Si en este aparato guarda menos de lo elegido, aquí se dice por qué.
    subtitle: (l) => switch (liveShiftLimit.value) {
      LiveShiftLimit.noSpace => l.ret_limit_space,
      LiveShiftLimit.noPunch => l.ret_limit_storage,
      null => l.ret_setting_help,
    },
    order: 40,
    options: [
      SettingOption(0, (l) => l.ret_off),
      for (final (i, m) in liveShiftChoices.indexed.skip(1))
        SettingOption(
            i, (l) => liveShiftOptionLabel(l, m, LiveStore.status.value)),
    ],
    // El tamaño que se enseña depende de dónde se guarda ahora.
    changes: LiveStore.status,
  ),
);

/// Minutos elegidos (0 = apagado).
///
/// [withRemote]: el reproductor es el de TV, que es el que tiene cómo
/// retroceder. En el táctil aún no hay controles para ello: ahí «de fábrica»
/// no guarda nada (escribiría en el móvil sin que sirviera), y solo cuenta lo
/// que el usuario haya elegido a mano.
Future<int> liveShiftMinutes({bool withRemote = true}) async {
  if (!withRemote && await liveShiftLevel.readOrNull() == null) return 0;
  final level = await liveShiftLevel.read();
  return level >= 0 && level < liveShiftChoices.length
      ? liveShiftChoices[level]
      : liveShiftChoices[liveShiftDefaultLevel];
}

/// Carpeta donde se guardan las grabaciones; vacío = la de la app en la
/// memoria interna. Es una ruta de este aparato: solo vuelve a él.
const recordingsLocation = PrefKey<String>(
  'rec_location',
  defaultValue: '',
  scope: PrefScope.backupPerModel,
);

/// Dónde se guarda el retroceso (las grabaciones, todavía no: siguen en su
/// carpeta): `auto` (el USB si hay uno con sitio; si no, la memoria de la
/// app), `internal` o `usb` ([StorePref]).
///
/// Viaja en la copia, pero solo vuelve al mismo modelo de aparato (como la
/// carpeta de grabaciones). Y restaurarlo donde no hay USB no deja el
/// retroceso sin disco: `usb` sin ninguna unidad conectada guarda en la
/// memoria de la app hasta que se enchufe una. QUÉ unidad es no se guarda.
final storePlace = PrefKey<String>(
  'store_place',
  defaultValue: 'auto',
  scope: PrefScope.backupPerModel,
  normalize: (v) => StorePref.values.any((p) => p.name == v) ? v : null,
);

/// «15 min · ≈0,7 GB»: lo que ocupa esa ventana con un canal HD corriente,
/// que es una estimación (donde el archivo se recorta). En un USB que no
/// devuelve trozos el archivo crece mientras se siga en el canal, hasta su
/// tope: ahí se dice el tope de verdad, «15 min · hasta 3,5 GB en el USB».
String liveShiftOptionLabel(
    AppLocalizations l, int minutes, StoreStatus? status) {
  final cap = status?.budgetBytes;
  if (status != null &&
      status.kind == StoreKind.usb &&
      !status.holes &&
      cap != null) {
    return l.ret_option_cap(minutes, gbLabel(cap, l.localeName));
  }
  return l.ret_option(
      minutes, gbLabel(liveShiftTypicalBytes(minutes), l.localeName));
}

/// La línea de Ajustes: dónde se guarda de verdad ahora mismo y por qué.
String storeStatusLabel(AppLocalizations l, StoreStatus? status) {
  if (status == null) return l.alm_help;
  final now = switch (status.kind) {
    StoreKind.usb => l.alm_now_usb(
        status.label ?? 'USB',
        status.freeBytes == null
            ? '?'
            : gbLabel(status.freeBytes!, l.localeName)),
    StoreKind.internal =>
      status.adopted ? l.alm_now_adopted : l.alm_now_internal,
    StoreKind.memory => l.alm_now_memory,
  };
  // «Lento» por una sola sonda aún no es verdad: se está comprobando.
  final why = status.probing
      ? l.alm_why_checking
      : switch (status.why) {
    StoreWhy.noUsb => l.alm_why_no_usb,
    StoreWhy.usbSmall => l.alm_why_usb_small,
    StoreWhy.usbSlow => l.alm_why_usb_slow,
    StoreWhy.usbFailed => l.alm_why_usb_failed,
    StoreWhy.slow => l.alm_why_slow,
          StoreWhy.failed => l.alm_why_failed,
          null => null,
        };
  final notes = [
    ?why,
    // Medido ya y vale, pero este canal empezó en otro sitio.
    if (status.usbNext && status.kind != StoreKind.usb) l.alm_why_usb_next,
    // En un USB sin trozos que devolver, lo guardado empieza de nuevo a ratos.
    if (status.kind == StoreKind.usb && !status.holes) l.alm_usb_rotates,
  ];
  return notes.isEmpty ? now : l.alm_now_because(now, notes.join(' '));
}

/// Minutos que puede durar una grabación; 0 = sin límite (solo el del espacio
/// libre). Para la que se queda olvidada.
const recordingMaxChoices = [60, 120, 180, 240, 0];
final recordingMaxMinutes = PrefKey<int>(
  'rec_max_minutes',
  defaultValue: 180,
  normalize: (v) => recordingMaxChoices.contains(v) ? v : null,
);

/// Minutos de lo ya visto de cada canal que se guardan en el aparato para
/// poder empezar una grabación por ahí («grabar desde hace N min»); 0 =
/// apagado (de fábrica): el directo no escribe nada en disco por esto.
const recordingBackChoices = [0, 5, 15, 30];
final recordingBackMinutes = PrefKey<int>(
  'rec_back_minutes',
  defaultValue: 0,
  // Gasta almacenamiento de ESTE aparato: vuelve al mismo modelo, no a otro.
  scope: PrefScope.backupPerModel,
  normalize: (v) => recordingBackChoices.contains(v) ? v : null,
);

final retrocesoPrefs = PrefsFragment(
  'retroceso',
  keys: [
    liveShiftLevel,
    recordingsLocation,
    storePlace,
    recordingMaxMinutes,
    recordingBackMinutes,
  ],
);
