import 'package:rensi_iptv/design/rensi_icons.dart';

import 'pref_key.dart';
import 'setting_descriptor.dart';

/// Claves, secretos y tablas del flujo «descargas».
/// Cómo se añade uno: lib/repositories/prefs/README.md

final dlWifiOnly = PrefKey<bool>(
  'dl_wifi_only',
  defaultValue: true,
  setting: SettingDescriptor.toggle(
    section: SettingSection.downloads,
    title: (loc) => loc.des_wifi_only,
    subtitle: (loc) => loc.des_wifi_only_help,
    order: 20,
    // Una TV no tiene datos móviles.
    audience: SettingAudience.touchOnly,
  ),
);

/// Cuántas bajan a la vez, como mucho: la cuenta puede admitir menos.
final dlMaxParallel = PrefKey<int>(
  'dl_max_parallel',
  defaultValue: 2,
  normalize: (v) => v.clamp(1, 4),
  setting: SettingDescriptor.choice(
    section: SettingSection.downloads,
    title: (loc) => loc.des_max_parallel,
    subtitle: (loc) => loc.des_max_parallel_help,
    order: 30,
    options: [
      for (final n in const [1, 2, 3, 4]) SettingOption(n, (_) => '$n'),
    ],
  ),
);

/// Tope en GB; 0 = sin tope propio: hasta dejar libre [kDownloadReserveBytes].
final dlQuotaGb = PrefKey<int>(
  'dl_quota_gb',
  defaultValue: 0,
  normalize: (v) => v < 0 ? null : v.clamp(0, 2000),
  setting: SettingDescriptor.choice(
    section: SettingSection.downloads,
    title: (loc) => loc.des_quota,
    subtitle: (loc) => loc.des_quota_help,
    order: 40,
    options: [
      SettingOption(0, (loc) => loc.des_quota_auto),
      for (final n in const [5, 10, 20, 50, 100, 200])
        SettingOption(n, (_) => '$n GB'),
    ],
  ),
);

final dlDeleteWatched = PrefKey<bool>(
  'dl_delete_watched',
  defaultValue: false,
  setting: SettingDescriptor.toggle(
    section: SettingSection.downloads,
    title: (loc) => loc.des_delete_watched,
    subtitle: (loc) => loc.des_delete_watched_help,
    order: 50,
  ),
);

/// Al terminar un episodio descargado, baja el siguiente.
final dlSmart = PrefKey<bool>(
  'dl_smart',
  defaultValue: false,
  setting: SettingDescriptor.toggle(
    section: SettingSection.downloads,
    title: (loc) => loc.des_smart,
    subtitle: (loc) => loc.des_smart_help,
    order: 60,
  ),
);

/// `internal` o el nombre de la unidad (`1A2B-3C4D`): es de este aparato y
/// solo vuelve a él. Las unidades conectadas
/// se conocen al preguntar: la pinta `DownloadLocationRow`, no el registro.
const dlLocation = PrefKey<String>(
  'dl_location',
  defaultValue: 'internal',
  scope: PrefScope.backupPerModel,
);

/// Descargas en la TV, en vista previa. Entrar en Mi lista → Descargas la
/// enciende.
final dlTvPreview = PrefKey<bool>(
  'dl_tv_preview',
  defaultValue: false,
  setting: SettingDescriptor.toggle(
    section: SettingSection.advanced,
    title: (loc) => loc.des_preview_title,
    subtitle: (loc) => loc.des_preview_help,
    icon: RensiIcons.download,
    order: 210,
    audience: SettingAudience.tvOnly,
  ),
);

/// Filas ya vistas que se borran cuando dejen de reproducirse.
const dlPendingDelete = PrefKey<List<String>>(
  'dl_pending_delete',
  defaultValue: [],
  scope: PrefScope.device,
  reason: 'borrados pendientes de archivos de este aparato',
);

/// Filas que el usuario mandó bajar también con datos móviles.
const dlAnyNetwork = PrefKey<List<String>>(
  'dl_any_network',
  defaultValue: [],
  scope: PrefScope.device,
  reason: 'permisos puntuales sobre descargas de este aparato',
);

/// Archivos por borrar de unidades que no estaban conectadas.
const dlLeftovers = PrefKey<List<String>>(
  'dl_leftovers',
  defaultValue: [],
  scope: PrefScope.device,
  reason: 'rutas de archivos en unidades de este aparato',
);

/// Cuentas que descansan tras un rechazo: `huella hasta veces`.
const dlCooldowns = PrefKey<List<String>>(
  'dl_cooldowns',
  defaultValue: [],
  scope: PrefScope.device,
  reason: 'freno temporal con el proveedor, caduca en una hora',
);

final descargasPrefs = PrefsFragment(
  'descargas',
  keys: [
    dlWifiOnly,
    dlMaxParallel,
    dlQuotaGb,
    dlDeleteWatched,
    dlSmart,
    dlLocation,
    dlTvPreview,
    dlPendingDelete,
    dlAnyNetwork,
    dlLeftovers,
    dlCooldowns,
  ],
);
